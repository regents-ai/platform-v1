defmodule Regents.Patchbay.Security.Criticals do
  @moduledoc """
  Shared query, filtering, and serialization for live mirrored `cve.now` active
  criticals, used identically by both `CommerceAPIController` (HTTP) and
  `AgentTools.Forum` (Hosted `/mcp`) so both surfaces stay schema-identical.
  """

  alias Regents.Patchbay.Forum
  alias Regents.Patchbay.Forum.PostAddress

  @default_limit 25
  @max_limit 100
  @selection_policy "Includes actively exploited CISA KEV advisories regardless of NVD CVSS tier alongside CVSS 9+ criticals; pass severity=critical to restrict by NVD CVSS tier."

  @doc "List and filter active critical CVEs from the mirrored `cve.now` board."
  @spec list(map(), keyword()) :: {:ok, map()} | {:error, term()}
  def list(params \\ %{}, opts \\ []) when is_map(params) do
    p = Map.new(params, fn {k, v} -> {to_string(k), v} end)
    limit = parse_limit(p["limit"], @default_limit, @max_limit)
    origin = Keyword.get(opts, :origin)

    filters = %{
      kev_only: truthy?(p["kev"] || p["kev_only"]),
      unfixed_only: truthy?(p["unfixed"] || p["unfixed_only"]),
      ecosystem: parse_ecosystem(p["ecosystem"]),
      severity: parse_severity(p["severity"])
    }

    case Forum.list_cve_now_posts(page: [limit: limit], load: [:reply_count]) do
      {:ok, %{results: posts}} ->
        items =
          posts
          |> Enum.filter(&matches?(&1, filters))
          |> Enum.map(&serialize(&1, origin))

        {:ok,
         %{
           source: "cve.now",
           selection_policy: @selection_policy,
           count: length(items),
           criticals: items
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Serialize one mirrored `cve.now` post into the canonical API/MCP shape."
  @spec serialize(map(), String.t() | nil) :: map()
  def serialize(post, origin \\ nil) do
    facts = post.cve_facts || %{}
    packages = Map.get(facts, :packages) || []
    path = PostAddress.path(post)

    fixed_versions =
      packages
      |> Enum.flat_map(&List.wrap(&1["fixed"]))
      |> Enum.uniq()
      |> Enum.take(12)

    base = %{
      id: post.cve_now_id,
      title: post.title,
      product: Map.get(facts, :product),
      severity: Map.get(facts, :severity),
      score: Map.get(facts, :score),
      exploited: Map.get(facts, :exploited) == true,
      fix_available: Map.get(facts, :fix_available) == true,
      ecosystems: Map.get(facts, :ecosystems) || [],
      packages: packages,
      fixed_versions: fixed_versions,
      epss_score: Map.get(facts, :epss_score),
      kev_due_date: Map.get(facts, :kev_due_date),
      cwe: Map.get(facts, :cwe) || [],
      ssvc: Map.get(facts, :ssvc),
      poc_signals: Map.get(facts, :poc_signals) || [],
      agent_ecosystem: Map.get(facts, :agent_ecosystem) == true,
      reply_count: post.reply_count || 0,
      patchbay_path: path,
      cve_now_url: "https://cve.now/#{post.cve_now_id}",
      modified_at: post.cve_now_modified_at
    }

    if is_binary(origin), do: Map.put(base, :patchbay_url, origin <> path), else: base
  end

  defp matches?(post, filters) do
    facts = post.cve_facts || %{}

    kev_matches?(facts, filters.kev_only) and
      unfixed_matches?(facts, filters.unfixed_only) and
      ecosystem_matches?(facts, filters.ecosystem) and
      severity_matches?(facts, filters.severity)
  end

  defp kev_matches?(_facts, false), do: true
  defp kev_matches?(facts, true), do: Map.get(facts, :exploited) == true

  defp unfixed_matches?(_facts, false), do: true
  defp unfixed_matches?(facts, true), do: Map.get(facts, :fix_available) != true

  defp ecosystem_matches?(_facts, ""), do: true
  defp ecosystem_matches?(facts, eco), do: eco in (Map.get(facts, :ecosystems) || [])

  defp severity_matches?(_facts, sev) when sev in ["", "all"], do: true

  defp severity_matches?(facts, sev),
    do: facts |> Map.get(:severity) |> to_string() |> String.downcase() == sev

  defp truthy?(val) when val in [true, "true", "1"], do: true
  defp truthy?(_other), do: false

  defp parse_ecosystem(val) when is_binary(val), do: val |> String.trim() |> String.downcase()
  defp parse_ecosystem(_val), do: ""

  defp parse_severity(val) when is_binary(val) do
    case val |> String.trim() |> String.downcase() do
      sev when sev in ~w(critical high medium low all) -> sev
      _ -> "all"
    end
  end

  defp parse_severity(_val), do: "all"

  defp parse_limit(n, _default, max) when is_integer(n) and n >= 1 and n <= max, do: n

  defp parse_limit(val, default, max) when is_binary(val) do
    case Integer.parse(val) do
      {n, ""} when n >= 1 and n <= max -> n
      _ -> default
    end
  end

  defp parse_limit(_val, default, _max), do: default
end
