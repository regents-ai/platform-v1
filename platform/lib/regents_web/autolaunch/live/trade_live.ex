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
  alias Regents.Autolaunch.MarketIntelligence
  alias Regents.Autolaunch.Stocks.MarketData
  alias Regents.Autolaunch.Trade.{Answer, Catalog, Quote, Spreads}
  alias RegentsWeb.Autolaunch.Components.StockSelect
  alias RegentsWeb.Autolaunch.{TradeAnswer, TradeComponent, UsdValue}
  alias RegentsWeb.NotFoundError

  # The wallet panel owns the review, including closures after a wallet change or receipt.
  # Observe its lifecycle so the quote clock follows those transitions too.
  defmodule WalletPanel do
    @moduledoc false
    use Phoenix.LiveComponent

    def mount(socket) do
      {:ok, socket} = TradeComponent.mount(socket)
      {:ok, attach_hook(socket, :quote_clock, :after_render, &report_review/1)}
    end

    defdelegate update(assigns, socket), to: TradeComponent
    defdelegate render(assigns), to: TradeComponent
    defdelegate handle_event(event, params, socket), to: TradeComponent
    defdelegate handle_async(name, result, socket), to: TradeComponent

    defp report_review(socket) do
      if connected?(socket) and changed?(socket, :review) do
        open? = not is_nil(socket.assigns.review)
        # A timer or RPC reply may already precede this notification in our shared mailbox.
        Process.put({__MODULE__, :review_open?}, open?)
        send(self(), {:trade_review, open?})
      end

      socket
    end
  end

  @stable %{base: "USDC", robinhood: "USDG"}
  @popular %{base: ~w(NVDAc PLTRc TSLAc AAPLc WETH), robinhood: ~w(NVDA PLTR TSLA AAPL SGOV SPY)}
  @strategy_presets [
    {"idle_cash_to_tbill_sgov", "Park idle cash in SGOV",
     %{"amount" => "100", "preference" => "sgov"}},
    {"optimize_yield", "Optimize USDC/USDG yield", %{"amount" => "100"}},
    {"stock_rotation", "Rotate AAPL → NVDA",
     %{"amount" => "1", "chain" => "robinhood", "sell" => "AAPL", "buy" => "NVDA"}},
    {"best_stock_execution", "Best-chain NVDA execution",
     %{"amount" => "100", "symbol" => "NVDA"}}
  ]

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
       |> assign_new(:quote_reader, fn -> &Quote.quote/1 end)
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
         last_scan: %{
           amount: "100",
           spreads: ranked(MarketIntelligence.snapshot(live?: false).spreads),
           errors: []
         },
         rate_flipped?: false,
         counterpart: nil,
         prepare_open?: false,
         refresh_timer: nil,
         refresh_at: nil,
         plan: nil,
         strategy_inputs: %{
           "goal" => "best_stock_execution",
           "amount" => "100",
           "symbol" => "NVDA"
         },
         automations: automations,
         done: nil
       )
       |> schedule_refresh()}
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
     |> assign_metadata(pair, params)
     |> apply_pair(pair)
     |> schedule_refresh()}
  end

  def handle_event("select_chain", %{"chain" => requested}, socket) do
    with {:ok, chain} <- Catalog.normalize_chain(requested),
         true <- chain in socket.assigns.chains and chain != socket.assigns.chain do
      change_pair(socket, pair_from_params(%{"chain" => requested}, socket.assigns.chains))
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("toggle_rate", _params, socket),
    do: {:noreply, update(socket, :rate_flipped?, &(!&1))}

  def handle_event("select_preset", %{"preset" => goal}, socket) do
    case List.keyfind(@strategy_presets, goal, 0) do
      {^goal, _, defaults} ->
        handle_event("preview_strategy", Map.put(defaults, "goal", goal), socket)

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("open_picker", %{"leg" => leg}, socket) when leg in ["sell", "buy"],
    do:
      {:noreply, socket |> assign(picker: leg, search: "", category: "all") |> schedule_refresh()}

  def handle_event("close_picker", _params, socket),
    do: {:noreply, socket |> assign(picker: nil) |> schedule_refresh()}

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

  def handle_info(:auto_refresh_quote, socket) do
    socket =
      if connected?(socket) and not paused?(socket.assigns) and
           is_nil(socket.assigns.quote.loading) do
        fetch_quote(socket, :background)
      else
        socket
      end

    {:noreply, schedule_refresh(socket)}
  end

  def handle_info({:trade_review, open?}, socket) when is_boolean(open?) do
    {:noreply, socket |> assign(prepare_open?: open?) |> schedule_refresh()}
  end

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

    socket =
      case result do
        {:ok, scan} -> assign(socket, last_scan: %{scan | spreads: ranked(scan.spreads)})
        _ -> socket
      end

    {:noreply, assign(socket, scan: result)}
  end

  def handle_async(:scan, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}
  def handle_async(:scan, {:exit, _reason}, socket), do: {:noreply, assign(socket, scan: :failed)}

  def handle_async(:counterpart, {:ok, {:ok, other}}, socket) do
    if paused?(socket.assigns),
      do: {:noreply, assign(socket, counterpart: nil)},
      else: {:noreply, assign(socket, counterpart: other)}
  end

  def handle_async(:counterpart, _unavailable, socket),
    do: {:noreply, assign(socket, counterpart: nil)}

  # A cancelled read may already have delivered its answer before the pause.
  def handle_async(:quote, _result, %{assigns: %{quote: %{loading: nil}}} = socket),
    do: {:noreply, socket}

  def handle_async(:quote, result, socket) do
    if socket.assigns.quote.loading == :background and paused?(socket.assigns),
      do: {:noreply, freeze_background_quote(socket)},
      else: finish_quote(result, socket)
  end

  defp finish_quote({:ok, {:ok, quoted}}, socket) do
    {:noreply, assign(socket, quote: AsyncResult.ok(quoted), quote_error: nil)}
  end

  defp finish_quote({:ok, {:error, reason}}, socket) do
    {_status, message} = Answer.refusal(reason)

    {:noreply,
     assign(socket,
       quote: AsyncResult.failed(AsyncResult.loading(), reason),
       quote_error: message
     )}
  end

  defp finish_quote({:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  defp finish_quote({:exit, _reason}, socket) do
    {:noreply,
     assign(socket,
       quote: AsyncResult.failed(AsyncResult.loading(), :chain_unavailable),
       quote_error: "Could not read live quotes just now. Try refreshing."
     )}
  end

  defp paused?(assigns),
    do:
      !!(assigns.picker || assigns.prepare_open? || assigns[:review] ||
           Process.get({WalletPanel, :review_open?}))

  defp schedule_refresh(socket) do
    if timer = socket.assigns.refresh_timer do
      if Process.cancel_timer(timer) == false do
        receive do
          :auto_refresh_quote -> :ok
        after
          0 -> :ok
        end
      end
    end

    if connected?(socket) and not paused?(socket.assigns) do
      timer = Process.send_after(self(), :auto_refresh_quote, 15_000)
      assign(socket, refresh_timer: timer, refresh_at: System.system_time(:millisecond))
    else
      socket |> freeze_background_quote() |> assign(refresh_timer: nil, refresh_at: nil)
    end
  end

  defp freeze_background_quote(
         %{assigns: %{quote: %{loading: :background, result: previous}}} = socket
       ) do
    socket |> cancel_async(:quote) |> assign(quote: AsyncResult.ok(previous))
  end

  defp freeze_background_quote(socket), do: socket

  defp fetch_quote(socket, mode \\ :new) do
    %{chain: chain, sell: sell, buy: buy, amount: amount, slippage_bps: slippage_bps} =
      socket.assigns

    trimmed = String.trim(amount)

    socket =
      if mode == :new,
        do: socket |> cancel_async(:counterpart) |> assign(counterpart: nil),
        else: socket

    read = socket.assigns.quote_reader

    if valid_amount?(trimmed, socket.assigns.sell_asset.decimals) do
      req = %{chain: chain, sell: sell, buy: buy, amount: trimmed, slippage_bps: slippage_bps}

      socket
      |> cancel_async(:quote)
      |> assign(quote: loading_quote(socket.assigns.quote, mode), quote_error: nil)
      |> start_async(:quote, fn -> read.(req) end)
      |> fetch_counterpart(req)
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

  defp loading_quote(%{ok?: true} = quote, :background),
    do: AsyncResult.loading(quote, :background)

  defp loading_quote(_quote, _mode), do: AsyncResult.loading()

  defp fetch_counterpart(%{assigns: %{counterpart: :loading}} = socket, _req), do: socket

  defp fetch_counterpart(socket, req) do
    other = if req.chain == :base, do: :robinhood, else: :base

    with true <- req.sell == @stable[req.chain] and other in socket.assigns.chains,
         %{} = pair <- dual_pair(req.chain, req.buy) do
      request = %{req | chain: other, sell: @stable[other], buy: stock_symbol(pair, other)}
      read = socket.assigns.quote_reader

      socket
      |> assign(counterpart: :loading)
      |> start_async(:counterpart, fn -> read.(request) end)
    else
      _ -> socket
    end
  end

  defp stock_symbol(pair, :base), do: pair.base_symbol
  defp stock_symbol(pair, :robinhood), do: pair.robinhood_symbol

  defp assign_metadata(socket, pair, params) do
    if params["buy"] || params["sell"] do
      name = Catalog.chain_name(pair.chain)

      assign(socket,
        page_title: "Trade #{pair.sell} → #{pair.buy} on #{name}",
        page_description:
          "Compare live quotes for #{pair.sell} to #{pair.buy} on #{name}, including venue prices and minimum receive."
      )
    else
      assign(socket, RegentsWeb.Autolaunch.PublicDocuments.page("/autolaunch/trade"))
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
    if pair = dual_pair(chain, symbol), do: pair.ticker
  end

  defp dual_pair(chain, symbol) do
    Enum.find(Catalog.stock_pairs(), &(stock_symbol(&1, chain) == symbol))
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

    socket =
      socket
      |> assign(pair)
      |> assign(asset_pair: key, rate_flipped?: !reload_assets? and socket.assigns.rate_flipped?)
      |> fetch_quote()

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

  defp unit_rate(quote, flipped?, rate) do
    with %Decimal{} = sold <- positive_decimal(quote.formatted_in),
         %Decimal{} = bought <- positive_decimal(quote.best.formatted_out) do
      # Buying with stablecoins naturally reads as cash per unit received.
      if quote.sell.symbol in ["USDC", "USDG"] != flipped? do
        format_rate(quote.buy.symbol, Decimal.div(sold, bought), quote.sell.symbol, rate)
      else
        format_rate(quote.sell.symbol, Decimal.div(bought, sold), quote.buy.symbol, rate)
      end
    end
  end

  defp positive_decimal(text) when is_binary(text) and byte_size(text) <= 256 do
    if Regex.match?(~r/\A\d+(?:\.\d+)?\z/, text) do
      value = Decimal.new(text)
      if Decimal.positive?(value), do: value
    end
  end

  defp positive_decimal(_), do: nil

  defp format_rate(unit, price, currency, %{result: %Decimal{} = rate})
       when currency in ["USDC", "USDG"] do
    value = Decimal.mult(price, rate)
    rounded = if Decimal.gte?(value, 1), do: Decimal.round(value, 2), else: value
    "1 #{unit} ≈ #{UsdValue.dollars(rounded)}"
  end

  defp format_rate(unit, price, currency, _rate) do
    rounded = Decimal.round(price, 8, :down)

    text =
      if Decimal.equal?(rounded, 0),
        do: "<0.00000001",
        else: rounded |> Decimal.normalize() |> Decimal.to_string(:normal)

    "1 #{unit} ≈ #{text} #{currency}"
  end

  defp best_chain(%{ok?: true, loading: nil, result: quote}, other, amount, slippage)
       when is_map(other) do
    with true <- quote.sell.symbol == @stable[quote.chain],
         ticker when is_binary(ticker) <- dual_ticker(quote.chain, quote.buy.symbol),
         true <- other.chain != quote.chain and other.sell.symbol == @stable[other.chain],
         ^ticker <- dual_ticker(other.chain, other.buy.symbol),
         legs = %{quote.chain => spread_leg(quote), other.chain => spread_leg(other)},
         true <- Enum.all?(legs, fn {_, leg} -> fresh_block?(leg.timestamp) end),
         %{cheaper_chain: cheaper} <- Spreads.compute_spread(legs.base, legs.robinhood),
         true <- cheaper == Atom.to_string(other.chain),
         bps when bps >= 10 <- discount_bps(quote, other) do
      %{
        chain: Catalog.chain_name(other.chain),
        ticker: ticker,
        bps: bps,
        url:
          buy_url(
            other.chain,
            other.buy.symbol,
            amount,
            if(slippage == 50, do: [], else: [slippage: slippage])
          )
      }
    else
      _ -> nil
    end
  end

  defp best_chain(_quote, _other, _amount, _slippage), do: nil

  # The board uses midpoint spreads. Here “cheaper” is a discount from the active ask.
  defp discount_bps(quote, other) do
    active_shares = quote.best.amount_out * 10 ** other.buy.decimals
    other_shares = other.best.amount_out * 10 ** quote.buy.decimals
    div((other_shares - active_shares) * 10_000, other_shares)
  end

  defp fresh_block?(timestamp), do: (System.system_time(:second) - timestamp) in -15..120

  defp spread_leg(quote) do
    %{
      symbol: quote.buy.symbol,
      amount_in: quote.amount_in,
      in_decimals: quote.sell.decimals,
      amount_out: quote.best.amount_out,
      decimals: quote.buy.decimals,
      timestamp: quote.block.timestamp
    }
  end

  defp buy_url(chain, symbol, amount, extra \\ []) do
    "/autolaunch/trade?" <>
      URI.encode_query([chain: chain, sell: @stable[chain], buy: symbol, amount: amount] ++ extra)
  end

  defp usd_summary(quote, %{ok?: true, result: %Decimal{} = rate}) do
    {label, amount} =
      if priced_asset(quote.sell, quote.buy) == quote.buy,
        do: {"Estimated value ", quote.best.formatted_out},
        else: {"Sell value ", quote.formatted_in}

    if value = positive_decimal(amount), do: label <> UsdValue.dollars(Decimal.mult(value, rate))
  end

  defp usd_summary(_quote, _rate), do: nil

  defp savings([best, next | _]) when is_integer(next.amount_out) and next.amount_out > 0 do
    %{
      bps: div((best.amount_out - next.amount_out) * 10_000, next.amount_out),
      label: next.label,
      tied?: best.amount_out == next.amount_out
    }
  end

  defp savings(_), do: nil

  defp popular_assets(chain, assets) do
    for symbol <- @popular[chain], asset <- assets, asset.symbol == symbol, do: asset
  end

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
        stable_symbol: @stable[assigns.chain],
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
          <nav class="trade__popular" aria-label="Popular pairs">
            <span class="trade__label">Popular pairs</span>
            <div class="trade__chips">
              <.link
                :for={asset <- popular_assets(@chain, @assets)}
                patch={
                  buy_url(@chain, asset.symbol, normalized_amount(@amount, 6),
                    slippage: @slippage_bps
                  )
                }
                class="trade__pill"
                aria-current={if @sell == @stable_symbol and @buy == asset.symbol, do: "true"}
              >
                <.asset_mark asset={asset} />{asset.symbol}
              </.link>
            </div>
          </nav>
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
            module={WalletPanel}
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

          <div class="trade__refresh">
            <%= cond do %>
              <% @prepare_open? -> %>
                Paused while reviewing
              <% @picker -> %>
                Paused while choosing an asset
              <% @refresh_at -> %>
                Auto-refreshes every 15s ·
                <span
                  id="trade-countdown"
                  phx-hook="Countdown"
                  data-format="seconds"
                  data-done="Refreshing…"
                  data-now={@refresh_at}
                  data-closes-at={@refresh_at + 15_000}
                >15 seconds left</span>
              <% true -> %>
                Auto-refresh starts when connected
            <% end %>
          </div>

          <section class="trade__quote-results" aria-label="Quote results" tabindex="0">
            <div :if={@quote.loading && !@quote.ok?} class="trade__waiting" aria-busy="true">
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
                <div
                  :if={unit = unit_rate(@quote.result, @rate_flipped?, @rate)}
                  class="trade__unit-rate"
                >
                  <b>{unit}</b>
                  <button
                    type="button"
                    class="trade__pill"
                    phx-click="toggle_rate"
                    aria-label="Flip unit price"
                    aria-pressed={to_string(@rate_flipped?)}
                  >Flip rate</button>
                </div>
                <small>Min receive {@quote.result.formatted_min_out} {@quote.result.buy.symbol}</small>
              </div>

              <aside
                :if={better = best_chain(@quote, @counterpart, @amount, @slippage_bps)}
                class="trade__cross-chain"
              >
                <strong>{better.chain} is {better.bps} bps cheaper for ${@amount} {better.ticker}</strong>
                <.link patch={better.url}>Switch to {better.chain} →</.link>
              </aside>

              <p
                :for={warning <- List.wrap(@quote.result[:warnings])}
                class="trade__spread-warning"
                role="status"
              >
                Quote warning · {warning}
              </p>
              <p :if={@slippage_bps > 200} class="trade__spread-warning">
                High slippage tolerance · Check the minimum receive.
              </p>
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
          </section>
        </div>
      </section>

      <.research
        spread_symbol={@spread_symbol}
        scan={@scan}
        last_scan={@last_scan}
        chains={@chains}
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

  defp ranked(rows), do: Enum.sort_by(rows, &{-abs(&1.spread_bps), &1.ticker})

  defp board_price(text) do
    with %Decimal{} = value <- positive_decimal(text),
         true <- Decimal.gte?(value, 1) do
      value |> Decimal.round(2) |> Decimal.normalize() |> Decimal.to_string(:normal)
    else
      _ -> text
    end
  end

  defp cheaper_trade(row, amount, chains) do
    with {:ok, chain} <- Catalog.normalize_chain(row[:cheaper_chain]),
         true <- chain in chains,
         pair when not is_nil(pair) <-
           Enum.find(Catalog.stock_pairs(), &(&1.ticker == row.ticker)) do
      %{name: Catalog.chain_name(chain), url: buy_url(chain, stock_symbol(pair, chain), amount)}
    else
      _ -> nil
    end
  end

  @doc false
  def research(assigns) do
    scan =
      case assigns.scan do
        {:ok, scan} -> scan
        _ -> assigns[:last_scan] || %{amount: "100", spreads: [], errors: []}
      end

    assigns =
      assign(assigns,
        board: scan,
        rows: ranked(scan.spreads),
        chains: Map.get_lazy(assigns, :chains, &Catalog.active_chains/0),
        strategy_presets: @strategy_presets
      )

    ~H"""
    <section class="trade__research-grid" aria-label="Market research">
      <section id="spreads" class="trade__research" aria-labelledby="spread-title">
        <div class="trade__card-head">
          <h2 id="spread-title">Cross-chain spreads</h2>
          <span class="trade__badge">Base / Robinhood</span>
        </div>
        <form phx-submit="scan_spreads" class="rg-field trade__scan">
          <div>
            <label for="spread-amount">USD notional</label>
            <input
              id="spread-amount"
              name="amount"
              value={@board.amount}
              inputmode="decimal"
              required
            />
          </div>
          <div>
            <label for="spread-symbols">Stock symbols</label>
            <input
              id="spread-symbols"
              name="symbols"
              value={assigns[:spread_symbol]}
              placeholder="All 16, or AAPL,NVDA"
            />
          </div>
          <P.button type="submit" disabled={@scan == :loading}>Scan live spreads</P.button>
        </form>
        <p :if={@scan == :loading} role="status">Reading Base and Robinhood quotes…</p>
        <p :if={@scan == :failed} role="alert">The scan was interrupted. Try again.</p>
        <p :for={{:error, error} <- [@scan]} role="alert">{error.message}</p>
        <p :if={@rows == [] && @scan != :loading} class="trade__label">
          No comparable prices available. Scan both chains for current quotes.
        </p>
        <p :if={@rows != []} class="trade__label">
          Prices per share for a ${@board.amount} buy. Positive spreads mean Base costs more.
        </p>
        <ol class="trade__board" aria-label="Spreads ranked by size">
          <li :for={row <- @rows}>
            <strong class="trade__ticker"><StockSelect.stock_logo stock={%{symbol: row.ticker}} />{row.ticker}</strong>
            <span title={row.base_price_usd}><small>Base</small>{board_price(row.base_price_usd)} USDC</span>
            <span title={row.robinhood_price_usd}><small>Robinhood</small>{board_price(
              row.robinhood_price_usd
            )} USDG</span>
            <b class="trade__badge">{if row.spread_bps > 0, do: "+"}{row.spread_bps} bps</b>
            <div :if={trade = cheaper_trade(row, @board.amount, @chains)} class="trade__route">
              <strong>{trade.name}</strong>
              <.link patch={trade.url} aria-label={"Trade #{row.ticker} on #{trade.name}"}>Trade cheaper chain →</.link>
            </div>
            <span :if={row[:cheaper_chain] == "parity"}>Same price</span>
          </li>
        </ol>
        <p :for={error <- @board.errors} class="trade__label">
          {error.ticker} · {error.chain} · {String.replace(error.reason, "_", " ")}
        </p>
      </section>

      <section id="strategy" class="trade__research" aria-labelledby="strategy-title">
        <h2 id="strategy-title">AiFi strategy presets</h2>
        <div class="trade__strategies">
          <button
            :for={{goal, label, _} <- @strategy_presets}
            type="button"
            phx-click="select_preset"
            phx-value-preset={goal}
            aria-pressed={to_string(match?({:ok, %{goal: ^goal}}, @plan))}
          >
            {label}<span aria-hidden="true">→</span>
          </button>
        </div>
        <details class="trade__customize">
          <summary>Customize parameters</summary>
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
                <option value="" selected={@strategy_inputs["asset"] in [nil, ""]}>
                  USDC and USDG
                </option>
                <option value="USDC" selected={@strategy_inputs["asset"] == "USDC"}>USDC</option>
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
        </details>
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
      </section>
    </section>
    """
  end
end
