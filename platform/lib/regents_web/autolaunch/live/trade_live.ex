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
  alias Regent.Primitives, as: P
  alias Regents.Autolaunch.Trade.{Answer, Catalog, Quote}
  alias RegentsWeb.Autolaunch.TradeComponent
  alias RegentsWeb.NotFoundError

  @slippage_options [
    {10, "0.10%"},
    {50, "0.50%"},
    {100, "1.00%"},
    {300, "3.00%"}
  ]

  def mount(params, _session, socket) do
    if Catalog.enabled?() do
      chains = Catalog.active_chains()
      chain = initial_chain(params["chain"], chains)
      {sell, buy, amount} = default_pair(chain)
      buy = initial_buy(chain, params["buy"], sell, buy)

      {:ok,
       socket
       |> assign(RegentsWeb.Autolaunch.PublicDocuments.page("/autolaunch/trade"))
       |> assign(
         chains: chains,
         chain: chain,
         assets: Catalog.assets(chain),
         sell: sell,
         buy: buy,
         amount: amount,
         slippage_bps: 50,
         slippage_options: @slippage_options,
         quote: AsyncResult.loading(),
         quote_error: nil,
         done: nil
       )
       |> fetch_quote()}
    else
      raise NotFoundError
    end
  end

  def handle_event("select_chain", %{"chain" => chain_str}, socket) do
    case Catalog.normalize_chain(chain_str) do
      {:ok, chain} ->
        if chain in socket.assigns.chains do
          {sell, buy, amount} = default_pair(chain)

          {:noreply,
           socket
           |> assign(
             chain: chain,
             assets: Catalog.assets(chain),
             sell: sell,
             buy: buy,
             amount: amount
           )
           |> fetch_quote()}
        else
          {:noreply, socket}
        end

      {:error, _reason} ->
        {:noreply, socket}
    end
  end

  def handle_event("select_sell", %{"sell" => sell}, socket) do
    buy =
      if sell == socket.assigns.buy,
        do: socket.assigns.sell,
        else: socket.assigns.buy

    {:noreply, socket |> assign(sell: sell, buy: buy) |> fetch_quote()}
  end

  def handle_event("select_buy", %{"buy" => buy}, socket) do
    sell =
      if buy == socket.assigns.sell,
        do: socket.assigns.buy,
        else: socket.assigns.sell

    {:noreply, socket |> assign(sell: sell, buy: buy) |> fetch_quote()}
  end

  def handle_event("swap_direction", _params, socket) do
    {:noreply,
     socket
     |> assign(sell: socket.assigns.buy, buy: socket.assigns.sell)
     |> fetch_quote()}
  end

  def handle_event("change_amount", %{"amount" => amount}, socket) when is_binary(amount) do
    {:noreply, socket |> assign(amount: amount) |> fetch_quote()}
  end

  def handle_event("select_slippage", %{"bps" => bps_str}, socket) do
    case Integer.parse(bps_str) do
      {bps, ""} when bps in [10, 50, 100, 300] ->
        {:noreply, socket |> assign(slippage_bps: bps) |> fetch_quote()}

      _other ->
        {:noreply, socket}
    end
  end

  def handle_event("refresh", _params, socket), do: {:noreply, fetch_quote(socket)}
  def handle_event("dismiss_done", _params, socket), do: {:noreply, assign(socket, done: nil)}

  def handle_info({:trade_done, done}, socket), do: {:noreply, assign(socket, done: done)}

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

    if trimmed == "" do
      socket
      |> cancel_async(:quote)
      |> assign(quote: AsyncResult.failed(AsyncResult.loading(), :empty), quote_error: nil)
    else
      req = %{chain: chain, sell: sell, buy: buy, amount: trimmed, slippage_bps: slippage_bps}

      socket
      |> cancel_async(:quote)
      |> assign(quote: AsyncResult.loading(), quote_error: nil)
      |> start_async(:quote, fn -> Quote.quote(req) end)
    end
  end

  defp initial_chain(requested, chains) do
    case Catalog.normalize_chain(requested) do
      {:ok, chain} -> if chain in chains, do: chain, else: List.first(chains, :base)
      _ -> List.first(chains, :base)
    end
  end

  defp initial_buy(chain, requested, sell, default) do
    case Catalog.find_asset(chain, requested) do
      {:ok, %{symbol: symbol}} when symbol != sell -> symbol
      _ -> default
    end
  end

  defp default_pair(:base), do: {"USDC", "WETH", "100"}
  defp default_pair(:robinhood), do: {"USDG", "NVDA", "100"}

  defp presets(symbol) when symbol in ["USDC", "USDG", "EURC"], do: ["10", "100", "1000"]
  defp presets("cbBTC"), do: ["0.005", "0.01", "0.05"]
  defp presets(_other), do: ["0.1", "1", "5"]

  defp cli_command(chain, sell, buy, amount, bps) do
    "regents autolaunch trade quote --chain #{chain} --sell #{sell} --buy #{buy} --amount #{amount} --slippage-bps #{bps}"
  end

  def render(assigns) do
    assigns = assign(assigns, human_id: current_human_id(assigns.access_context))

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
            Compare Base quotes from Uniswap V3 and Aerodrome, or trade stock tokens against USDG
            on Robinhood Chain. Choose a pair to see how much you would receive.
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
            <form phx-change="select_sell" class="rg-field">
              <label for="trade-sell">Sell</label>
              <select id="trade-sell" name="sell">
                <option :for={asset <- @assets} value={asset.symbol} selected={asset.symbol == @sell}>
                  {asset.symbol} — {asset.name}
                </option>
              </select>
            </form>

            <button
              type="button"
              class="trade__flip"
              phx-click="swap_direction"
              aria-label="Swap sell and buy assets"
              title="Swap direction"
            >
              ↔
            </button>

            <form phx-change="select_buy" class="rg-field">
              <label for="trade-buy">Buy</label>
              <select id="trade-buy" name="buy">
                <option :for={asset <- @assets} value={asset.symbol} selected={asset.symbol == @buy}>
                  {asset.symbol} — {asset.name}
                </option>
              </select>
            </form>
          </div>

          <form phx-change="change_amount" phx-submit="refresh" class="rg-field">
            <label for="trade-amount">Amount ({@sell})</label>
            <div class="trade__amount-row">
              <input
                id="trade-amount"
                name="amount"
                type="text"
                value={@amount}
                inputmode="decimal"
                autocomplete="off"
                spellcheck="false"
                phx-debounce="300"
                placeholder="100"
              />
              <div class="trade__presets">
                <button
                  :for={preset <- presets(@sell)}
                  type="button"
                  class="trade__pill"
                  phx-click="change_amount"
                  phx-value-amount={preset}
                >
                  {preset}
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
            <h2>Live Route Comparison</h2>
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
              <small>
                1 {@quote.result.sell.symbol} ≈ {@quote.result.execution_price} {@quote.result.buy.symbol} · Min receive {@quote.result.formatted_min_out} {@quote.result.buy.symbol}
              </small>
            </div>

            <div class="trade__venues">
              <div
                :for={venue <- @quote.result.quotes}
                class={["trade__venue", venue.bps_vs_best == 0 && "trade__venue--best"]}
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
                    {if venue.bps_vs_best == 0, do: "Best", else: "#{venue.bps_vs_best} bps"}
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
end
