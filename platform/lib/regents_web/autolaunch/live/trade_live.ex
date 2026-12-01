defmodule RegentsWeb.Autolaunch.TradeLive do
  @moduledoc """
  `/autolaunch/trade`: Single-player multi-venue DeFi DEX aggregator on Base
  (Uniswap V3, Aerodrome Slipstream, Aerodrome V2) and 24/7 tokenized stock spot
  router on Robinhood Chain (USDG <-> 25 stocks/ETFs plus 2-hop stock-to-stock
  rotations), backed by the exact same live quoter and ERC-8021 step builder as
  the REST API, WebMCP, hosted MCP (`/mcp/autolaunch`), and CLI.
  """

  use RegentsWeb, :live_view

  import RegentsWeb.Autolaunch.Components.AutolaunchHelpers, only: [current_human_id: 1]

  alias Phoenix.LiveView.AsyncResult
  alias Phoenix.LiveView.JS
  alias Regent.Primitives, as: P
  alias Regents.Autolaunch.Automations
  alias Regents.Autolaunch.Chain.{Abi, Multicall, Rpc}
  alias Regents.Autolaunch.Earn.Amount
  alias Regents.Autolaunch.Stocks.MarketData
  alias Regents.Autolaunch.Trade.{Answer, Catalog, Quote}
  alias RegentsWeb.Autolaunch.Components.StockSelect
  alias RegentsWeb.Autolaunch.{TradeAnswer, TradeComponent, UsdValue}
  alias RegentsWeb.NotFoundError

  @slippage_options [
    {10, "0.10%"},
    {50, "0.50%"},
    {100, "1.00%"},
    {300, "3.00%"}
  ]

  @empty_balances %{sell: nil, buy: nil}

  def mount(params, _session, socket) do
    if Catalog.enabled?() do
      {:ok, %{automations: automations}} = Automations.list()
      chains = Catalog.active_chains()

      {:ok,
       socket
       |> assign_new(:session_lease, fn -> nil end)
       |> assign(RegentsWeb.Autolaunch.PublicDocuments.page("/autolaunch/trade"))
       |> assign(pair_from_params(params, chains))
       |> assign(
         chains: chains,
         wallet: nil,
         balances: @empty_balances,
         picker: nil,
         search: "",
         category: "all",
         spread_symbol: nil,
         rate: AsyncResult.loading(),
         asset_pair: nil,
         quote: AsyncResult.loading(),
         quote_error: nil,
         scan: nil,
         plan: nil,
         strategy_inputs: %{
           "goal" => "best_stock_execution",
           "amount" => "100",
           "symbol" => "NVDA"
         },
         automations: automations,
         done: nil
       )}
    else
      raise NotFoundError
    end
  end

  def handle_params(params, _uri, socket) do
    pair = pair_from_params(params, socket.assigns.chains)
    ticker = if params["buy"] && !params["sell"], do: dual_ticker(pair.chain, pair.buy)

    {:noreply,
     socket
     |> assign(spread_symbol: ticker, picker: nil)
     |> apply_pair(pair)}
  end

  def handle_event("select_chain", %{"chain" => requested}, socket) do
    with {:ok, chain} <- Catalog.normalize_chain(requested),
         true <- chain in socket.assigns.chains and chain != socket.assigns.chain do
      change_pair(socket, pair_from_params(%{"chain" => requested}, socket.assigns.chains))
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("open_picker", %{"leg" => leg}, socket) when leg in ["sell", "buy"],
    do: {:noreply, assign(socket, picker: leg, search: "", category: "all")}

  def handle_event("close_picker", _params, socket), do: {:noreply, assign(socket, picker: nil)}

  def handle_event("search_assets", %{"search" => search}, socket) when is_binary(search),
    do: {:noreply, assign(socket, search: String.slice(search, 0, 80))}

  def handle_event("filter_assets", %{"category" => category}, socket)
      when category in ["all", "stocks", "crypto"],
      do: {:noreply, assign(socket, category: category)}

  def handle_event("select_asset", %{"symbol" => symbol}, socket),
    do: select_asset(socket, socket.assigns.picker, symbol)

  def handle_event("select_sell", %{"sell" => symbol}, socket),
    do: select_asset(socket, "sell", symbol)

  def handle_event("select_buy", %{"buy" => symbol}, socket),
    do: select_asset(socket, "buy", symbol)

  def handle_event("swap_direction", _params, socket),
    do: change_pair(socket, %{sell: socket.assigns.buy, buy: socket.assigns.sell})

  def handle_event("change_amount", %{"amount" => amount}, socket)
      when is_binary(amount) and byte_size(amount) <= 64 do
    if valid_amount?(amount, socket.assigns.sell_asset.decimals) do
      change_pair(socket, %{amount: String.trim(amount)}, true)
    else
      {:noreply, socket |> assign(amount: amount) |> fetch_quote()}
    end
  end

  def handle_event("portion", %{"percent" => percent}, socket)
      when percent in ["25", "50", "75", "100"] do
    case socket.assigns.balances.sell do
      balance when is_integer(balance) and balance > 0 ->
        units = div(balance * String.to_integer(percent), 100)
        amount = Amount.text(units, socket.assigns.sell_asset.decimals)
        handle_event("change_amount", %{"amount" => amount}, socket)

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("select_slippage", %{"bps" => value}, socket) do
    case slippage(value) do
      nil -> {:noreply, socket}
      bps -> change_pair(socket, %{slippage_bps: bps}, true)
    end
  end

  def handle_event("scan_spreads", params, socket) do
    params = params |> Map.take(~w(amount symbols)) |> Map.reject(fn {_, v} -> v == "" end)

    {:noreply,
     socket
     |> cancel_async(:scan)
     |> assign(scan: :loading)
     |> start_async(:scan, fn -> TradeAnswer.spreads(params) end)}
  end

  def handle_event("strategy_inputs", params, socket) do
    {:noreply, assign(socket, strategy_inputs: Map.delete(params, "_target"), plan: nil)}
  end

  def handle_event("preview_strategy", params, socket) do
    inputs =
      params
      |> Map.delete("_csrf_token")
      |> Map.reject(fn {_, value} -> is_binary(value) and String.trim(value) == "" end)

    {:noreply, assign(socket, strategy_inputs: params, plan: TradeAnswer.plan(inputs))}
  end

  def handle_event("refresh", %{"amount" => amount}, socket) when amount != socket.assigns.amount,
    do: handle_event("change_amount", %{"amount" => amount}, socket)

  def handle_event("refresh", _params, socket),
    do: {:noreply, socket |> fetch_quote() |> fetch_balances()}

  def handle_event("dismiss_done", _params, socket), do: {:noreply, assign(socket, done: nil)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  def handle_info({:trade_done, done}, socket),
    do: {:noreply, socket |> assign(done: done) |> fetch_balances()}

  def handle_info({:trade_wallet, address}, socket),
    do: {:noreply, socket |> assign(wallet: address) |> fetch_balances()}

  def handle_info(_notification, socket), do: {:noreply, socket}

  def handle_async(:balances, {:ok, {wallet, balances}}, %{assigns: %{wallet: wallet}} = socket),
    do: {:noreply, assign(socket, balances: balances)}

  def handle_async(:balances, {:ok, _previous_wallet}, socket), do: {:noreply, socket}

  def handle_async(:balances, {:exit, _}, socket),
    do: {:noreply, assign(socket, balances: @empty_balances)}

  def handle_async(:scan, {:ok, result}, socket) do
    RegentsWeb.Autolaunch.StockLive.cache_spreads(result)
    {:noreply, assign(socket, scan: result)}
  end

  def handle_async(:scan, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}
  def handle_async(:scan, {:exit, _reason}, socket), do: {:noreply, assign(socket, scan: :failed)}

  # An answer can already be in the mailbox when an empty entry cancels its read.
  def handle_async(:quote, _result, %{assigns: %{quote: %{failed: :invalid_amount}}} = socket),
    do: {:noreply, socket}

  def handle_async(:quote, {:ok, {:ok, quoted}}, socket) do
    {:noreply, assign(socket, quote: AsyncResult.ok(quoted), quote_error: nil)}
  end

  def handle_async(:quote, {:ok, {:error, reason}}, socket) do
    {_status, message} = Answer.refusal(reason)

    {:noreply,
     assign(socket,
       quote: AsyncResult.failed(AsyncResult.loading(), reason),
       quote_error: message
     )}
  end

  def handle_async(:quote, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:quote, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket,
       quote: AsyncResult.failed(AsyncResult.loading(), :chain_unavailable),
       quote_error: "Could not read live quotes just now. Try refreshing."
     )}
  end

  defp fetch_quote(socket) do
    %{chain: chain, sell: sell, buy: buy, amount: amount, slippage_bps: slippage_bps} =
      socket.assigns

    trimmed = String.trim(amount)

    if valid_amount?(trimmed, socket.assigns.sell_asset.decimals) do
      req = %{chain: chain, sell: sell, buy: buy, amount: trimmed, slippage_bps: slippage_bps}

      socket
      |> cancel_async(:quote)
      |> assign(quote: AsyncResult.loading(), quote_error: nil)
      |> start_async(:quote, fn -> Quote.quote(req) end)
    else
      message = if trimmed != "", do: elem(Answer.refusal(:invalid_amount), 1)

      socket
      |> cancel_async(:quote)
      |> assign(
        quote: AsyncResult.failed(AsyncResult.loading(), :invalid_amount),
        quote_error: message
      )
    end
  end

  defp pair_from_params(params, chains) do
    requested = normalize_chain(params["chain"])
    chain = if requested in chains, do: requested, else: List.first(chains, :base)
    asset_params = if is_nil(params["chain"]) or chain == requested, do: params, else: %{}
    {sell, buy} = resolve_assets(chain, asset_params)
    amount = normalized_amount(params["amount"], sell.decimals)

    %{
      chain: chain,
      assets: Catalog.assets(chain),
      sell: sell.symbol,
      buy: buy.symbol,
      sell_asset: sell,
      buy_asset: buy,
      amount: amount,
      slippage_bps: slippage(params["slippage"]) || 50
    }
  end

  defp normalize_chain(value) when is_binary(value) and byte_size(value) <= 16 do
    case Catalog.normalize_chain(String.downcase(value)) do
      {:ok, chain} -> chain
      _ -> nil
    end
  end

  defp normalize_chain(_), do: nil

  defp resolve_assets(chain, params) do
    {default_sell, default_buy} = if chain == :base, do: {"USDC", "WETH"}, else: {"USDG", "NVDA"}

    with {:ok, sell} <- Catalog.find_asset(chain, Map.get(params, "sell", default_sell)),
         {:ok, buy} <- Catalog.find_asset(chain, Map.get(params, "buy", default_buy)),
         true <- sell.symbol != buy.symbol do
      {sell, buy}
    else
      _ ->
        {:ok, sell} = Catalog.find_asset(chain, default_sell)
        {:ok, buy} = Catalog.find_asset(chain, default_buy)
        {sell, buy}
    end
  end

  defp normalized_amount(amount, decimals) do
    if valid_amount?(amount, decimals), do: String.trim(amount), else: "100"
  end

  defp valid_amount?(amount, decimals) when is_binary(amount) and byte_size(amount) <= 64,
    do: match?({:valid, _}, Amount.entry(amount, decimals))

  defp valid_amount?(_amount, _decimals), do: false

  defp slippage(value) when is_binary(value) and byte_size(value) <= 4 do
    case Integer.parse(value) do
      {bps, ""} when bps in 1..1000 -> bps
      _ -> nil
    end
  end

  defp slippage(_), do: nil

  defp dual_ticker(chain, symbol) do
    key = if chain == :base, do: :base_symbol, else: :robinhood_symbol
    Enum.find_value(Catalog.stock_pairs(), fn pair -> if pair[key] == symbol, do: pair.ticker end)
  end

  defp select_asset(socket, leg, requested) when leg in ["sell", "buy"] do
    %{chain: chain, sell: sell, buy: buy} = socket.assigns

    case Catalog.find_asset(chain, requested) do
      {:ok, %{symbol: symbol}} ->
        pair =
          case leg do
            "sell" -> %{sell: symbol, buy: if(symbol == buy, do: sell, else: buy)}
            "buy" -> %{buy: symbol, sell: if(symbol == sell, do: buy, else: sell)}
          end

        change_pair(socket, pair)

      _ ->
        {:noreply, socket}
    end
  end

  defp select_asset(socket, _leg, _symbol), do: {:noreply, socket}

  defp change_pair(socket, changes, replace \\ false) do
    pair = Map.merge(socket.assigns, changes)
    {:ok, sell} = Catalog.find_asset(pair.chain, pair.sell)

    params = %{
      "chain" => Atom.to_string(pair.chain),
      "sell" => pair.sell,
      "buy" => pair.buy,
      "amount" => normalized_amount(pair.amount, sell.decimals),
      "slippage" => Integer.to_string(pair.slippage_bps)
    }

    if connected?(socket) do
      {:noreply,
       push_patch(socket, to: "/autolaunch/trade?" <> URI.encode_query(params), replace: replace)}
    else
      handle_params(params, nil, socket)
    end
  end

  defp apply_pair(socket, pair) do
    key = {pair.chain, pair.sell, pair.buy}
    reload_assets? = socket.assigns.asset_pair != key
    socket = socket |> assign(pair) |> assign(asset_pair: key) |> fetch_quote()
    if reload_assets?, do: socket |> fetch_balances() |> fetch_rate(), else: socket
  end

  defp fetch_balances(socket) do
    %{wallet: wallet, chain: chain, sell_asset: sell, buy_asset: buy} = socket.assigns
    socket = socket |> cancel_async(:balances) |> assign(balances: @empty_balances)

    if wallet do
      start_async(socket, :balances, fn ->
        {wallet, bounded_balances(chain, wallet, sell.address, buy.address)}
      end)
    else
      socket
    end
  end

  # Bound head verification and both token reads together. A provider failure
  # stays inside the supervised task, and navigating away cancels the stream.
  defp bounded_balances(chain, wallet, sell, buy) do
    results =
      Task.Supervisor.async_stream_nolink(
        Regents.Autolaunch.TaskSupervisor,
        [{sell, buy}],
        fn {sold, bought} -> read_balances(chain, wallet, sold, bought) end,
        timeout: 3_000,
        on_timeout: :kill_task
      )

    case Enum.to_list(results) do
      [{:ok, balances}] -> balances
      _ -> @empty_balances
    end
  end

  defp read_balances(chain, wallet, sell, buy) do
    call = Abi.encode_erc20("balance_of", [wallet])

    with {:ok, lab} <- Catalog.lab(chain),
         opts = Catalog.rpc_opts(chain, lab),
         {:ok, head} <- Rpc.latest_block(opts),
         {:ok, [sold, bought]} <- Multicall.read([{sell, call}, {buy, call}], head, opts) do
      %{sell: balance_units(sold), buy: balance_units(bought)}
    else
      _ -> @empty_balances
    end
  end

  defp balance_units(<<units::256>>), do: units
  defp balance_units(_unavailable), do: nil

  defp fetch_rate(socket) do
    %{chain: chain, sell_asset: sell, buy_asset: buy} = socket.assigns
    asset = priced_asset(sell, buy)

    assign_async(socket, :rate, fn -> {:ok, %{rate: asset_rate(chain, asset)}} end, reset: true)
  end

  defp asset_rate(_chain, nil), do: nil

  defp asset_rate(chain, asset) do
    # Catalog addresses describe mainnet assets. A fork's units have no dollar value.
    case Catalog.lab(chain) do
      {:ok, %{chain_id: id}} when id == asset.chain_id ->
        if asset.category == "stock",
          do: MarketData.stock_price(chain, asset.symbol),
          else: Decimal.new(1)

      _unavailable ->
        nil
    end
  end

  defp priced_asset(sell, buy) do
    Enum.find([buy, sell], &(&1.symbol in ["USDC", "USDG"])) ||
      Enum.find([buy, sell], &(&1.category == "stock"))
  end

  defp usd_summary(quote, %{ok?: true, result: %Decimal{} = rate}) do
    if priced_asset(quote.sell, quote.buy) == quote.buy do
      "Estimated value " <> UsdValue.dollars(Decimal.mult(quote.best.formatted_out, rate))
    else
      "Sell value " <> UsdValue.dollars(Decimal.mult(quote.formatted_in, rate))
    end
  end

  defp usd_summary(_quote, _rate), do: nil

  defp savings([best, next | _]) do
    %{
      bps: div((best.amount_out - next.amount_out) * 10_000, next.amount_out),
      label: next.label,
      tied?: best.amount_out == next.amount_out
    }
  end

  defp savings(_), do: nil

  defp presets(symbol) when symbol in ["USDC", "USDG", "EURC"], do: ["10", "100", "1000"]
  defp presets("cbBTC"), do: ["0.005", "0.01", "0.05"]
  defp presets(_other), do: ["0.1", "1", "5"]

  defp slippage_options(bps) do
    if List.keymember?(@slippage_options, bps, 0) do
      @slippage_options
    else
      Enum.sort([{bps, Rpc.format_units(bps, 2) <> "%"} | @slippage_options])
    end
  end

  defp cli_command(chain, sell, buy, amount, bps) do
    "regents autolaunch trade quote --chain #{chain} --sell #{sell} --buy #{buy} --amount #{amount} --slippage-bps #{bps}"
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        human_id: current_human_id(assigns[:access_context]),
        slippage_options: slippage_options(assigns.slippage_bps)
      )

    ~H"""
    <article class="trade">
      <aside :if={@done} id="trade-done" class="token-swap__toast" role="status">
        <div>
          <strong>{@done.title}</strong>
          <p>{@done.line}</p>
        </div>
        <P.button type="button" variant="quiet" phx-click="dismiss_done" aria-label="Dismiss">
          <Regent.Icons.icon name="x" class="dismiss-icon" />
        </P.button>
      </aside>

      <header class="trade__header">
        <div class="trade__intro">
          <h1>Trade</h1>
          <p>
            Compare live swap quotes on Base and Robinhood Chain.
            <.link navigate={~p"/autolaunch/stocks"}>Browse stocks</.link>
          </p>
        </div>
        <P.last_read
          id="trade-read"
          at={@quote.ok? && DateTime.from_unix!(@quote.result.block.timestamp)}
          phx-click="refresh"
          label="Refresh live quotes"
        />
      </header>

      <div class="trade__chains" role="group" aria-label="Network">
        <button
          :for={chain <- @chains}
          type="button"
          class="trade__pill"
          aria-pressed={to_string(@chain == chain)}
          phx-click="select_chain"
          phx-value-chain={Atom.to_string(chain)}
        >
          {Catalog.chain_name(chain)}
        </button>
      </div>

      <section class="trade__grid">
        <div class="trade__card">
          <div class="trade__selectors">
            <.asset_leg
              leg="sell"
              label="Sell"
              asset={@sell_asset}
              balance={@balances[:sell]}
              open={@picker == "sell"}
            />

            <button
              type="button"
              class="trade__flip"
              phx-click="swap_direction"
              aria-label="Swap sell and buy assets"
              title="Swap direction"
            >
              ↔
            </button>

            <.asset_leg
              leg="buy"
              label="Buy"
              asset={@buy_asset}
              balance={@balances[:buy]}
              open={@picker == "buy"}
            />
          </div>

          <.asset_picker
            :if={@picker}
            leg={@picker}
            selected={if @picker == "sell", do: @sell, else: @buy}
            assets={@assets}
            search={@search}
            category={@category}
          />

          <form phx-change="change_amount" phx-submit="refresh" class="rg-field trade__amount">
            <div class="trade__amount-head">
              <label for="trade-amount">Amount ({@sell})</label>
              <div
                :if={is_integer(@balances[:sell]) and @balances[:sell] > 0}
                class="trade__presets"
                role="group"
                aria-label="Portion of sell balance"
              >
                <button
                  :for={{percent, label} <- [{25, "25%"}, {50, "50%"}, {75, "75%"}, {100, "Max"}]}
                  type="button"
                  class="trade__pill"
                  phx-click="portion"
                  phx-value-percent={percent}
                >
                  {label}
                </button>
              </div>
            </div>
            <div class="trade__amount-row">
              <input
                id="trade-amount"
                name="amount"
                type="text"
                value={@amount}
                inputmode="decimal"
                maxlength="64"
                autocomplete="off"
                spellcheck="false"
                phx-debounce="300"
                placeholder="100"
              />
              <div
                :if={@balances[:sell] in [nil, 0]}
                class="trade__presets"
                role="group"
                aria-label={"Presets in #{@sell}"}
              >
                <button
                  :for={preset <- presets(@sell)}
                  type="button"
                  class="trade__pill"
                  phx-click="change_amount"
                  phx-value-amount={preset}
                >
                  {if @sell in ["USDC", "USDG"], do: "$"}{preset}
                </button>
              </div>
            </div>
          </form>

          <div class="trade__slippage" role="group" aria-label="Max slippage">
            <span class="trade__label">Max slippage</span>
            <div class="trade__presets">
              <button
                :for={{bps, label} <- @slippage_options}
                type="button"
                class="trade__pill"
                aria-pressed={to_string(@slippage_bps == bps)}
                phx-click="select_slippage"
                phx-value-bps={bps}
              >
                {label}
              </button>
            </div>
          </div>

          <.live_component
            module={TradeComponent}
            id="trade-wallet-panel"
            chain={@chain}
            sell={@sell}
            buy={@buy}
            amount={@amount}
            slippage_bps={@slippage_bps}
            quote_ready?={@quote.ok?}
            session_lease={@session_lease}
            current_human_id={@human_id}
          />
        </div>

        <div class="trade__card">
          <div class="trade__card-head">
            <h2>Live quotes</h2>
            <span class="trade__badge">{Catalog.chain_name(@chain)}</span>
          </div>

          <div :if={@quote.loading} class="trade__waiting" aria-busy="true">
            <span class="loading-block"></span>
          </div>

          <p :if={@quote_error} class="trade__error" role="alert">
            {@quote_error}
          </p>

          <div :if={@quote.ok?} class="trade__summary">
            <div class="trade__best">
              <span class="trade__label">Best estimated receive</span>
              <strong>{@quote.result.best.formatted_out} {@quote.result.buy.symbol}</strong>
              <small :if={value = usd_summary(@quote.result, @rate)}>{value}</small>
              <small>
                1 {@quote.result.sell.symbol} ≈ {@quote.result.execution_price} {@quote.result.buy.symbol} · Min receive {@quote.result.formatted_min_out} {@quote.result.buy.symbol}
              </small>
            </div>

            <div :if={saving = savings(@quote.result.quotes)} class="trade__comparison">
              <strong :if={saving.bps > 0}>+{saving.bps} bps better than {saving.label}</strong>
              <span :if={saving.bps == 0}>{if saving.tied?,
                do: "Same output as",
                else: "Less than 1 bp better than"} {saving.label}</span>
              <span :if={saving.bps >= 100} class="trade__spread-warning">Wide venue spread · Review the minimum receive.</span>
            </div>
            <div class="trade__venues">
              <div
                :for={venue <- @quote.result.quotes}
                class={[
                  "trade__venue",
                  venue.amount_out == @quote.result.best.amount_out && "trade__venue--best"
                ]}
              >
                <div>
                  <strong>{venue.label}</strong>
                  <span :if={venue.kind == :robinhood_two_hop} class="trade__muted">
                    via {venue.params.formatted_usdg_out} USDG
                  </span>
                </div>
                <div class="trade__venue-out">
                  <span>{venue.formatted_out} {@quote.result.buy.symbol}</span>
                  <small>
                    {if venue.amount_out == @quote.result.best.amount_out,
                      do: "Best",
                      else: "#{venue.bps_vs_best} bps"}
                  </small>
                </div>
              </div>
            </div>

            <p class="trade__block">
              Quoted at block {Integer.to_string(@quote.result.block.number)}, <time datetime={
                DateTime.to_iso8601(DateTime.from_unix!(@quote.result.block.timestamp))
              }>{Calendar.strftime(DateTime.from_unix!(@quote.result.block.timestamp), "%-d %b %Y, %H:%M:%S UTC")}</time>.
            </p>
          </div>
        </div>
      </section>

      <.research
        spread_symbol={@spread_symbol}
        scan={@scan}
        plan={@plan}
        strategy_inputs={@strategy_inputs}
      />

      <section id="automations" class="trade__agent" aria-label="Recurring agent reads">
        <h2>Automations</h2>
        <ul>
          <li :for={item <- @automations}>
            <a href={item.bundle_url}>{item.title}</a> · <code>{item.cron}</code> UTC
          </li>
        </ul>
        <p>
          Subscribe via <a href="/autolaunch/feed.xml">RSS</a>
          or <a href="/api/v1/autolaunch/feed.json">JSON Feed</a>.
        </p>
      </section>

      <section class="trade__agent" aria-label="Agent and CLI access">
        <h2>Automate via MCP, WebMCP, or CLI</h2>
        <p>
          Every quote and non-custodial Builder-Code step on this page is exposed identically via <code>autolaunch_trade_assets</code>, <code>autolaunch_trade_quote</code>, and
          <code>autolaunch_trade_prepare</code>
          on <code>/mcp/autolaunch</code>
          and browser WebMCP.
        </p>
        <pre><code>{cli_command(@chain, @sell, @buy, @amount, @slippage_bps)}</code></pre>
      </section>
    </article>
    """
  end

  defp asset_leg(assigns) do
    ~H"""
    <form class="trade__leg" phx-change={"select_#{@leg}"}>
      <label for={"trade-#{@leg}"}>{@label}</label>
      <input type="hidden" name={@leg} value={@asset.symbol} />
      <button
        type="button"
        id={"trade-#{@leg}"}
        class="trade__asset"
        aria-label={"#{@label} asset, #{@asset.symbol}"}
        aria-haspopup="dialog"
        aria-expanded={to_string(@open)}
        aria-controls={if @open, do: "trade-picker"}
        phx-click={if @open, do: "close_picker", else: "open_picker"}
        phx-value-leg={@leg}
      >
        <.asset_mark asset={@asset} />
        <span class="trade__asset-copy">
          <strong>{@asset.symbol}</strong>
          <small>{@asset.name}</small>
        </span>
        <Regent.Icons.icon name="chevron-down" class="trade__chevron" />
      </button>
      <small :if={is_integer(@balance)} class="trade__balance">
        Balance {Rpc.format_units(@balance, @asset.decimals)} {@asset.symbol}
      </small>
    </form>
    """
  end

  defp asset_picker(assigns) do
    query = assigns.search |> String.trim() |> String.downcase()

    matches =
      Enum.filter(assigns.assets, fn asset ->
        matches_category?(asset.category, assigns.category) and
          String.contains?(
            String.downcase("#{asset.symbol} #{asset.name} #{asset.category}"),
            query
          )
      end)

    assigns = assign(assigns, :matches, matches)

    ~H"""
    <section
      id="trade-picker"
      class="trade__picker"
      role="dialog"
      aria-labelledby="trade-picker-title"
      phx-window-keydown={picker_action("close_picker", @leg)}
      phx-key="Escape"
    >
      <div class="trade__card-head">
        <h2 id="trade-picker-title">{if @leg == "sell", do: "Sell asset", else: "Buy asset"}</h2>
        <button
          type="button"
          class="trade__pill"
          aria-label="Close asset picker"
          phx-click={picker_action("close_picker", @leg)}
        >Close</button>
      </div>
      <form phx-change="search_assets" phx-submit="search_assets" role="search">
        <input
          id={"trade-search-#{@leg}"}
          type="search"
          name="search"
          value={@search}
          aria-label="Search by symbol, name or category"
          placeholder="Search by symbol, name or category"
          maxlength="64"
          autocomplete="off"
          phx-mounted={JS.focus()}
        />
      </form>
      <div class="trade__presets" role="group" aria-label="Asset category">
        <button
          :for={
            {key, label} <- [{"all", "All"}, {"stocks", "Stocks"}, {"crypto", "Crypto & Stables"}]
          }
          type="button"
          class="trade__pill"
          aria-pressed={to_string(@category == key)}
          phx-click="filter_assets"
          phx-value-category={key}
        >{label}</button>
      </div>
      <ul id="trade-assets" class="trade__options">
        <li :for={asset <- @matches}>
          <button
            type="button"
            class="trade__option"
            aria-pressed={to_string(asset.symbol == @selected)}
            phx-click={picker_action("select_asset", @leg)}
            phx-value-symbol={asset.symbol}
          >
            <.asset_mark asset={asset} />
            <span class="trade__asset-copy">
              <strong>{asset.symbol}</strong>
              <small>{asset.name}</small>
            </span>
            <span class="trade__category">{asset.category}</span>
          </button>
        </li>
      </ul>
      <p :if={@matches == []} class="trade__empty" role="status">No matching assets.</p>
    </section>
    """
  end

  defp matches_category?(_category, "all"), do: true
  defp matches_category?(category, "stocks"), do: category == "stock"
  defp matches_category?(category, "crypto"), do: category != "stock"

  defp picker_action(event, leg), do: JS.push(event) |> JS.focus(to: "#trade-#{leg}")

  defp asset_mark(assigns) do
    ~H"""
    <StockSelect.stock_logo :if={@asset.category == "stock"} stock={@asset} />
    <span
      :if={@asset.category != "stock"}
      class="trade__coin"
      data-symbol={@asset.symbol}
      aria-hidden="true"
    >{coin_mark(@asset.symbol)}</span>
    """
  end

  defp coin_mark(symbol) when symbol in ["USDC", "USDG"], do: "$"
  defp coin_mark(symbol) when symbol in ["WETH", "cbETH", "wstETH"], do: "Ξ"
  defp coin_mark("cbBTC"), do: "₿"
  defp coin_mark("EURC"), do: "€"
  defp coin_mark(symbol), do: String.first(symbol)

  @doc false
  def research(assigns) do
    ~H"""
    <section class="trade__grid" aria-label="Market research">
      <details id="spreads" class="trade__research" open={!!assigns[:spread_symbol]}>
        <summary>Live spreads</summary>
        <form phx-submit="scan_spreads" class="rg-field">
          <label for="spread-amount">USD notional</label>
          <input id="spread-amount" name="amount" value="100" inputmode="decimal" required />
          <label for="spread-symbols">Stock symbols</label>
          <input
            id="spread-symbols"
            name="symbols"
            value={assigns[:spread_symbol]}
            placeholder="All ten, or AAPL,NVDA"
          />
          <P.button type="submit">Compare prices</P.button>
        </form>
        <p :if={@scan == :loading} role="status">Reading Base and Robinhood quotes…</p>
        <p :if={@scan == :failed} role="alert">The scan was interrupted. Try again.</p>
        <p :for={{:error, error} <- [@scan]} role="alert">{error.message}</p>
        <div :for={{:ok, scan} <- [@scan]} aria-live="polite">
          <p>
            Prices per share for a {scan.amount} USD buy. Positive spreads mean Base costs more. Each sale needs a separate quote and inventory on that chain.
          </p>
          <ul>
            <li :for={row <- scan.spreads}>
              <strong>{row.ticker}</strong>
              · {row.spread_bps} bps
              <div>Base {row.base_price_usd} USDC · Robinhood {row.robinhood_price_usd} USDG</div>
            </li>
            <li :for={error <- scan.errors}>
              {error.ticker} · {error.chain} · {String.replace(error.reason, "_", " ")}
            </li>
          </ul>
        </div>
      </details>

      <details id="strategy" class="trade__research">
        <summary>Strategy planner</summary>
        <form phx-change="strategy_inputs" phx-submit="preview_strategy" class="rg-field">
          <label for="strategy-goal">Goal</label>
          <select id="strategy-goal" name="goal">
            <option
              :for={
                {key, label} <- [
                  {"best_stock_execution", "Compare execution"},
                  {"optimize_yield", "Compare yields"},
                  {"idle_cash_to_tbill_sgov", "Park idle USDG"},
                  {"stock_rotation", "Rotate stocks"}
                ]
              }
              value={key}
              selected={@strategy_inputs["goal"] == key}
            >
              {label}
            </option>
          </select>
          <label for="strategy-amount">{if @strategy_inputs["goal"] == "stock_rotation",
            do: "Shares held",
            else: "Cash amount"}</label>
          <input
            id="strategy-amount"
            name="amount"
            value={@strategy_inputs["amount"]}
            inputmode="decimal"
            required
          />
          <div :if={@strategy_inputs["goal"] == "best_stock_execution"} class="rg-field">
            <label for="strategy-symbol">Stock</label>
            <input
              id="strategy-symbol"
              name="symbol"
              value={@strategy_inputs["symbol"] || "NVDA"}
              required
            />
          </div>
          <details :if={@strategy_inputs["goal"] == "best_stock_execution"}>
            <summary>Quote observations</summary>
            <p>
              Compare recent minimum shares and gas for funded venues, or preview the steps to collect quotes.
            </p>
            <label for="strategy-observations">Quote JSON</label>
            <textarea id="strategy-observations" name="execution_quotes">{@strategy_inputs["execution_quotes"]}</textarea>
          </details>
          <div :if={@strategy_inputs["goal"] == "stock_rotation"} class="rg-field">
            <label for="strategy-chain">Network</label>
            <select id="strategy-chain" name="chain">
              <option value="robinhood" selected={@strategy_inputs["chain"] != "base"}>
                Robinhood
              </option>
              <option value="base" selected={@strategy_inputs["chain"] == "base"}>Base</option>
            </select>
            <label for="strategy-sell">Sell stock</label>
            <input
              id="strategy-sell"
              name="sell"
              value={@strategy_inputs["sell"] || "AAPL"}
              required
            />
            <label for="strategy-buy">Buy stock</label>
            <input id="strategy-buy" name="buy" value={@strategy_inputs["buy"] || "NVDA"} required />
          </div>
          <div :if={@strategy_inputs["goal"] == "idle_cash_to_tbill_sgov"} class="rg-field">
            <label for="strategy-destination">Destination</label>
            <select id="strategy-destination" name="preference">
              <option value="sgov" selected={@strategy_inputs["preference"] != "steakhouse"}>
                SGOV
              </option>
              <option value="steakhouse" selected={@strategy_inputs["preference"] == "steakhouse"}>
                Steakhouse USDG
              </option>
            </select>
          </div>
          <div :if={@strategy_inputs["goal"] == "optimize_yield"} class="rg-field">
            <label for="strategy-asset">Deposit asset</label>
            <select id="strategy-asset" name="asset">
              <option value="USDC" selected={@strategy_inputs["asset"] != "USDG"}>USDC</option>
              <option value="USDG" selected={@strategy_inputs["asset"] == "USDG"}>USDG</option>
            </select>
            <label for="strategy-product">Current vault</label>
            <input
              id="strategy-product"
              name="current_product"
              value={@strategy_inputs["current_product"]}
              placeholder="Earn product ID, if invested"
            />
            <label for="strategy-rate">Current APY (bps)</label>
            <input
              id="strategy-rate"
              name="current_apy_bps"
              value={@strategy_inputs["current_apy_bps"]}
              inputmode="numeric"
            />
            <label for="strategy-gas">Gas (USD)</label>
            <input
              id="strategy-gas"
              name="gas_usd"
              value={@strategy_inputs["gas_usd"]}
              inputmode="decimal"
            />
            <label for="strategy-observed">Observed rates</label>
            <input
              id="strategy-observed"
              name="vault_apys"
              value={@strategy_inputs["vault_apys"]}
              placeholder="JSON of Earn product IDs to APY in bps"
            />
          </div>
          <div :if={@strategy_inputs["goal"] != "optimize_yield"} class="rg-field">
            <label for="strategy-slippage">Slippage (bps)</label>
            <input
              id="strategy-slippage"
              name="slippage_bps"
              value={@strategy_inputs["slippage_bps"] || "50"}
              inputmode="numeric"
            />
          </div>
          <P.button type="submit">Preview plan</P.button>
        </form>
        <p :for={{:error, error} <- [@plan]} role="alert">{error.message}</p>
        <div :for={{:ok, plan} <- [@plan]} aria-live="polite">
          <p>Conditional plan · {plan.amount} · Owner signs each transaction.</p>
          <p :if={plan.comparison[:selected]}>Selected destination · {plan.comparison.selected}</p>
          <p :if={plan.comparison[:rule]}>{plan.comparison.rule}</p>
          <ul :if={plan.comparison[:candidates]}>
            <li :for={row <- plan.comparison.candidates}>
              {row.product} · {if row.uplift_bps,
                do: "#{row.uplift_bps} bps uplift",
                else: "APY needed"}
              <span :if={row.gas_breakeven_days}> · {row.gas_breakeven_days} days to recover gas</span>
            </li>
          </ul>
          <ol>
            <li :for={step <- plan.steps}>
              <code>{step.tool}</code> · {step.condition}
              <pre>{Jason.encode!(step.arguments)}</pre>
              <span :for={{field, source} <- step[:bindings] || %{}}>{field} · {source}</span>
            </li>
          </ol>
          <details>
            <summary>Full plan</summary><pre>{Jason.encode!(plan, pretty: true)}</pre>
          </details>
        </div>
      </details>
    </section>
    """
  end
end
