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
  alias Regents.Autolaunch.Automations
  alias Regents.Autolaunch.Trade.{Answer, Catalog, Quote}
  alias RegentsWeb.Autolaunch.{TradeAnswer, TradeComponent}
  alias RegentsWeb.NotFoundError

  @slippage_options [
    {10, "0.10%"},
    {50, "0.50%"},
    {100, "1.00%"},
    {300, "3.00%"}
  ]

  def mount(params, _session, socket) do
    if Catalog.enabled?() do
      {:ok, %{automations: automations}} = Automations.list()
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
         scan: nil,
         plan: nil,
         strategy_inputs: %{
           "goal" => "best_stock_execution",
           "amount" => "100",
           "symbol" => "NVDA"
         },
         automations: automations,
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

  def handle_event("refresh", _params, socket), do: {:noreply, fetch_quote(socket)}
  def handle_event("dismiss_done", _params, socket), do: {:noreply, assign(socket, done: nil)}

  def handle_info({:trade_done, done}, socket), do: {:noreply, assign(socket, done: done)}

  def handle_async(:scan, {:ok, result}, socket), do: {:noreply, assign(socket, scan: result)}
  def handle_async(:scan, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}
  def handle_async(:scan, {:exit, _reason}, socket), do: {:noreply, assign(socket, scan: :failed)}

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

      <.research scan={@scan} plan={@plan} strategy_inputs={@strategy_inputs} />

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

  @doc false
  def research(assigns) do
    ~H"""
    <section class="trade__grid" aria-label="Market research">
      <details id="spreads" class="trade__research">
        <summary>Live spreads</summary>
        <form phx-submit="scan_spreads" class="rg-field">
          <label for="spread-amount">USD notional</label>
          <input id="spread-amount" name="amount" value="100" inputmode="decimal" required />
          <label for="spread-symbols">Stock symbols</label>
          <input id="spread-symbols" name="symbols" placeholder="All ten, or AAPL,NVDA" />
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
