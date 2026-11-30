defmodule RegentsWeb.Autolaunch.StockLive do
  @moduledoc """
  One stock from the stock listing at `/stocks/<symbol>`: where it
  stands for launches, its token with its issuer, chain and address
  (`RegentsWeb.Autolaunch.Components.StockIdentity`), its Chainlink feed, its company and
  market links, and its dated pool research, each pool with its venue,
  address and observed liquidity. A symbol the catalog does not hold is the
  site's 404. The directory supplies the selected trading pair for `/autolaunch/trade`
  and the admitted launch currency for `/autolaunch/create`.
  """
  use RegentsWeb, :live_view

  import RegentsWeb.Autolaunch.Components.StockIdentity, only: [stock_identity: 1]
  import RegentsWeb.Autolaunch.Components.StockSelect, only: [stock_logo: 1]

  alias Regents.Autolaunch.Stocks.{Directory, UpcomingCatalog}
  alias RegentsWeb.Autolaunch.{PublicDocuments, UsdValue}
  alias RegentsWeb.NotFoundError

  def mount(%{"symbol" => symbol} = params, _session, socket) do
    case Directory.show(symbol) do
      {:error, :stock_not_found} ->
        raise NotFoundError

      {:ok, stock} ->
        {:ok,
         socket
         |> assign(PublicDocuments.market_page(:stock, stock.name, stock.symbol))
         |> assign(
           stock: stock,
           chain: String.to_existing_atom(stock.chain),
           directory_query: UpcomingCatalog.filters(params)
         )}
    end
  end

  def render(assigns) do
    ~H"""
    <article class="fact-page upcoming-details">
      <header class="autolaunch-heading">
        <.link navigate={~p"/autolaunch/stocks?#{@directory_query}"} class="market-back">← Onchain Stocks</.link>
        <div class="upcoming-details__heading">
          <.stock_logo stock={%{symbol: @stock.symbol}} />
          <div>
            <h1>
              {@stock.symbol} <span>· {Regents.Autolaunch.Trade.Catalog.chain_name(@chain)}</span>
            </h1>
            <p>{@stock.name}</p>
          </div>
        </div>
      </header>
      <p :if={@stock.status} class="upcoming-details__status">{@stock.status}</p>
      <p :if={@stock.blocker} class="upcoming-details__note">{@stock.blocker}</p>
      <nav class="upcoming-details__action" aria-label="Stock actions">
        <.link :if={@stock.trade_url} navigate={@stock.trade_url} class="rg-button rg-button--primary">
          Trade on {Regents.Autolaunch.Trade.Catalog.chain_name(@chain)}
        </.link>
        <.link
          :if={@stock.launch_url}
          id="stock-create-memestock"
          navigate={@stock.launch_url}
          class="rg-button"
        >
          Launch paired memestock
        </.link>
        <.link
          :if={@stock.covered_calls_available}
          id="stock-covered-calls"
          navigate={~p"/autolaunch/stock/covered-call"}
          class="rg-button"
        >
          Write covered call
        </.link>
        <.link :if={@stock.sibling} navigate={@stock.sibling.url} class="standalone-link">
          View {@stock.sibling.symbol} on {String.capitalize(@stock.sibling.chain)}
        </.link>
      </nav>
      <dl class="upcoming-details__facts">
        <dt>Token</dt>
        <dd>
          <.stock_identity
            :if={@stock.token_address}
            id="stock-token"
            chain={@chain}
            address={@stock.token_address}
          />
          <span :if={!@stock.token_address}>Not verified</span>
        </dd>
        <.address
          label="Chainlink feed address"
          value={@stock.feed_address}
          id="feed"
          chain={@chain}
        />
        <dt>Feed verification</dt><dd>{feed_note(@stock)}</dd>
        <dt>Company URL</dt>
        <dd>
          <.external
            :if={@stock.company_url}
            href={@stock.company_url}
            label={@stock.company_url}
          /><span :if={!@stock.company_url}>Not available</span>
        </dd>
        <dt>Real-world stock</dt>
        <dd>
          <.external :if={@stock.view_url} href={@stock.view_url} label="View ↗" /><span :if={
            !@stock.view_url
          }>Not available</span>
        </dd>
      </dl>
      <.pool
        :for={{pool, index} <- Enum.with_index(@stock.pools, 1)}
        pool={pool}
        index={index}
        chain={@chain}
      />
      <p :if={@stock.pools == []} class="upcoming-details__note">
        Pool 1: address and liquidity not available.
      </p>
    </article>
    """
  end

  attr :pool, :map, required: true
  attr :index, :integer, required: true
  attr :chain, :atom, required: true

  defp pool(assigns) do
    ~H"""
    <section class="upcoming-details__pool" aria-label={"Pool #{@index}"}>
      <header>
        <h2>Pool {@index}<span :if={@pool["venue"]}> · {@pool["venue"]}</span></h2>
        <.external
          :if={@pool["buy_url"] && @pool["identifier"]}
          href={@pool["buy_url"]}
          label="View pool ↗"
        />
      </header>
      <dl class="upcoming-details__facts">
        <.address
          label={if @pool["kind"] == "v4", do: "Onchain pool ID", else: "Onchain pool address"}
          value={@pool["identifier"]}
          id={"pool-#{@index}"}
          chain={@chain}
          kind={if @pool["kind"] == "v4", do: "id", else: "address"}
        />
        <.address
          :if={@pool["kind"] == "v4"}
          label="PoolManager address"
          value={@pool["manager"]}
          id={"manager-#{@index}"}
          chain={@chain}
        />
        <dt>Observed liquidity</dt><dd>{liquidity(@pool["liquidity_usd"])}</dd>
        <dt>Observed</dt><dd>
          <time
            :if={at = @pool["observed_at"]}
            datetime={at |> String.replace_suffix(" UTC", "Z") |> String.replace(" ", "T")}
          >{at}</time><span :if={!@pool["observed_at"]}>Date not available</span><span :if={
            @pool["historical"]
          }> · Historical; current depth unknown</span>
        </dd>
      </dl>
    </section>
    """
  end

  attr :label, :string, required: true
  attr :value, :string, default: nil
  attr :id, :string, required: true
  attr :chain, :atom, required: true
  attr :kind, :string, default: "address"

  defp address(assigns) do
    ~H"""
    <dt>{@label}</dt>
    <dd class="upcoming-details__address">
      <Regent.Primitives.address
        :if={@value}
        id={"stock-#{@id}"}
        address={@value}
        chain={Atom.to_string(@chain)}
        kind={@kind}
        variant="full"
      />
      <span :if={!@value}>Not verified</span>
    </dd>
    """
  end

  attr :href, :string, required: true
  attr :label, :string, required: true

  defp external(assigns) do
    ~H"""
    <a href={@href} target="_blank" rel="noopener noreferrer">{@label}</a>
    """
  end

  defp liquidity(nil), do: "Unknown"
  defp liquidity(usd), do: usd |> Decimal.new() |> UsdValue.dollars()

  defp feed_note(%{feed_address: nil}),
    do: "No verified same-chain feed address is available."

  defp feed_note(%{availability: "available"}),
    do: "Current price is not checked here."

  defp feed_note(_stock),
    do: "Address identified; current price and token binding need verification."
end
