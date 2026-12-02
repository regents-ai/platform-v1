defmodule Regents.Patchbay.Commerce.AgenticMarket do
  @moduledoc """
  Scheduled poller for `https://api.agentic.market/v1/services`, mirroring the
  operational pattern of `Regents.Patchbay.Incidents.CveNow`.

  Runs every 15 minutes (`config/config.exs`) via Oban. Each run fetches the
  top live x402 service catalog from Agentic Market, normalizes endpoints,
  pricing summaries, payment rails, and `isNew` flags, detects newly discovered
  listings since the previous poll, stores them in
  `Regents.Patchbay.Commerce.AgenticMarketStore`, and broadcasts
  `{:agentic_market_updated, snapshot}` on `Regents.PubSub` so `/patchbay/app`,
  `/api/v1/patchbay/services`, CLI, WebMCP, and hosted `/mcp` immediately reflect
  new x402 services.

  Respects `Retry-After` headers with Oban `{:snooze, seconds}` backoff and
  degrades cleanly when upstream is temporarily unreachable.
  """

  use Oban.Worker,
    queue: :patchbay_outside_calls,
    max_attempts: 1,
    unique: [period: :infinity, states: :incomplete]

  alias Regents.Patchbay.Commerce.AgenticMarketStore

  require Logger

  @every_seconds 15 * 60
  @max_endpoints_per_service 20
  @max_summary_len 240
  @default_url "https://api.agentic.market/v1"
  @default_page_size 100

  @doc "PubSub topic notified whenever Agentic Market services refresh."
  @spec topic() :: String.t()
  def topic, do: AgenticMarketStore.topic()

  @impl Oban.Worker
  def perform(%Oban.Job{} = job) do
    if settings()[:enabled?] and Regents.ProductActivity.cron_allowed?(:patchbay, job) do
      case refresh_now() do
        {:snooze, seconds} -> {:snooze, seconds}
        _other -> :ok
      end
    else
      :ok
    end
  end

  @doc "Immediately poll `api.agentic.market/v1/services` and update the live store."
  @spec refresh_now() ::
          {:ok,
           %{
             synced: non_neg_integer(),
             total: non_neg_integer(),
             new_count: non_neg_integer(),
             newly_discovered: non_neg_integer()
           }}
          | :ok
          | {:snooze, pos_integer()}
  def refresh_now do
    limit = settings()[:page_size] || @default_page_size

    case read("/services", limit: limit, offset: 0) do
      {:ok, %{"services" => raw_services} = body} when is_list(raw_services) ->
        normalized = normalize_services(raw_services)
        total = parse_int(body["total"]) || length(normalized)

        {:ok, snap} =
          AgenticMarketStore.put_snapshot(%{
            services: normalized,
            total: total,
            synced_at: DateTime.utc_now() |> DateTime.to_iso8601()
          })

        newly_discovered = length(snap.newly_discovered_ids)
        log_discovery(snap, newly_discovered)

        {:ok,
         %{
           synced: length(snap.services),
           total: snap.total,
           new_count: snap.new_count,
           newly_discovered: newly_discovered
         }}

      stop ->
        stopped(stop)
    end
  end

  defp normalize_services(raw_services) do
    raw_services
    |> Enum.with_index(1)
    |> Enum.flat_map(fn {raw, idx} ->
      case normalize_service(raw, idx) do
        {:ok, svc} -> [svc]
        :skip -> []
      end
    end)
  end

  defp log_discovery(_snap, 0), do: :ok

  defp log_discovery(snap, newly_discovered) do
    Logger.info(
      "agentic.market sync pulled #{length(snap.services)} services (#{newly_discovered} new, #{snap.total} upstream total)"
    )
  end

  @doc "Normalize a raw `api.agentic.market/v1/services` item into Patchbay's catalog map shape."
  @spec normalize_service(map(), pos_integer()) :: {:ok, map()} | :skip
  def normalize_service(raw, index) when is_map(raw) do
    name = clean_text(raw["name"] || raw["serviceName"], 80)
    domain = extract_domain(raw["domain"], raw["providerUrl"])

    if name == "" or domain == "" do
      :skip
    else
      endpoints = normalize_endpoints(raw["endpoints"])
      {probe_url, probe_method} = pick_probe_target(endpoints)
      rails = normalize_rails(raw["networks"], endpoints)
      {calls_30d, payers_30d} = aggregate_quality(raw["endpoints"])

      external_id = clean_text(raw["id"], 120)
      slug = sanitize_slug(if(external_id != "", do: external_id, else: domain))
      category = normalize_category(raw["category"])

      {:ok,
       %{
         "slug" => slug,
         "external_id" => if(external_id != "", do: external_id, else: slug),
         "source" => "agentic.market",
         "name" => name,
         "domain" => domain,
         "provider_url" => valid_https_url(raw["providerUrl"]),
         "category" => category,
         "verified" => raw["integrationType"] == "1P" or raw["enriched"] == true,
         "is_new" => raw["isNew"] == true,
         "enriched" => raw["enriched"] == true,
         "featured_rank" => 20 + index,
         "protocols" => ["x402"],
         "rails" => rails,
         "avg_price" => format_price_summary(raw["priceSummary"], endpoints),
         "summary" => clean_text(raw["description"], @max_summary_len),
         "probe_url" => probe_url,
         "probe_method" => probe_method,
         "probe_mode" => "payment_402",
         "endpoints" => endpoints,
         "calls_30d" => calls_30d,
         "payers_30d" => payers_30d,
         "tags" => normalize_tags(raw["tags"])
       }}
    end
  end

  def normalize_service(_other, _index), do: :skip

  # ---- HTTP transport & Retry-After handling ----

  defp read(path, params) do
    [
      base_url: settings()[:url] || @default_url,
      url: path,
      params: params,
      headers: [
        {"accept", "application/json"},
        {"user-agent", "Patchbay-AgenticMarketSync/1.0 (+https://regents.sh/patchbay/app)"}
      ],
      retry: false,
      receive_timeout: 15_000,
      connect_options: [timeout: 5_000]
    ]
    |> Req.get()
    |> answer()
  end

  defp answer({:ok, %Req.Response{status: 200, body: body}}) when is_map(body), do: {:ok, body}
  defp answer({:ok, %Req.Response{status: 200}}), do: {:error, :malformed_body}

  defp answer({:ok, %Req.Response{status: status} = response}) do
    case Req.Response.get_header(response, "retry-after") do
      [seconds] -> waited(Integer.parse(seconds), status)
      _none -> {:error, {:status, status}}
    end
  end

  defp answer({:error, exception}), do: {:error, exception}

  defp waited({seconds, ""}, _status) when seconds > @every_seconds,
    do: {:error, {:wait, seconds}}

  defp waited(_seconds, status), do: {:error, {:status, status}}

  defp stopped({:error, {:wait, seconds}}) do
    Logger.warning("agentic.market asked to wait #{seconds} seconds before the next read")
    {:snooze, seconds}
  end

  defp stopped(stop) do
    Logger.warning("agentic.market could not be read; the next run tries again",
      error_type: reason(stop)
    )

    :ok
  end

  defp reason({:error, %type{}}), do: inspect(type)
  defp reason({:error, reason}), do: inspect(reason)
  defp reason({:ok, _answer}), do: "unexpected answer"

  # ---- Normalization helpers ----

  defp normalize_endpoints(list) when is_list(list) do
    list
    |> Enum.take(@max_endpoints_per_service)
    |> Enum.flat_map(&normalize_endpoint/1)
  end

  defp normalize_endpoints(_other), do: []

  defp normalize_endpoint(ep) when is_map(ep) do
    url = valid_https_url(ep["url"])

    if url do
      uri = URI.parse(url)
      path = if uri.path in [nil, ""], do: "/", else: uri.path
      method = normalize_method(ep["method"])
      pricing = if is_map(ep["pricing"]), do: ep["pricing"], else: %{}
      price = format_endpoint_price(pricing)

      [
        %{
          "method" => method,
          "path" => path,
          "url" => url,
          "protocol" => "x402",
          "price" => price,
          "network" => normalize_network_label(pricing["network"]),
          "rails" => payment_rails(pricing, price),
          "description" => clean_text(ep["description"], 180)
        }
      ]
    else
      []
    end
  end

  defp normalize_endpoint(_other), do: []

  defp pick_probe_target([first | _]), do: {first["url"], first["method"] || "GET"}
  defp pick_probe_target([]), do: {nil, "GET"}

  defp normalize_rails(networks, endpoints) do
    net_list = if is_list(networks), do: networks, else: []
    ep_nets = Enum.map(endpoints, & &1["network"])

    rails =
      (net_list ++ ep_nets)
      |> Enum.flat_map(&network_rails/1)
      |> Enum.uniq()

    if rails == [], do: ["base:usdc"], else: rails
  end

  # Earlier snapshots stored the network alone. Its conventional rail is also
  # used for the service-level filter, which lists networks a provider serves.
  @doc "Catalog payment rails for a supported network identifier."
  @spec network_rails(term()) :: [String.t()]
  def network_rails(net) when is_binary(net) do
    low = net |> String.trim() |> String.downcase()

    cond do
      low in ["base", "eip155:8453", "aws:base", "base usdc"] -> ["base:usdc"]
      String.starts_with?(low, "solana") -> ["solana:usdc"]
      low in ["polygon", "eip155:137"] -> ["polygon:usdc"]
      low in ["arbitrum", "eip155:42161"] -> ["arbitrum:usdc"]
      low in ["optimism", "eip155:10"] -> ["optimism:usdc"]
      low in ["tempo", "eip155:4217"] -> ["tempo:usdc_e"]
      true -> []
    end
  end

  def network_rails(_other), do: []

  defp payment_rails(_pricing, "Free"), do: ["free"]

  defp payment_rails(pricing, _price) do
    currency = pricing["currency"] |> clean_text(24) |> String.downcase()

    network =
      pricing["network"]
      |> clean_text(120)
      |> String.downcase()
      |> String.replace_suffix("-mainnet", "")

    case {network_rails(network), currency} do
      {["tempo:usdc_e"], "pathusd"} -> ["tempo:pathusd"]
      {["tempo:usdc_e"], "usdc.e"} -> ["tempo:usdc_e"]
      {rails, "usdc"} -> Enum.filter(rails, &String.ends_with?(&1, ":usdc"))
      _ -> []
    end
  end

  defp normalize_network_label(net) when is_binary(net) do
    low = net |> String.trim() |> String.downcase()

    cond do
      low in ["base", "eip155:8453", "aws:base"] -> "eip155:8453"
      String.starts_with?(low, "solana") -> "solana"
      low == "" -> "eip155:8453"
      true -> low
    end
  end

  defp normalize_network_label(_other), do: "eip155:8453"

  defp format_price_summary(%{"avgCostBasis" => "varies"}, _endpoints), do: "Varies"

  defp format_price_summary(%{} = summary, endpoints) do
    avg = clean_text(summary["avgCostPerTransaction"], 24)
    min_a = clean_text(summary["minAmount"], 24)
    max_a = clean_text(summary["maxAmount"], 24)

    cond do
      avg != "" -> format_usd_amount(avg)
      min_a != "" and max_a != "" and min_a == max_a -> format_usd_amount(min_a)
      min_a != "" and max_a != "" -> "#{format_usd_amount(min_a)}–#{format_usd_amount(max_a)}"
      min_a != "" -> format_usd_amount(min_a)
      true -> fallback_price_from_endpoints(endpoints)
    end
  end

  defp format_price_summary(_other, endpoints), do: fallback_price_from_endpoints(endpoints)

  defp fallback_price_from_endpoints([%{"price" => price} | _])
       when is_binary(price) and price != "",
       do: price

  defp fallback_price_from_endpoints(_other), do: "Varies"

  defp format_endpoint_price(pricing) do
    # For "upto", amount may repeat the minimum, including a zero placeholder.
    case {price_number(pricing["minAmount"]), price_number(pricing["maxAmount"])} do
      {nil, nil} -> format_quoted_amount(price_number(pricing["amount"]), pricing["scheme"])
      {low, high} when low == :invalid or high == :invalid -> "Varies"
      {low, nil} when low == 0 -> "Varies"
      {low, nil} -> "From #{format_usd_amount(low)}"
      {low, high} -> format_price_range(low, high)
    end
  end

  defp format_price_range(low, high) when is_number(low) and low > high, do: "Varies"
  defp format_price_range(low, high) when low == high or high == 0, do: format_usd_amount(high)

  defp format_price_range(low, high) when is_nil(low) or low == 0,
    do: "Up to #{format_usd_amount(high)}"

  defp format_price_range(low, high), do: "#{format_usd_amount(low)}–#{format_usd_amount(high)}"

  defp format_quoted_amount(amount, _scheme) when not is_number(amount), do: "Varies"
  defp format_quoted_amount(amount, "upto") when amount == 0, do: "Varies"
  defp format_quoted_amount(amount, "upto"), do: "Up to #{format_usd_amount(amount)}"
  defp format_quoted_amount(amount, _scheme), do: format_usd_amount(amount)

  defp price_number(raw) when is_binary(raw) do
    raw = String.trim(raw)

    case Float.parse(raw) do
      {num, ""} when num >= 0 -> num
      _ when raw == "" -> nil
      _ -> :invalid
    end
  end

  defp price_number(nil), do: nil
  defp price_number(_raw), do: :invalid

  defp format_usd_amount(raw) when is_binary(raw) do
    case price_number(raw) do
      num when is_number(num) -> format_usd_amount(num)
      _ -> "$" <> String.trim(raw)
    end
  end

  defp format_usd_amount(num) when num == 0, do: "Free"

  defp format_usd_amount(num) do
    decimals = if num < 0.01, do: 4, else: 3
    "$" <> trim_trailing_zeros(:erlang.float_to_binary(num, decimals: decimals))
  end

  defp trim_trailing_zeros(str) do
    str
    |> String.replace(~r/0+$/, "")
    |> String.replace(~r/\.$/, "")
  end

  defp aggregate_quality(endpoints) when is_list(endpoints) do
    Enum.reduce(endpoints, {0, 0}, fn ep, {calls, payers} ->
      q = if is_map(ep) and is_map(ep["quality"]), do: ep["quality"], else: %{}
      c = parse_int(q["l30DaysTotalCalls"]) || 0
      p = parse_int(q["l30DaysUniquePayers"]) || 0
      {calls + c, max(payers, p)}
    end)
  end

  defp aggregate_quality(_other), do: {0, 0}

  defp extract_domain(domain, provider_url) do
    raw =
      cond do
        is_binary(domain) and String.trim(domain) != "" -> domain
        is_binary(provider_url) and String.trim(provider_url) != "" -> provider_url
        true -> ""
      end

    raw
    |> String.trim()
    |> parse_host()
    |> String.downcase()
    |> String.replace_prefix("www.", "")
  end

  defp parse_host(""), do: ""

  defp parse_host(str) do
    if String.contains?(str, "://") do
      URI.parse(str).host || ""
    else
      str |> String.split("/", parts: 2) |> hd()
    end
  end

  defp valid_https_url(url) when is_binary(url) do
    trimmed = String.trim(url)

    case URI.parse(trimmed) do
      %URI{scheme: "https", host: host} when is_binary(host) and host != "" -> trimmed
      _other -> nil
    end
  end

  defp valid_https_url(_other), do: nil

  defp normalize_method(method) when is_binary(method) do
    up = method |> String.trim() |> String.upcase()
    if up in ~w(GET POST PUT PATCH DELETE HEAD), do: up, else: "GET"
  end

  defp normalize_method(_other), do: "GET"

  defp normalize_category(cat) when is_binary(cat) and cat != "" do
    cat |> String.trim() |> String.downcase() |> String.slice(0, 32)
  end

  defp normalize_category(_other), do: "other"

  defp normalize_tags(tags) when is_list(tags) do
    tags
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&(&1 |> String.trim() |> String.downcase()))
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(6)
  end

  defp normalize_tags(_other), do: []

  defp sanitize_slug(str) do
    str
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\-]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 80)
  end

  defp parse_int(val) when is_integer(val), do: val

  defp parse_int(val) when is_binary(val) do
    case Integer.parse(String.trim(val)) do
      {n, ""} -> n
      _other -> nil
    end
  end

  defp parse_int(_other), do: nil

  defp clean_text(val, max) when is_binary(val), do: val |> String.trim() |> String.slice(0, max)
  defp clean_text(_other, _max), do: ""

  defp settings do
    Application.get_env(:regents, __MODULE__,
      enabled?: true,
      url: @default_url,
      page_size: @default_page_size
    )
  end
end
