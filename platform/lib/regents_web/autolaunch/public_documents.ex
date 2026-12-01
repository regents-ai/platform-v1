defmodule RegentsWeb.Autolaunch.PublicDocuments do
  @moduledoc """
  Autolaunch's written pages, from the committed Markdown in
  `priv/autolaunch/public`: so far About and the Changelog. An agent that asks
  for `text/markdown` receives it at the page's own address, through the site's
  `RegentsWeb.PublicDocuments.document/1`; the page shows the same words as
  HTML. Never a signed-in page or an account. Also the title and description of
  every Autolaunch page the site's root document shows, a token's page's
  naming its token (`market_page/3`) or saying it shows none (`market_page/1`).
  """

  alias Regents.Autolaunch.LaunchActions, as: RevstakeLaunchActions
  alias Regents.Autolaunch.LaunchChain
  alias Regents.Autolaunch.Stocks.LaunchActions
  alias Regents.Autolaunch.Trade.Catalog

  @directory Application.app_dir(:regents, "priv/autolaunch/public")
  @files Enum.map(
           ~w(about changelog docs agents privacy terms),
           &Path.join(@directory, &1 <> ".md")
         )
  for file <- @files, do: @external_resource(file)
  @sources Map.new(@files, &{Path.basename(&1, ".md"), File.read!(&1)})

  # Each written page's Markdown by its address.
  @documents %{
    "/autolaunch/about" => "about",
    "/autolaunch/changelog" => "changelog",
    "/autolaunch/docs" => "docs",
    "/autolaunch/agents" => "agents",
    "/autolaunch/privacy" => "privacy",
    "/autolaunch/terms" => "terms"
  }

  # Each page's browser-tab title and search description. A title names the
  # page alone; the site's root document adds " · Autolaunch" once, except on
  # the home page, whose title starts with Autolaunch's name.
  @pages %{
    "/autolaunch" =>
      {"Regents Autolaunch — Onchain Stock Offerings, Covered Calls, Earn & Base/Robinhood Trade",
       "Onchain stock offerings and AI finance on Base and Robinhood Chain: Memestock and Revstake auctions, Covered Calls, Isolated After-Hours Exposure, Multi-Protocol Earn, and Base to Robinhood stock trading."},
    "/autolaunch/app" =>
      {"Autolaunch Markets & Launches · Regents Autolaunch",
       "Explore live Memestock and Revstake auctions, graduated tokens, Base and Robinhood tokenized stocks, Covered Calls, Isolated After-Hours Exposure, Multi-Protocol Earn, and cross-chain spreads."},
    "/autolaunch/how-it-works" =>
      {"How it works",
       "How the auction works, and the supply, trading fees and staking rewards for every Autolaunch token."},
    "/autolaunch/auctions" =>
      {"Auctions", "Every Revstake and Memestock auction on Autolaunch, live and graduated."},
    "/autolaunch/tokens" =>
      {"Tokens", "Every token launched through Autolaunch, on Base and Robinhood Chain."},
    "/autolaunch/about" =>
      {"About",
       "What Autolaunch does, how it differs, who uses it, the team behind it, key facts, common questions and how to reach us."},
    "/autolaunch/changelog" =>
      {"Changelog", "What changed on Regents Autolaunch for people and agents, newest first."},
    "/autolaunch/docs" =>
      {"Documentation",
       "Public APIs, signed agent endpoints, and developer reference for Autolaunch."},
    "/autolaunch/agents" => {"Agents", "Connect your AI agent to Autolaunch."},
    "/autolaunch/privacy" =>
      {"Privacy Policy", "How Regents Labs handles information on Autolaunch."},
    "/autolaunch/terms" => {"Terms of Use", "Terms governing use of Autolaunch."},
    "/autolaunch/create" =>
      {"Create Memestock", "Launch a Memestock token auction on Base or Robinhood Chain."},
    "/autolaunch/agent-business" =>
      {"Launch Revstake", "Launch a Revstake AI agent token auction on Base."},
    "/autolaunch/stocks" =>
      {"Stocks", "Onchain stocks available for Autolaunch Memestock auctions."},
    "/autolaunch/upcoming" =>
      {"Stocks", "Onchain stocks available for Autolaunch Memestock auctions."},
    "/autolaunch/portfolio" =>
      {"Portfolio", "Your Autolaunch bids, claims, refunds, and token positions."},
    "/autolaunch/regent" =>
      {"REGENT", "How REGENT connects to Autolaunch launches and staking rewards."},
    "/autolaunch/convert" => {"Convert fees", "Convert accumulated launch fees into REGENT."},
    "/autolaunch/stock/covered-call" =>
      {"Covered Calls", "Onchain covered calls on Base stock tokens."},
    "/autolaunch/stock/isolated-afters" =>
      {"Isolated Afters", "After-hours stock price exposure on Base."},
    "/autolaunch/earn" =>
      {"Earn",
       "Compare live DeFi yield across Aave V3, Morpho, Spark, and Compound III on Base and Robinhood Chain."},
    "/autolaunch/trade" =>
      {"Trade",
       "Aggregate live swap routes across Base DEXs (Uniswap V3, Aerodrome) and 24/7 tokenized stocks on Robinhood Chain."},
    "/autolaunch/blog" => {"Blog", "Articles and announcements from Autolaunch."},
    "/autolaunch/unavailable" =>
      {"Unavailable", "Autolaunch is not available in this jurisdiction."},
    :bid => {"Bid", "Your Autolaunch auction bid status and settlement."},
    :missing_post => {"Post not found", "There is no Autolaunch article at this address."}
  }

  @doc "Full absolute URL for `path` on this site."
  def url(path), do: RegentsWeb.Endpoint.url() <> path

  @doc "Whether `path` has a public Markdown representation."
  def markdown?(path), do: path in paths()

  @doc "Autolaunch schema.org structured data including SoftwareApplication(Regents Autolaunch)."
  def structured_data do
    %{"@context" => context, "@graph" => base_graph} =
      RegentsWeb.PublicDocuments.structured_data()

    origin = RegentsWeb.Endpoint.url()
    app_url = origin <> "/autolaunch"

    autolaunch_app = %{
      "@type" => "SoftwareApplication",
      "@id" => app_url <> "/#application",
      "name" => "Regents Autolaunch",
      "alternateName" => ["Autolaunch", "Autolaunch AiFi"],
      "url" => app_url,
      "description" =>
        "Onchain stock offerings and AI finance on Base and Robinhood Chain: Memestock and Revstake continuous clearing auctions, permanently locked Uniswap v4 liquidity, Base stock covered calls, isolated after-hours stock exposure, multi-protocol Earn vaults, Base-to-Robinhood tokenized stock trading and live spreads, and hosted MCP tools.",
      "applicationCategory" => "FinanceApplication",
      "operatingSystem" => "Web",
      "softwareHelp" => origin <> "/docs/autolaunch",
      "sameAs" => [
        "https://github.com/regents-ai/autolaunch",
        "https://pypi.org/project/regents-cli/"
      ],
      "featureList" => [
        "Memestock & Revstake Uniswap Continuous Clearing Auctions (CCA)",
        "Permanently locked Uniswap v4 liquidity with onchain fee staking",
        "Base and Robinhood Chain tokenized stock trading & live cross-chain spreads",
        "Onchain Covered Calls on Base tokenized US stocks (CoveredCallsV2)",
        "Isolated After-Hours Exposure splitting Base stocks into After-Hours and Market-Hours tokens",
        "Multi-protocol Earn across Aave V3, Morpho, Spark, and Compound III on Base and Robinhood Chain",
        "Non-custodial unsigned transaction preparation with ERC-8021 Builder Codes via hosted MCP (/mcp/autolaunch), WebMCP, REST, and CLI"
      ],
      "offers" => %{
        "@type" => "Offer",
        "price" => "0",
        "priceCurrency" => "USD",
        "description" =>
          "Free public market reads, live quotes, feeds, and MCP discovery; non-custodial wallet-signed DeFi transactions with protocol fees fixed onchain."
      },
      "publisher" => %{"@id" => origin <> "/#organization"},
      "isPartOf" => %{"@id" => origin <> "/#website"}
    }

    %{
      "@context" => context,
      "@graph" => base_graph ++ [autolaunch_app]
    }
  end

  @doc "The skill guide markdown for Autolaunch agents."
  def skill_guide, do: RegentsWeb.PublicDocuments.skill()

  @doc "Structured data for a single auction page."
  def auction_data(_auction, _meta), do: structured_data()

  @doc "Structured data for a single token page."
  def token_data(_token, _meta), do: structured_data()

  @doc "The written page at `path` as `%{markdown: text}`, or nil for every other address."
  def document("/autolaunch/agents/" <> slug),
    do: RegentsWeb.Autolaunch.AgentGuides.document("/agents/" <> slug)

  def document("/autolaunch/app"), do: %{markdown: app_markdown()}
  def document("/autolaunch/how-it-works"), do: %{markdown: how_it_works_markdown()}
  def document("/autolaunch/stock/covered-call"), do: %{markdown: covered_calls_markdown()}
  def document("/autolaunch/stock/isolated-afters"), do: %{markdown: isolated_afters_markdown()}
  def document("/autolaunch/blog"), do: %{markdown: blog_index_markdown()}
  def document("/autolaunch/blog/" <> slug), do: blog_post_markdown(slug)
  def document("/autolaunch/regent"), do: %{markdown: regent_markdown()}
  def document("/autolaunch/convert"), do: %{markdown: convert_markdown()}
  def document("/autolaunch/auctions"), do: %{markdown: auctions_markdown()}
  def document("/autolaunch/tokens"), do: %{markdown: tokens_markdown()}
  def document("/autolaunch/stocks"), do: %{markdown: stocks_markdown()}

  def document("/autolaunch/trade") do
    if Regents.Autolaunch.Trade.Catalog.enabled?() do
      %{markdown: trade_markdown()}
    end
  end

  def document("/autolaunch/earn") do
    if Regents.Autolaunch.Earn.Catalog.enabled?() do
      %{markdown: earn_markdown()}
    end
  end

  def document(path) do
    case @documents do
      %{^path => name} -> %{markdown: markdown(name)}
      _other -> nil
    end
  end

  defp app_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Regents Autolaunch — Markets & Launches

    Autolaunch is Regents Labs' non-custodial onchain stock offerings and AI finance (AiFi) hub on **Base (`8453`)** and **Robinhood Chain (`4663`)**. Every transaction is prepared unsigned with ERC-8021 Builder Codes and signed directly by the user's own wallet.

    ## Live product surfaces

    - **Trade & Cross-Chain Spreads** (#{origin}/autolaunch/trade): Compare live multi-venue quotes across Base DEXs (Uniswap V3, Aerodrome Slipstream CL, Slipstream MetaDEX, Aerodrome V2) and 24/7 tokenized stocks on Robinhood Chain, plus live Base ↔ Robinhood spreads across dual-listed equities.
    - **Multi-Protocol Earn** (#{origin}/autolaunch/earn): Compare live non-custodial DeFi yield vaults across Base (Aave V3 USDC/WETH/EURC/cbBTC, Morpho ERC-4626 Gauntlet/Steakhouse/Clearstar/Moonwell vaults, Spark Savings sUSDC, Compound III Comet USDC) and Robinhood Chain (Morpho ERC-4626 Steakhouse/Yearn/Galaxy USDG vaults). Zero protocol fee from Autolaunch.
    - **Onchain Covered Calls** (#{origin}/autolaunch/stock/covered-call): Write or buy weekly European-style covered calls on Base tokenized US stocks (`CoveredCallsV2`, Friday 21:00 UTC expiries, 24-hour exercise window, standing escrowed USDC bids, 1% premium fee).
    - **Isolated After-Hours Exposure** (#{origin}/autolaunch/stock/isolated-afters): Split a Base stock token into After-Hours and Market-Hours exposure tokens anchored to 09:30 ET and 16:00 ET Chainlink rounds.
    - **Memestock & Revstake Auctions** (#{origin}/autolaunch/auctions): Fair-price Uniswap Continuous Clearing Auctions (CCA) with permanent Uniswap v4 LP locks and automatic refunds if minimums are not met.
    - **Graduated Tokens** (#{origin}/autolaunch/tokens): Trade and stake graduated Memestock and Revstake tokens to collect onchain swap fees and revenue splits.
    - **Onchain Stocks Directory** (#{origin}/autolaunch/stocks): Search Base and Robinhood tokenized equities by ticker, chain, issuer, contract address, Chainlink feed, and verified DEX pool evidence.

    ## APIs, feeds & agent access

    - **Scoped Hosted MCP (`49` tools):** `POST #{origin}/mcp/autolaunch` (Server Card: #{origin}/mcp/autolaunch/server-card)
    - **Capabilities manifest:** `GET #{origin}/autolaunch/capabilities.json` (also `GET #{origin}/api/v1/autolaunch/capabilities`)
    - **OpenAPI 3.1 contract:** `GET #{origin}/autolaunch/openapi.json`
    - **Contract ABIs:** `GET #{origin}/autolaunch/contracts/abi`
    - **Live SSE stream:** `GET #{origin}/api/v1/autolaunch/stream` (`topics=spreads,earn,auctions,covered_calls`)
    - **RSS 2.0 & JSON Feed 1.1:** #{origin}/autolaunch/feed.xml · #{origin}/api/v1/autolaunch/feed.json
    - **Developer documentation:** #{origin}/docs/autolaunch · #{origin}/docs/autolaunch/agents · #{origin}/autolaunch/agents.md
    """
  end

  defp how_it_works_markdown do
    origin = RegentsWeb.Endpoint.url()
    revstake_len = safe_revstake_auction()
    base_len = safe_memestock_auction(:base)
    rh_len = safe_memestock_auction(:robinhood)
    base_rel = safe_memestock_release(:base)
    rh_rel = safe_memestock_release(:robinhood)

    """
    # How Regents Autolaunch Works

    Every Autolaunch token launch runs through a **Uniswap Continuous Clearing Auction (CCA)** and graduates into a permanently locked **Uniswap v4** pool whose trading fees flow to stakers.

    ## 1. Continuous Clearing Auction (CCA) rules

    - Buyers specify a total budget and a maximum price per token.
    - Bids spread across all remaining blocks like a TWAP; each block clears at a single clearing price where demand meets supply.
    - Every bid above the clearing price pays the clearing price, not its own limit — removing sniping, bundling, and MEV timing advantages.
    - Every v2/v3 auction opens at the lowest floor permitted by the contract and sets its minimum raise to the full sale allocation at that floor. If the minimum is not met, the Uniswap auction contract refunds 100% of every bid automatically and retires all tokens to the dead address.

    ## 2. Launch kinds & fixed supply splits

    | Field | Revstake (Base v3) | Memestock (Base v3 & Robinhood v2) |
    | --- | --- | --- |
    | Quote asset | REGENT (Base) | Admitted tokenized stock (or USDC/USDG converted atomically) |
    | Total supply | 100,000,000,000 | 1,000,000,000 |
    | Auction allocation | 20% (20B) | 49.75% (497.5M) |
    | Locked Uniswap v4 LP reserve | Up to 10% (10B) | 49.75% (497.5M) |
    | Treasury / Creator | 70% vests to treasury over 1 year | 0.5% (5M) vests to creator (#{base_rel} on Base; #{rh_rel} on Robinhood Chain) |
    | Auction length | #{revstake_len} | #{base_len} (Base) · #{rh_len} (Robinhood Chain) |
    | Launch fee | Free (gas only) | Free (gas only) |

    Four legacy v1 Memestock launches (`AGI`, `JollyB`, `BITE`, `RDOG`) retain their original 80%/20% terms with claims, trading, and staking supported.

    ## 3. Fixed onchain trading fees & staking rewards

    All pools charge the standard **0.30% Uniswap v4 LP fee** (which flows to token stakers from the permanently locked LP position) plus a fixed hook fee:

    - **Revstake (Base v2/v3):** **3.0%** hook fee — **2.0%** to the token's staking splitter, **1.0%** to REGENT staking (or Regent Safe when collected in launch token). Launchers can also route off-chain/x402 stablecoin revenue to the token's payment receiver address.
    - **Memestock (Base v2/v3 & Robinhood v2):** **4.3%** of gross stock volume — **3.0%** to the token's staking splitter, **1.0%** to REGENT staking (converted to USDC on Base; held as USDG in the Robinhood inbox until bridged), **0.3%** to the launch creator in stock.
    - **Staking fee cut:** Each token's staking splitter takes **2%** for Regent and distributes the remaining **98%** to stakers (pro-rata to staked share on Memestock; by share of total supply on Revstake, with unstaked share going to treasury).

    ## 4. Additional AiFi stock & yield modules

    - **Trade & Spreads:** #{origin}/autolaunch/trade (`GET #{origin}/api/v1/autolaunch/trade/quote`, `GET #{origin}/api/v1/autolaunch/trade/spreads`)
    - **Covered Calls:** #{origin}/autolaunch/stock/covered-call (`GET #{origin}/api/v1/autolaunch/covered-calls/{symbol}`)
    - **Isolated After-Hours:** #{origin}/autolaunch/stock/isolated-afters (`GET #{origin}/api/v1/autolaunch/after-hour-stocks`)
    - **Multi-Protocol Earn:** #{origin}/autolaunch/earn (`GET #{origin}/api/v1/autolaunch/earn/products`)
    - **Developer docs & ABIs:** #{origin}/docs/autolaunch · #{origin}/autolaunch/contracts/abi
    """
  end

  defp covered_calls_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Covered Calls (Base)

    Write, bid on, buy, and exercise non-custodial onchain **covered calls on Base tokenized US stocks** via `CoveredCallsV2`.

    ## Market mechanics

    - **Chain & settlement:** Base (`chain_id: 8453`), stock collateral locked onchain in `CoveredCallsV2`, premiums and strike payments settled in **USDC** (`6` decimals).
    - **Expiries:** Weekly Fridays at **21:00 UTC** (up to the next 4 eligible US equity trading Fridays; US market holidays and early closes are excluded).
    - **Exercise window:** **24 hours** immediately following expiry (`expiry` to `exercise_closes_at`). Calls are European-style and never auto-exercised; unexercised calls expire worthless and the seller reclaims the underlying stock.
    - **Standing bids:** Buyers can post standing bids with full USDC premium escrowed onchain; stock holders can sell directly into a bid (`sell_to_bid`) to lock stock and receive instant USDC premium minus the 1% protocol fee.
    - **Protocol fee:** **1%** on option premiums paid when a call changes hands. No fee to post or cancel an unfilled listing or bid.
    - **Custody boundary:** Non-custodial. Every approval, listing, bid, fill, sale into bid, exercise, cancel, and claim transaction is signed directly by the wallet owner.

    ## Machine interfaces (REST, Hosted MCP, WebMCP & CLI)

    | Action | HTTP Route | Hosted MCP (`/mcp/autolaunch`) | WebMCP | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- | --- |
    | Read order book | `GET /api/v1/autolaunch/covered-calls/{symbol}` | `covered_call_book` | `autolaunch_covered_call_listings` | `covered-calls book <symbol>` |
    | Quote strike & premium | `POST /api/v1/autolaunch/covered-calls/{symbol}/quote` | `covered_call_quote` | `autolaunch_covered_call_quote` | `covered-calls quote <symbol>` |
    | Read wallet positions | `GET /api/agent/v1/autolaunch/covered-calls/{symbol}/positions` | `covered_call_positions` | `autolaunch_my_covered_calls` | `covered-calls positions <symbol>` |
    | Prepare unsigned steps | `POST /api/agent/v1/autolaunch/covered-calls/{symbol}/steps` | `prepare_covered_call` | `autolaunch_covered_call_prepare` | `covered-calls prepare <symbol>` |

    ## Links

    - Live Covered Calls UI: #{origin}/autolaunch/stock/covered-call
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch`
    - OpenAPI spec: #{origin}/autolaunch/openapi.json
    - Developer & Agent docs: #{origin}/docs/autolaunch/agents
    """
  end

  defp isolated_afters_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Isolated After-Hours Exposure (Base)

    Split a Base tokenized US stock for a fixed series term into two complementary ERC-20 exposure tokens:

    - **After-Hours token:** tracks the stock's price moves between each **16:00 ET market close** and the next **09:30 ET market open** (overnight earnings, news, and weekend gaps).
    - **Market-Hours token:** tracks the stock's price moves between each **09:30 ET market open** and **16:00 ET market close**.

    ## Mechanics & settlement

    - **Chain & oracle:** Base (`chain_id: 8453`), settled strictly against scheduled **Chainlink** US equity price rounds at 09:30 ET and 16:00 ET.
    - **Full collateralization & knock-out:** Each minted pair is 100% backed by 1 unit of the underlying Base stock token held in the series contract. Because exposure is isolated per side, either token is bounded at zero (knock-out) with no margin calls or external debt.
    - **Trading & redemption:** Trade either side against USDC in its onchain liquidity pool, or redeem paired tokens / settled claims directly from the series contract once the series ends.
    - **Custody boundary:** Non-custodial. Every deposit, split, swap, and redemption transaction is built unsigned and signed by the owner's wallet.

    ## Machine interfaces (REST, Hosted MCP, WebMCP & CLI)

    | Action | HTTP Route | Hosted MCP (`/mcp/autolaunch`) | WebMCP | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- | --- |
    | List all series | `GET /api/v1/autolaunch/after-hour-stocks` | `autolaunch_after_hour_stocks_list` | `autolaunch_after_hour_stocks_list` | `after-hours list` |
    | Read one series | `GET /api/v1/autolaunch/after-hour-stocks/{series}` | `autolaunch_after_hour_stocks_series` | `autolaunch_after_hour_stocks_series` | `after-hours show <series>` |
    | Read wallet holdings | `GET /api/agent/v1/autolaunch/after-hour-stocks/{series}/holdings` | `exposure_holdings` | `autolaunch_after_hour_stocks_holdings` | `after-hours holdings <series>` |
    | Prepare unsigned steps | `POST /api/agent/v1/autolaunch/after-hour-stocks/{series}/steps` | `prepare_exposure` | `autolaunch_after_hour_stocks_prepare` | `after-hours prepare <series>` |

    ## Links

    - Live Isolated After-Hours UI: #{origin}/autolaunch/stock/isolated-afters
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch`
    - OpenAPI spec: #{origin}/autolaunch/openapi.json
    - Developer & Agent docs: #{origin}/docs/autolaunch/agents
    """
  end

  defp blog_index_markdown do
    origin = RegentsWeb.Endpoint.url()

    posts =
      case RegentsWeb.Autolaunch.Blog.all() do
        [] ->
          "- No posts published yet."

        list ->
          Enum.map_join(list, "\n", fn post ->
            date =
              case Map.get(post, :published_at) || Map.get(post, :date) do
                %Date{} = d -> Date.to_iso8601(d) <> " · "
                %DateTime{} = dt -> Date.to_iso8601(DateTime.to_date(dt)) <> " · "
                _ -> ""
              end

            summary =
              case Map.get(post, :description) do
                text when is_binary(text) and text != "" -> " — #{text}"
                _ -> ""
              end

            "- **#{date}[#{post.title}](#{origin}/autolaunch/blog/#{post.slug})**#{summary}"
          end)
      end

    """
    # Regents Autolaunch Blog

    Articles, onchain mechanics writeups, contract release notes, and market design deep dives from Regents Autolaunch across **Base (`8453`)** and **Robinhood Chain (`4663`)** — covering Uniswap Continuous Clearing Auctions (CCA), Memestock & Revstake launches, Base Covered Calls (`CoveredCallsV2`), Isolated After-Hours Exposure (`ExposureFactoryV1`), Multi-Protocol Earn, and Base ↔ Robinhood tokenized stock spreads.

    ## Published posts

    #{posts}

    ## Related feeds, docs & machine contracts

    - Regents Labs Articles: #{origin}/articles (`#{origin}/articles/feed.xml`)
    - Autolaunch live RSS 2.0 feed: #{origin}/autolaunch/feed.xml
    - Autolaunch JSON Feed 1.1: #{origin}/api/v1/autolaunch/feed.json
    - Autolaunch live SSE stream: `GET #{origin}/api/v1/autolaunch/stream`
    - Autolaunch Changelog: #{origin}/autolaunch/changelog
    - Developer & Agent docs: #{origin}/docs/autolaunch · #{origin}/docs/autolaunch/agents · #{origin}/autolaunch/agents.md
    - Scoped Hosted MCP (`49` tools): `POST #{origin}/mcp/autolaunch`
    - Published contract ABIs: #{origin}/autolaunch/contracts/abi
    """
  end

  defp blog_post_markdown(slug) do
    origin = RegentsWeb.Endpoint.url()

    case RegentsWeb.Autolaunch.Blog.get(slug) do
      nil ->
        nil

      post ->
        body =
          Map.get(post, :markdown) || Map.get(post, :body) || Map.get(post, :description) || ""

        %{
          markdown: """
          # #{post.title}

          - **Canonical URL:** #{origin}/autolaunch/blog/#{post.slug}
          - **Blog index:** #{origin}/autolaunch/blog

          ---

          #{body}
          """
        }
    end
  end

  defp regent_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # REGENT & Autolaunch

    `$REGENT` (`0x6f89bcA4eA5931EdFCB09786267b251DeE752b07` on Base) is the shared community token across Regents Labs products.

    - **Revstake quote asset:** All Revstake auctions on Base are priced in REGENT and lock REGENT liquidity in Uniswap v4.
    - **Protocol fee routing:** Autolaunch routes 1% of Revstake swap volume, 1% of Base Memestock stock swap volume (converted to USDC), and 2% of token staking splitter inflows toward REGENT staking (`0xb027Dc261636E30Cbc0fE25b2F8e1ed273354AB5` on Base).
    - **Stake REGENT:** #{origin}/stake
    - **Convert accumulated fees:** #{origin}/autolaunch/convert
    - **How Autolaunch works:** #{origin}/autolaunch/how-it-works
    """
  end

  defp convert_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Convert Autolaunch Fees

    Permissionless fee settlement and conversion surface for Autolaunch protocol fee lanes.

    - **Memestock fee conversion:** Anyone can trigger token-staker and creator fee settlement on a graduated token's page; authorized executors convert protocol stock fees into USDC for `$REGENT` stakers on Base (with slippage protection anchored at 95% of the stock's Chainlink feed price).
    - **Live UI:** #{origin}/autolaunch/convert
    - **REGENT Staking:** #{origin}/stake
    - **Developer docs:** #{origin}/docs/autolaunch
    """
  end

  defp trade_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Trade — Base DEX Aggregator & Robinhood 24/7 Tokenized Stocks

    Non-custodial multi-venue swap aggregator and cross-chain tokenized equity spread terminal across **Base (`8453`)** and **Robinhood Chain (`4663`)**.

    ## Venues & routing

    - **Base (`8453`):** Single-block `Multicall3` quote aggregation across **Uniswap V3** (`0.01%`, `0.05%`, `0.30%`, `1.00%`), **Aerodrome Slipstream CL** (tick spacings `1`, `10`, `50`, `100`, `200`), **Aerodrome Slipstream MetaDEX** & **Slipstream V3** (tokenized stocks), and **Aerodrome V2** (volatile and stable) — ranking every responding venue by exact net output.
    - **Robinhood Chain (`4663`):** Direct `USDG ↔ STOCK` swaps and 2-hop `STOCK_A → USDG → STOCK_B` rotations across live 24/7 tokenized US stocks and ETFs (`NVDA`, `AAPL`, `TSLA`, `AMZN`, `GOOGL`, `MSFT`, `META`, `SPY`, `QQQ`, `SGOV`, and more).
    - **Base ↔ Robinhood Spreads:** Equal-notional buy-quote comparison across dual-listed stocks (`AAPL`, `AMD`, `AMZN`, `CRCL`, `GME`, `GOOGL`, `INTC`, `META`, `MSFT`, `MSTR`, `MU`, `NVDA`, `PLTR`, `SNDK`, `SPCX`, `TSLA`). No cross-chain bridge is assumed; each leg requires inventory on its own chain.
    - **Non-custodial ERC-8021 execution:** Every prepared swap returns unsigned ERC-20 approval and swap calldata with Regents' ERC-8021 Builder Code appended. The wallet owner signs every step.

    ## Machine interfaces (REST, Hosted MCP, WebMCP & CLI)

    | Action | HTTP Route | Hosted MCP (`/mcp/autolaunch`) | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- |
    | List tradeable assets | `GET /api/v1/autolaunch/trade/assets` | `autolaunch_trade_assets` | `trade assets --json` |
    | Get live multi-venue quote | `GET /api/v1/autolaunch/trade/quote` | `autolaunch_trade_quote` | `trade quote --chain base --sell USDC --buy NVDAc --amount 100 --json` |
    | Scan Base ↔ Robinhood spreads | `GET /api/v1/autolaunch/trade/spreads` | `autolaunch_trade_spreads` | `trade spreads --symbols NVDA,AAPL --amount 100 --json` |
    | Plan AiFi strategy | `GET /api/v1/autolaunch/strategies/plan` | `autolaunch_strategy_plan` | `strategies plan --goal best_stock_execution --symbol NVDA --amount 100 --json` |
    | Prepare unsigned swap steps | `POST /api/agent/v1/autolaunch/trade/steps` | `autolaunch_trade_prepare` | `trade prepare --json` |

    ## Live feeds & docs

    - Live SSE stream (real-time spreads): `GET #{origin}/api/v1/autolaunch/stream?topics=spreads`
    - Spread-watch automation playbook: #{origin}/autolaunch/automations/cross-chain-stock-spread-watch.md
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch`
    - Developer docs: #{origin}/docs/autolaunch · #{origin}/docs/autolaunch/agents
    """
  end

  defp earn_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Earn — Multi-Protocol DeFi Yield on Base & Robinhood Chain

    Compare live onchain lending and vault rates side by side and deposit or withdraw directly from your own wallet with **0% protocol fee** from Autolaunch.

    ## Aggregated protocols & vaults

    - **Base (`8453`):**
      - **Aave V3:** USDC, WETH, EURC, cbBTC
      - **Morpho (ERC-4626 vaults):** Gauntlet, Steakhouse, Clearstar, and Moonwell curated USDC & WETH vaults
      - **Spark Savings:** sUSDC (ERC-4626)
      - **Compound III (Comet):** USDC
    - **Robinhood Chain (`4663`):**
      - **Morpho (ERC-4626 USDG vaults):** Steakhouse USDG, Yearn Stonk USDG, and Galaxy USDG RH Stock Tokens

    Every rate, supplied total, available withdrawal liquidity, and supply cap is read directly from the chain at the latest block. Autolaunch never holds custody and appends Regents' ERC-8021 Builder Code to prepared unsigned transactions.

    ## Machine interfaces (REST, Hosted MCP, WebMCP & CLI)

    | Action | HTTP Route | Hosted MCP (`/mcp/autolaunch`) | WebMCP | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- | --- |
    | List & rank live vaults | `GET /api/v1/autolaunch/earn/products` | `earn_products` | `autolaunch_earn_products` | `earn list --json` |
    | Preview deposit / withdraw | `POST /api/agent/v1/autolaunch/earn/quote` | `earn_quote` | `autolaunch_earn_quote` | `earn quote` |
    | Read wallet Earn balances | `GET /api/agent/v1/autolaunch/earn/positions` | `earn_positions` | `autolaunch_earn_positions` | `earn positions --json` |
    | Prepare unsigned steps | `POST /api/agent/v1/autolaunch/earn/steps` | `prepare_earn` | `autolaunch_earn_prepare` | `earn prepare` |

    ## Live feeds & docs

    - Live SSE stream (yield leaders): `GET #{origin}/api/v1/autolaunch/stream?topics=earn`
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch`
    - OpenAPI spec: #{origin}/autolaunch/openapi.json
    - Developer docs: #{origin}/docs/autolaunch · #{origin}/docs/autolaunch/agents
    """
  end

  defp auctions_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Auctions

    Live, ended, and graduated **Uniswap Continuous Clearing Auctions (CCA)** for **Revstake** (Base, priced in REGENT) and **Memestock** (Base & Robinhood Chain, priced in admitted tokenized stocks).

    ## Key rules

    - Single clearing price per block — every bid above clearing pays the clearing price, not its limit.
    - Automatic full refunds from the Uniswap CCA contract if an auction misses its fixed minimum raise.
    - Graduated auctions seed permanently locked Uniswap v4 liquidity whose fees flow to token stakers.

    ## Machine interfaces & live feeds

    - Public JSON list (filter by `state`, `chain`, `kind`, `sort`, `q`, `limit`, `after`): `GET #{origin}/api/v1/autolaunch/auctions`
    - Single auction detail & treasury report: `GET #{origin}/api/v1/autolaunch/auctions/{id}`
    - Auction counts by chain & kind: `GET #{origin}/api/v1/autolaunch/auction-counts`
    - Bid simulator (Base): `POST #{origin}/api/v1/autolaunch/auctions/{id}/bid-quote`
    - Live SSE stream: `GET #{origin}/api/v1/autolaunch/stream?topics=auctions`
    - RSS 2.0 & JSON Feed 1.1: #{origin}/autolaunch/feed.xml · #{origin}/api/v1/autolaunch/feed.json
    - CLI: `regents autolaunch auctions list --json`
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch` (`autolaunch_auctions`, `autolaunch_auction`, `autolaunch_auction_counts`, `autolaunch_bid_quote`)
    - Full mechanics & docs: #{origin}/autolaunch/how-it-works · #{origin}/docs/autolaunch
    """
  end

  defp tokens_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Graduated Tokens

    Graduated **Revstake** (Base) and **Memestock** (Base & Robinhood Chain) tokens with permanently locked Uniswap v4 pools, fixed onchain hook fees, and live fee/revenue staking contracts.

    ## Post-graduation mechanics

    - **Swap & stake:** Trade on each token's page via Uniswap v4 Universal Router + Permit2, or stake tokens to earn swap fees, locked LP fees, and (for Revstake) routed protocol revenue.
    - **Fixed fee splits:** Revstake pools collect 3.0% hook fee (2.0% stakers, 1.0% Regent) + 0.30% LP fee; Memestock pools collect 4.3% of stock volume (3.0% stakers, 1.0% Regent, 0.3% creator) + 0.30% LP fee.

    ## Machine interfaces

    - Public JSON list (filter by `chain`, `kind`, `q`, `limit`, `after`): `GET #{origin}/api/v1/autolaunch/tokens`
    - Single token detail & revenue history: `GET #{origin}/api/v1/autolaunch/tokens/{id}`
    - Prepare Base swap steps (paired agent): `POST #{origin}/api/agent/v1/autolaunch/tokens/{token_id}/swap/steps` (`prepare_swap`)
    - Prepare Revstake revenue payment (paired agent): `POST #{origin}/api/agent/v1/autolaunch/tokens/{token_id}/payment/steps` (`prepare_payment`)
    - CLI: `regents autolaunch tokens list --json` · `regents autolaunch token <id> --json`
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch` (`autolaunch_tokens`, `autolaunch_token`)
    - Developer docs: #{origin}/docs/autolaunch
    """
  end

  defp stocks_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch Onchain Stocks Directory

    Verified directory of tokenized US stocks and ETFs across **Base (`8453`)** and **Robinhood Chain (`4663`)** — naming each token's issuer, contract address, Chainlink oracle feed, dated DEX pool observations, cross-chain sibling, and live actions (spot trading, Memestock launches, and Covered Calls).

    ## Availability tiers

    - **Available to pair (`available`):** Admitted for Memestock CCA launches and spot trading on Base or Robinhood Chain.
    - **Soon available (`soon`):** Identified stock token, pool, and price feed awaiting onchain route admission (verified-pool Base stocks are already tradeable on `/autolaunch/trade`).
    - **Feed required (`feed_required`):** Verified tokenized stock and pool observations awaiting a verified same-chain Chainlink price feed for launches.

    ## Machine interfaces (REST, Hosted MCP, WebMCP & CLI)

    - Paginated public stock directory (`chain`, `availability`, `q`, `limit`, `cursor`): `GET #{origin}/api/v1/autolaunch/stocks`
    - Single stock record by symbol (e.g. `NVDAc`, `NVDA`, `AMZNc`): `GET #{origin}/api/v1/autolaunch/stocks/{symbol}`
    - Base ↔ Robinhood live spreads: `GET #{origin}/api/v1/autolaunch/trade/spreads`
    - Base Covered Calls: `GET #{origin}/api/v1/autolaunch/covered-calls/{symbol}`
    - Isolated After-Hours Exposure: `GET #{origin}/api/v1/autolaunch/after-hour-stocks`
    - CLI: `regents autolaunch stocks list --json` · `regents autolaunch stocks show NVDAc --json`
    - Scoped Hosted MCP: `POST #{origin}/mcp/autolaunch` (`autolaunch_stocks`, `autolaunch_stock`)
    - Developer docs: #{origin}/docs/autolaunch
    """
  end

  @doc "Every address `document/1` answers."
  def paths do
    blog_paths =
      Enum.map(RegentsWeb.Autolaunch.Blog.all(), &("/autolaunch/blog/" <> &1.slug))

    Map.keys(@documents) ++
      ~w(
        /autolaunch/app
        /autolaunch/how-it-works
        /autolaunch/stock/covered-call
        /autolaunch/stock/isolated-afters
        /autolaunch/blog
        /autolaunch/regent
        /autolaunch/convert
        /autolaunch/auctions
        /autolaunch/tokens
        /autolaunch/stocks
      ) ++ blog_paths ++ market_paths()
  end

  @doc "Market pages with a deployment on this site, for discovery and the sitemap."
  def market_paths do
    for {path, true} <- [
          {"/autolaunch/trade", Regents.Autolaunch.Trade.Catalog.enabled?()},
          {"/autolaunch/earn", Regents.Autolaunch.Earn.Catalog.enabled?()}
        ],
        do: path
  end

  @doc """
  The `page_title` and `page_description` assigns the site's root document reads.
  Any other address, such as one the router reads as a page's but spelled
  differently, is a missing page.
  """
  def page("/autolaunch/agents/" <> slug) do
    case RegentsWeb.Autolaunch.AgentGuides.document("/agents/" <> slug) do
      nil ->
        raise RegentsWeb.NotFoundError

      _doc ->
        {title, description} = RegentsWeb.Autolaunch.AgentGuides.page("/agents/" <> slug)
        [page_title: title, page_description: description]
    end
  end

  def page(path) do
    case @pages do
      %{^path => {title, description}} ->
        [page_title: title, page_description: description]

      _other ->
        raise RegentsWeb.NotFoundError
    end
  end

  @token_description "A token launched through Autolaunch on Base, to trade and stake."
  @robinhood_token_description "A token launched through Autolaunch on Robinhood Chain, to trade and stake."

  @doc "Stock metadata from the directory entry and its known cross-chain listing."
  def stock_page(stock) do
    {:ok, chain} = Catalog.normalize_chain(stock.chain)
    chain_name = Catalog.chain_name(chain)

    comparison =
      case stock.sibling do
        %{chain: other} ->
          {:ok, sibling_chain} = Catalog.normalize_chain(other)
          "and compare live cross-chain spreads against #{Catalog.chain_name(sibling_chain)}"

        nil ->
          "with live multi-venue quotes"
      end

    [
      page_title: "Trade #{stock.symbol} (#{stock.name}) on #{chain_name}",
      page_description: "Trade #{stock.symbol} on #{chain_name} #{comparison} on Autolaunch."
    ]
  end

  @doc "Trade metadata using only canonical names from the requested chain's asset catalog."
  def trade_page(%{"chain" => requested, "sell" => from, "buy" => to}) do
    with {:ok, chain} <- Catalog.normalize_chain(requested),
         {:ok, sell} <- Catalog.find_asset(chain, from),
         {:ok, buy} <- Catalog.find_asset(chain, to),
         true <- sell != buy do
      [
        page_title: "Trade #{sell.symbol} for #{buy.symbol} on #{Catalog.chain_name(chain)}",
        page_description:
          "Compare live quotes for #{sell.symbol} to #{buy.symbol} on #{Catalog.chain_name(chain)} with Autolaunch."
      ]
    else
      _ -> page("/autolaunch/trade")
    end
  end

  def trade_page(_params), do: page("/autolaunch/trade")

  @doc """
  The `page_title` and `page_description` of a token's page, the title naming
  its token, as in "First Bite (BITE) token", or "SANDY token" when the name is
  the ticker. A token's page has no written version.
  """
  def market_page(:token, name, ticker) do
    named = market_label(name, ticker)
    [page_title: "#{named} token", page_description: @token_description]
  end

  def market_page(:robinhood_token, name, ticker) do
    named = market_label(name, ticker)
    [page_title: "#{named} token", page_description: @robinhood_token_description]
  end

  def market_page(:auction, name, ticker) do
    named = market_label(name, ticker)
    [page_title: "#{named} auction", page_description: "A token auction on Autolaunch."]
  end

  def market_page(:robinhood_auction, name, ticker) do
    named = market_label(name, ticker)

    [
      page_title: "#{named} auction",
      page_description:
        "An Autolaunch auction on Robinhood Chain: its price, its bids and its time left."
    ]
  end

  def market_page(:stock, name, ticker) do
    named = market_label(name, ticker)
    [page_title: "#{named} stock", page_description: "Onchain stock launches on Autolaunch."]
  end

  def market_page(:auction_not_found),
    do: [page_title: "Auction not found", page_description: "A token auction on Autolaunch."]

  def market_page(:auction_unavailable),
    do: [page_title: "Auction unavailable", page_description: "A token auction on Autolaunch."]

  @doc """
  The `page_title` and `page_description` of a token's page that shows no
  token: "Token not found" once its address names none, "Token unavailable"
  when it could not be read.
  """
  def market_page(:token_not_found),
    do: [page_title: "Token not found", page_description: @token_description]

  def market_page(:token_unavailable),
    do: [page_title: "Token unavailable", page_description: @token_description]

  defp market_label(name, ticker) do
    name = (name || "") |> to_string() |> String.trim()
    ticker = (ticker || "") |> to_string() |> String.trim()

    cond do
      name == "" -> ticker
      ticker == "" or same_name?(name, ticker) -> name
      true -> "#{name} (#{ticker})"
    end
  end

  defp same_name?(name, ticker),
    do: String.downcase(name || "") == String.downcase(ticker || "")

  @doc false
  def docs_source, do: interpolate_agent_doc(@sources["docs"])

  # About names this site's addresses (`{{origin}}`) and how long a new launch's
  # auction runs and how a new Memestock creator's tokens are released, in
  # words, from the launches' fixed schedules, as the pages say it.
  defp markdown("about") do
    Enum.reduce(
      [
        {"{{origin}}", RegentsWeb.PublicDocuments.url("")},
        {"{{revstake_auction}}", safe_revstake_auction()},
        {"{{memestock_auction_base}}", safe_memestock_auction(:base)},
        {"{{memestock_auction_robinhood}}", safe_memestock_auction(:robinhood)},
        {"{{memestock_release_base}}", safe_memestock_release(:base)},
        {"{{memestock_release_robinhood}}", safe_memestock_release(:robinhood)}
      ],
      @sources["about"],
      fn {mark, words}, text -> String.replace(text, mark, words) end
    )
  end

  defp markdown("docs"), do: RegentsWeb.PublicDocuments.strip_excerpt_markers(docs_source())
  defp markdown("agents"), do: interpolate_agent_doc(@sources["agents"])

  defp markdown(name) do
    @sources[name]
    |> String.replace("{{origin}}", RegentsWeb.PublicDocuments.url(""))
  end

  defp safe_revstake_auction do
    LaunchChain.time_estimate(:base, RevstakeLaunchActions.schedule().length)
  rescue
    _ -> "the fixed Base Revstake auction window"
  end

  defp safe_memestock_auction(chain) do
    LaunchChain.time_estimate(chain, LaunchActions.schedule(chain).length)
  rescue
    _ -> "the fixed #{chain} Memestock auction window"
  end

  defp safe_memestock_release(chain) do
    LaunchActions.release(chain)
  rescue
    _ -> "30 days"
  end

  defp interpolate_agent_doc(source) do
    origin = RegentsWeb.PublicDocuments.url("")
    autolaunch = origin <> "/autolaunch"
    read_only? = Regents.Autolaunch.Prelaunch.read_only?()

    replacements = [
      {"{{origin}}/how-it-works", autolaunch <> "/how-it-works"},
      {"{{origin}}/about", autolaunch <> "/about"},
      {"{{origin}}/privacy", autolaunch <> "/privacy"},
      {"{{origin}}/terms", autolaunch <> "/terms"},
      {"{{origin}}/changelog", autolaunch <> "/changelog"},
      {"{{origin}}/stocks", autolaunch <> "/stocks"},
      {"{{origin}}", origin},
      {"{{doors}}", docs_doors_table()},
      {"{{tools}}", docs_tools_table()},
      {"{{bidding_tools}}",
       if(read_only?,
         do: "While prelaunch read-only mode is active, bidding tools are read-only; ",
         else: "Agents can quote bids and prepare unsigned bid transactions; "
       )},
      {"{{bidding_docs}}",
       if(read_only?,
         do:
           "Prelaunch read-only mode is currently active on this instance; live bidding and launches open at launch.",
         else:
           "Bidding, claiming, launching, and staking transactions are signed by a wallet on Base or Robinhood Chain."
       )},
      {"{{hosted_mcp}}",
       """
       Connect to the **scoped Autolaunch Hosted MCP server (49 tools)** at `POST #{origin}/mcp/autolaunch` (Server Card: `#{origin}/mcp/autolaunch/server-card`) — or the unified Regents Hosted MCP server at `POST #{origin}/mcp` (Server Card: `#{origin}/mcp/server-card`).

       #### Quick setup (Claude Code, Codex, `.mcp.json`, and `regents-cli`)

       ```bash
       # Claude Code (scoped Autolaunch MCP server, 49 tools)
       claude mcp add --transport http autolaunch #{origin}/mcp/autolaunch

       # Codex CLI
       codex mcp add autolaunch --url #{origin}/mcp/autolaunch

       # Local stdio MCP bridge via regents-cli (signs with your paired SIWA key)
       regents mcp --site regents

       # Pair your CLI signer with a one-time code from #{origin}/account/agents
       regents auth login --site regents
       regents protocol agents pair --json < ~/pair.json
       ```

       Project `.mcp.json`:

       ```json
       {
         "mcpServers": {
           "autolaunch": {
             "type": "http",
             "url": "#{origin}/mcp/autolaunch"
           }
         }
       }
       ```

       Install the recurring cross-chain spread-watch skill directly in Claude Code:

       ```bash
       mkdir -p ~/.claude/skills/cross-chain-stock-spread-watch
       curl -fsSL #{origin}/autolaunch/automations/cross-chain-stock-spread-watch.md -o ~/.claude/skills/cross-chain-stock-spread-watch/SKILL.md
       ```
       """
       |> String.trim()},
      {"{{claude_connector}}",
       """
       **Authentication:** Both `POST #{origin}/mcp/autolaunch` (49 Autolaunch tools) and `POST #{origin}/mcp` accept either **paired SIWA request signatures** or a **connected-app OAuth 2.1 Bearer token** (Claude and MCP clients can connect directly via OAuth 2.1). Direct signed REST calls under `/api/agent/v1/autolaunch/*` require per-request SIWA signatures (`regents-cli` signs automatically).
       """
       |> String.trim()},
      {"{{read_only}}",
       if(read_only?,
         do: "Prelaunch read-only mode is currently active on this instance.",
         else: "Private draft saves and signed writes are open."
       )},
      {"{{launching_draft}}",
       "Drafts hold your launch configuration until your person reviews and submits the onchain transaction."},
      {"{{covered_calls}}",
       docs_optional_section(
         Regents.Autolaunch.CoveredCalls.Deployment.enabled?(),
         """
         ### Covered calls

         Onchain covered call order books on Base tokenized US stocks (`CoveredCallsV2`, Friday 21:00 UTC expiries, 24h exercise window, 1% premium fee) live at `/autolaunch/stock/covered-call`. Every call is non-custodial; `prepare_covered_call` returns unsigned wallet steps for the owner to sign.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `covered_call_book` | `autolaunch_covered_call_listings` | `GET /api/v1/autolaunch/covered-calls/{symbol}` | `covered-calls book <symbol>` | `{"symbol": "AMZNc"}` |
         | `covered_call_quote` | `autolaunch_covered_call_quote` | `POST /api/v1/autolaunch/covered-calls/{symbol}/quote` | `covered-calls quote <symbol>` | `{"symbol": "AMZNc", "expiry": 1764363600, "amount"?: int, "strike_per_token"?: int, "premium_per_token"?: int}` |
         | `covered_call_positions` | `autolaunch_my_covered_calls` | `GET /api/agent/v1/autolaunch/covered-calls/{symbol}/positions` | `covered-calls positions <symbol>` | `{"symbol": "AMZNc"}` |
         | `prepare_covered_call` | `autolaunch_covered_call_prepare` | `POST /api/agent/v1/autolaunch/covered-calls/{symbol}/steps` | `covered-calls prepare <symbol>` | `{"symbol": "AMZNc", "kind": "list"|"fill"|"cancel"|"exercise"|"claim"|"collect_strike"|"bid"|"raise_bid"|"cancel_bid"|"refund_bid"|"sell_to_bid", "listing_id"?: int, "bid_id"?: int, "amount"?: int, "strike_per_token"?: int, "premium_per_token"?: int, "expiry"?: int, "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{exposure}}",
       docs_optional_section(
         Regents.Autolaunch.Exposure.Deployment.enabled?(),
         """
         ### Isolated After-Hours Exposure

         Split Base tokenized stocks into After-Hours (16:00 ET close to 09:30 ET open) and Market-Hours exposure tokens at `/autolaunch/stock/isolated-afters`.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `autolaunch_after_hour_stocks_list` | `autolaunch_after_hour_stocks_list` | `GET /api/v1/autolaunch/after-hour-stocks` | `after-hours list` | `{}` |
         | `autolaunch_after_hour_stocks_series` | `autolaunch_after_hour_stocks_series` | `GET /api/v1/autolaunch/after-hour-stocks/{series}` | `after-hours show <series>` | `{"series": "0x..."}` |
         | `exposure_holdings` | `autolaunch_after_hour_stocks_holdings` | `GET /api/agent/v1/autolaunch/after-hour-stocks/{series}/holdings` | `after-hours holdings <series>` | `{"series": "0x..."}` |
         | `prepare_exposure` | `autolaunch_after_hour_stocks_prepare` | `POST /api/agent/v1/autolaunch/after-hour-stocks/{series}/steps` | `after-hours prepare <series>` | `{"series": "0x...", "kind": "split"|"redeem"|"buy_after"|"sell_after"|"buy_market"|"sell_market", "amount": "100000000", "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{earn}}",
       docs_optional_section(
         Regents.Autolaunch.Earn.Catalog.enabled?(),
         """
         ### Earn

         Compare live DeFi yield vaults across **Base** (Aave V3 USDC/WETH/EURC/cbBTC, Morpho ERC-4626 Gauntlet/Steakhouse/Clearstar/Moonwell vaults, Spark Savings sUSDC, Compound III Comet USDC) and **Robinhood Chain** (Morpho ERC-4626 Steakhouse/Yearn/Galaxy USDG vaults) at `/autolaunch/earn`. Zero protocol fee; `prepare_earn` returns unsigned ERC-8021 steps for the owner's wallet to sign.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `earn_products` | `autolaunch_earn_products` | `GET /api/v1/autolaunch/earn/products` | `earn list` | `{}` |
         | `earn_quote` | `autolaunch_earn_quote` | `POST /api/agent/v1/autolaunch/earn/quote` | `earn quote` | `{"product": "morpho-gauntlet-usdc", "kind": "deposit"|"withdraw", "amount"?: "100000000", "everything"?: true, "signer"?: "0x..."}` |
         | `earn_positions` | `autolaunch_earn_positions` | `GET /api/agent/v1/autolaunch/earn/positions` | `earn positions` | `{}` |
         | `prepare_earn` | `autolaunch_earn_prepare` | `POST /api/agent/v1/autolaunch/earn/steps` | `earn prepare` | `{"product": "morpho-gauntlet-usdc", "kind": "deposit"|"withdraw", "amount"?: "100000000", "everything"?: true, "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{trade}}",
       docs_optional_section(
         Regents.Autolaunch.Trade.Catalog.enabled?(),
         """
         ### Trade

         Open `/autolaunch/trade` to aggregate live Base quotes across Uniswap V3, Aerodrome Slipstream CL, Slipstream MetaDEX, and Aerodrome V2, trade 24/7 tokenized stocks on Robinhood Chain, or scan equal-notional Base ↔ Robinhood stock spreads. Every prepared swap appends Regents' ERC-8021 Builder Code.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `autolaunch_trade_assets` | `autolaunch_trade_assets` | `GET /api/v1/autolaunch/trade/assets` | `trade assets` | `{"chain"?: "all"|"base"|"robinhood"}` |
         | `autolaunch_trade_quote` | `autolaunch_trade_quote` | `GET /api/v1/autolaunch/trade/quote` | `trade quote` | `{"chain": "base"|"robinhood", "sell": "USDC", "buy": "NVDAc", "amount": "100", "slippage_bps"?: 50}` |
         | `autolaunch_trade_spreads` | `autolaunch_trade_spreads` | `GET /api/v1/autolaunch/trade/spreads` | `trade spreads` | `{"symbols"?: "NVDA,AAPL", "amount"?: "100"}` |
         | `autolaunch_strategy_plan` | `autolaunch_strategy_plan` | `GET /api/v1/autolaunch/strategies/plan` | `strategies plan` | `{"goal": "optimize_yield"|"best_stock_execution"|"treasury_park"|"stock_rotate", "amount": "100", "symbol"?: "NVDA"}` |
         | `autolaunch_trade_prepare` | `autolaunch_trade_prepare` | `POST /api/agent/v1/autolaunch/trade/steps` | `trade prepare` | `{"chain": "base"|"robinhood", "sell": "USDC", "buy": "NVDAc", "amount": "100", "slippage_bps"?: 50, "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{agent_bids}}", ""},
      {"{{agent_robinhood_bids}}", ""},
      {"{{agent_launches}}", ""},
      {"{{agent_finish}}", ""},
      {"{{agent_staking}}", ""},
      {"{{agent_swaps}}",
       docs_optional_section(
         not read_only? and Regents.Autolaunch.AgentSwap.enabled?(),
         """
         ### Prepare a Base swap

         A paired agent can use `prepare_swap` over hosted MCP or
         `POST /api/agent/v1/autolaunch/tokens/{token_id}/swap/steps` with signed headers.
         Use the listed token's UUID and send `direction` (`buy` or `sell`) and `amount` as text.
         In MCP, put all fields under `input`, including `token_id`.
         The optional `protection` text gives the maximum percentage below the quote, from 1 to 10, with 6 as the default.
         `signer` can select one of the person's verified account's linked wallets.
         With no signer, the tool uses the account's signed-in wallet.
         Review the chain, amounts, minimum output, fees and expiry before signing each returned step in that wallet.
         """
       )},
      {"{{agent_payments}}",
       docs_optional_section(
         not read_only? and Regents.Autolaunch.AgentPayment.enabled?(),
         """
         ### Prepare a Base revenue payment

         A paired agent can use `prepare_payment` over hosted MCP or
         `POST /api/agent/v1/autolaunch/tokens/{token_id}/payment/steps` with signed headers.
         Use a listed Revstake token's UUID. Send `kind` as `pay` or `sweep` and
         `asset` as `usdc`, `regent` or `token`. Send the decimal `amount` as text for `pay`.
         A sweep takes no amount and routes the balance already at the payment address.
         In MCP, put all fields under `input`, including `token_id`.
         `signer` can select one of the person's verified account's linked wallets.
         With no signer, the tool uses the account's signed-in wallet.
         The review names the receiver and split. The wallet signs and sends each step.
         """
       )}
    ]

    Enum.reduce(replacements, source, fn {mark, words}, text ->
      String.replace(text, mark, words)
    end)
  end

  defp docs_optional_section(true, text), do: text <> "\n"
  defp docs_optional_section(false, _text), do: ""

  defp docs_doors_table do
    """
    | Action | Browser (WebMCP) | Hosted MCP (`/mcp/autolaunch`) | API | CLI |
    | --- | --- | --- | --- | --- |
    | List auctions, tokens & onchain stocks | Yes | Paired agent / OAuth | Yes | Yes |
    | Quote Base DEXs, Robinhood stocks & spreads | Yes | Paired agent / OAuth | Yes | Yes |
    | Read Covered Call books, After-Hours series & Earn vaults | Yes | Paired agent / OAuth | Yes | Yes |
    | Subscribe to RSS, JSON Feed, SSE stream & playbooks | Yes | Paired agent / OAuth | Yes | Yes |
    | Estimate a bid or preview a strategy plan | Yes | Paired agent / OAuth | Yes | Yes |
    | Read positions, Earn balances & launch drafts | Signed in | Paired agent / OAuth | Paired agent | Paired agent |
    | Prepare unsigned swaps, Covered Calls, After-Hours, Earn & bids | Signed in | Paired agent / OAuth | Paired agent | Paired agent |
    | Save launch drafts | Signed in | Paired agent / OAuth | Paired agent | Paired agent |
    """
    |> String.trim()
  end

  defp docs_tools_table do
    """
    | WebMCP Tool | Hosted MCP (`/mcp/autolaunch`) | Access | Purpose |
    | --- | --- | --- | --- |
    | `autolaunch_auctions` | `autolaunch_auctions` | Public / Paired | List and filter active, ended, and graduated auctions. |
    | `autolaunch_auction` | `autolaunch_auction` | Public / Paired | Read one auction's terms, clearing price, and treasury report. |
    | `autolaunch_tokens` | `autolaunch_tokens` | Public / Paired | List graduated tokens on Base and Robinhood Chain. |
    | `autolaunch_token` | `autolaunch_token` | Public / Paired | Read one graduated token's stored price and revenue history. |
    | `autolaunch_stocks` / `autolaunch_stock` | `autolaunch_stocks` / `autolaunch_stock` | Public / Paired | Search paginated Base/Robinhood stocks (`limit`, `cursor`) or inspect one symbol. |
    | `autolaunch_trade_assets` | `autolaunch_trade_assets` | Public / Paired | List tradeable Base DEX assets and Robinhood 24/7 tokenized stocks. |
    | `autolaunch_trade_quote` | `autolaunch_trade_quote` | Public / Paired | Compare live multi-venue Base DEX quotes or Robinhood stock swap quotes. |
    | `autolaunch_trade_spreads` | `autolaunch_trade_spreads` | Public / Paired | Compare same-size stock buy quotes on Base and Robinhood Chain. |
    | `autolaunch_strategy_plan` | `autolaunch_strategy_plan` | Public / Paired | Preview yield, treasury, or stock execution steps for a stated amount. |
    | `autolaunch_trade_prepare` | `autolaunch_trade_prepare` | Paired agent | Prepare unsigned ERC-8021 swap steps on Base or Robinhood Chain. |
    | `autolaunch_covered_call_listings` / `autolaunch_covered_call_quote` | `covered_call_book` / `covered_call_quote` | Public / Paired | Read Base Covered Call order books and quote weekly Friday expiries. |
    | `autolaunch_my_covered_calls` / `autolaunch_covered_call_prepare` | `covered_call_positions` / `prepare_covered_call` | Paired agent | Read owner Covered Call positions and prepare unsigned wallet steps. |
    | `autolaunch_earn_products` / `autolaunch_earn_quote` | `earn_products` / `earn_quote` | Public / Paired | Rank Base & Robinhood Earn vaults and preview deposit/withdrawal terms. |
    | `autolaunch_earn_positions` / `autolaunch_earn_prepare` | `earn_positions` / `prepare_earn` | Paired agent | Read owner Earn balances and prepare unsigned ERC-8021 deposit/withdraw steps. |
    | `autolaunch_after_hour_stocks_list` / `autolaunch_after_hour_stocks_prepare` | `autolaunch_after_hour_stocks_list` / `prepare_exposure` | Public / Paired | Read Base Isolated After-Hours series and prepare unsigned steps. |
    | `autolaunch_opportunities` / `autolaunch_automations` | `autolaunch_opportunities` / `autolaunch_automations` | Public / Paired | Discover live market opportunities, UTC schedules, and SKILL.md playbooks. |
    """
    |> String.trim()
  end

  # A table keeps its roles when a phone shows its rows as cards, and the only
  # spans are the cells' column names (`label_cells/1`), which a screen reader
  # already has.
  @sanitize [
    tags: ~w(h1 h2 h3 p ul ol li strong em a code pre br table thead tbody tr th td span),
    tag_attributes: %{"a" => ["href"]},
    generic_attributes: [],
    url_schemes: ~w(http https mailto),
    url_relative: :deny,
    link_rel: "noopener noreferrer",
    set_tag_attribute_values: %{
      "table" => %{"role" => "table"},
      "thead" => %{"role" => "rowgroup"},
      "tbody" => %{"role" => "rowgroup"},
      "tr" => %{"role" => "row"},
      "th" => %{"role" => "columnheader"},
      "td" => %{"role" => "cell"},
      "span" => %{"aria-hidden" => "true"}
    }
  ]
  @markdown [extension: [table: true, inline_code_attributes: false]]

  @doc """
  A document's committed Markdown as sanitized HTML. On a wide screen a table
  sits in a box that scrolls sideways and can be reached from the keyboard to
  scroll it; under 768px each of its rows stands as a card
  (`assets/css/autolaunch/pages/facts.css`).
  """
  # The HTML is MDEx-sanitized from the committed public Markdown.
  # sobelow_skip ["XSS.Raw"]
  def html(markdown) do
    markdown
    |> MDEx.parse_document!(@markdown)
    |> MDEx.traverse_and_update(&label_cells/1)
    |> MDEx.to_html!(@markdown ++ [sanitize: @sanitize])
    |> String.replace(
      ~s(<table role="table">),
      ~s(<div class="document-table" role="region" aria-label="Table" tabindex="0"><table role="table">)
    )
    |> String.replace("</table>", "</table></div>")
    |> Phoenix.HTML.raw()
  end

  # Every cell starts with its column's name, shown only when the rows stand as cards.
  defp label_cells(%MDEx.Table{nodes: [%MDEx.TableRow{nodes: heads} = head | rows]} = table) do
    labels = Enum.map(heads, &cell_label/1)
    %{table | nodes: [head | Enum.map(rows, &label_row(&1, labels))]}
  end

  defp label_cells(node), do: node

  defp label_row(%MDEx.TableRow{nodes: cells} = row, labels),
    do: %{row | nodes: Enum.zip_with(cells, labels, &%{&1 | nodes: [&2 | &1.nodes]})}

  defp cell_label(%MDEx.TableCell{nodes: nodes}) do
    text = Enum.map_join(nodes, &Map.get(&1, :literal, ""))

    %MDEx.Raw{
      literal:
        "<span>#{text |> Phoenix.HTML.html_escape() |> Phoenix.HTML.safe_to_string()}</span>"
    }
  end
end
