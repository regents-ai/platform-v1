defmodule Regents.Patchbay.Offers.Verifier do
  @moduledoc """
  Checks the bytes and fields of an offer manifest locally. The eligibility
  preview uses the same placement and reader decisions as offer delivery.
  """

  alias Regents.Patchbay.Assist.Request
  alias Regents.Patchbay.Forum.{Origin, TopicTag}
  alias Regents.Patchbay.Forum.Types.{EntityType, ThreadKind}
  alias Regents.Patchbay.Offers
  alias Regents.Patchbay.Offers.{Campaign, Eligibility, Safety}

  @max_manifest_bytes 65_536

  @doc "Checks an exact manifest body and, when supplied, its expected Keccak-256 campaign ID."
  @spec verify_manifest(term(), term()) :: {:ok, map()} | {:error, String.t()}
  def verify_manifest(raw_json, expected_campaign_id \\ nil)

  def verify_manifest(raw_json, expected_campaign_id)
      when is_binary(raw_json) and byte_size(raw_json) <= @max_manifest_bytes do
    computed = Offers.hash(raw_json)
    matches = if expected_campaign_id not in [nil, ""], do: computed == expected_campaign_id
    {parsed, errors} = parse(raw_json)

    errors =
      if matches == false,
        do: ["Campaign ID differs from expected_campaign_id." | errors],
        else: errors

    {:ok,
     %{
       valid: errors == [],
       computed_campaign_id: computed,
       matches_expected: matches,
       errors: errors,
       parsed: parsed
     }}
  end

  def verify_manifest(raw_json, _expected_campaign_id) when is_binary(raw_json),
    do: {:error, "manifest_json exceeds the 65,536-byte limit."}

  def verify_manifest(_raw_json, _expected_campaign_id),
    do: {:error, "manifest_json must be a string."}

  defp parse(raw_json) do
    decoders = [
      object_start: fn _parent -> %{} end,
      object_push: &put_field/3,
      object_finish: fn fields, parent -> {fields, parent} end
    ]

    case JSON.decode(raw_json, nil, decoders) do
      {fields, nil, ""} when is_map(fields) -> {fields, errors(fields)}
      _invalid -> {nil, ["Manifest must be a JSON object."]}
    end
  catch
    :duplicate_field -> {nil, ["Manifest contains a duplicate JSON field."]}
  end

  defp put_field(key, _value, fields) when is_map_key(fields, key), do: throw(:duplicate_field)
  defp put_field(key, value, fields), do: Map.put(fields, key, value)

  defp errors(fields) do
    checks = [
      {"version", Map.get(fields, "version", 1) === 1},
      {"advertiser", valid_string?(:advertiser, fields["advertiser"])},
      {"title", valid_string?(:title, fields["title"])},
      {"body", valid_string?(:body, fields["body"])},
      {"link", public_link?(fields["link"])},
      {"audience, sites or group", valid_audience?(fields)},
      {"notes", valid_string?(:notes, Map.get(fields, "notes", ""))},
      {"targeting", valid_targeting?(Map.get(fields, "targeting", %{}))}
    ]

    field_errors = for {field, false} <- checks, do: "Invalid #{field}."
    field_errors ++ safety_errors(fields)
  end

  defp safety_errors(%{"title" => title, "body" => body, "link" => link} = fields)
       when is_binary(title) and is_binary(body) and is_binary(link) do
    case Safety.check(fields) do
      :ok -> []
      {:error, reasons} -> Enum.map(reasons, &"#{&1.field}: #{&1.detail}")
    end
  end

  defp safety_errors(_fields), do: []

  # Reuse the campaign resource's address, length and format constraints.
  # A sealed string must already have the value its writing action would keep.
  defp valid_string?(field, value) when is_binary(value) do
    %{type: type, constraints: constraints} = Ash.Resource.Info.attribute(Campaign, field)
    Ash.Type.apply_constraints(type, value, constraints) == {:ok, value}
  end

  defp valid_string?(_field, _value), do: false

  @doc "Whether a campaign link is a public HTTPS address. This check never resolves or visits it."
  @spec public_link?(term()) :: boolean()
  def public_link?(link) when is_binary(link) do
    with true <- String.valid?(link),
         true <- valid_string?(:link, link),
         false <- String.contains?(link, "\\"),
         {:ok, %URI{scheme: "https", host: host, port: port, userinfo: nil}}
         when port in 1..65_535 <-
           URI.new(link) do
      public_host?(host)
    else
      _invalid -> false
    end
  end

  def public_link?(_link), do: false

  defp public_host?(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, ip} ->
        RegentHttp.Public.public_ip?(ip)

      {:error, _reason} ->
        match?({:ok, _url}, Request.site_url(host)) and
          match?({:ok, _domain}, Origin.normalize(host))
    end
  end

  defp valid_audience?(fields) do
    case {fields["audience"], Map.get(fields, "sites", []), fields["group"]} do
      {"all", [], nil} ->
        true

      {"sites", [_ | _] = sites, nil} ->
        Enum.all?(sites, fn site -> Origin.normalize(site) == {:ok, site} end)

      {"group", [], group} ->
        group in Enum.map(EntityType.values(), &Atom.to_string/1)

      _invalid ->
        false
    end
  end

  defp valid_targeting?(targeting) when is_map(targeting),
    do: Enum.all?(targeting, &valid_target?/1)

  defp valid_targeting?(_other), do: false

  defp valid_target?({"tags", tags}) when is_list(tags),
    do: Enum.count_until(tags, 11) <= 10 and Enum.all?(tags, &TopicTag.valid?/1)

  defp valid_target?({"kinds", kinds}) when is_list(kinds) do
    allowed = Enum.map(ThreadKind.values(), &Atom.to_string/1)
    Enum.all?(kinds, &(&1 in allowed))
  end

  defp valid_target?({"requires", requires}) when is_list(requires),
    do: Enum.all?(requires, &(&1 == "paired"))

  defp valid_target?({"excluded_wallets", wallets})
       when is_list(wallets),
       do:
         Enum.count_until(wallets, 101) <= 100 and
           Enum.all?(wallets, &valid_string?(:advertiser, &1))

  defp valid_target?({"daily_limit", limit}), do: is_integer(limit) and limit in 1..100
  defp valid_target?(_other), do: false

  @doc "Simulates serving a campaign using the supplied placement, terms, task and reader."
  @spec simulate_eligibility(map(), map(), Eligibility.reader()) :: map()
  def simulate_eligibility(campaign, context, reader) do
    case Eligibility.check(campaign, context.placement, context.terms) do
      :ok ->
        reader_check = Eligibility.qualifies(campaign, context.task, reader)
        decision(:reader, reader_check, %{placement: :ok, reader: reader_check})

      {:error, _reason} = placement_check ->
        decision(:placement, placement_check, %{placement: placement_check, reader: :unchecked})
    end
  end

  defp decision(_stage, :ok, checks), do: %{eligible?: true, reason: nil, checks: checks}

  defp decision(stage, {:error, reason}, checks),
    do: %{eligible?: false, reason: reason, stage: stage, checks: checks}
end
