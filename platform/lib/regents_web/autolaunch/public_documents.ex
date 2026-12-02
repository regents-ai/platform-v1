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

  # Each written page's Markdown by its address. The developer guide in
  # `docs.md` has no address of its own: `/autolaunch/docs` redirects to
  # `/docs/autolaunch`, which reads its sections through `docs_source/0`.
  @documents %{
    "/autolaunch/about" => "about",
    "/autolaunch/changelog" => "changelog",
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
      {"Markets, Stocks, Covered Calls & Auctions · Regents Autolaunch",
       "Explore live Base and Robinhood Chain tokenized stocks, covered calls, multi-protocol Earn vaults, cross-chain spreads, and Uniswap v4 token auctions on Regents Autolaunch."},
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
    "/autolaunch/agents" => {"Agents", "Connect your AI agent to Autolaunch."},
    "/autolaunch/privacy" =>
      {"Privacy Policy", "How Regents Labs handles information on Autolaunch."},
    "/autolaunch/terms" => {"Terms of Use", "Terms governing use of Autolaunch."},
    "/autolaunch/create" =>
      {"Create Memestock", "Launch a Memestock token auction on Base or Robinhood Chain."},
    "/autolaunch/agent-business" =>
      {"Launch Revstake", "Launch a Revstake AI agent token auction on Base."},
    "/autolaunch/stocks" =>
      {"Stocks",
       "Base and Robinhood Chain tokenized stocks: issuers, contracts, price feeds, pool evidence, and what each one supports on Autolaunch."},
    "/autolaunch/portfolio" =>
      {"Portfolio", "Your Autolaunch bids, claims, refunds, and token positions."},
    "/autolaunch/regent" =>
      {"REGENT", "How REGENT connects to Autolaunch launches and staking rewards."},
    "/autolaunch/convert" => {"Convert fees", "Convert accumulated launch fees into REGENT."},
    "/autolaunch/stock/covered-call" =>
      {"Covered Calls",
       "Weekly onchain covered calls on Base stock tokens, settled in USDC with a 24-hour exercise window."},
    "/autolaunch/stock/isolated-afters" =>
      {"Isolated After-Hours Exposure",
       "Split a Base stock token into After-hours and Market-hours tokens priced from Chainlink at each open and close."},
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

    trade =
      if Regents.Autolaunch.Trade.Catalog.enabled?(),
        do:
          "| Trade and Base ↔ Robinhood spreads | #{origin}/autolaunch/trade | `GET /api/v1/autolaunch/trade/quote`, `GET /api/v1/autolaunch/trade/spreads` |\n",
        else: ""

    earn =
      if Regents.Autolaunch.Earn.Catalog.enabled?(),
        do:
          "| Earn vaults (Aave V3, Morpho, Spark, Compound III) | #{origin}/autolaunch/earn | `GET /api/v1/autolaunch/earn/products` |\n",
        else: ""

    """
    # Autolaunch markets

    Autolaunch is Regents Labs' non-custodial market site on Base (`8453`) and Robinhood Chain (`4663`). Every transaction it prepares is unsigned, carries Regents' ERC-8021 Builder Code, and is signed by the person's own wallet. Public reads, quotes and feeds need no account or API key.

    ## Markets

    | Market | Page | Public read |
    | --- | --- | --- |
    | Tokenized stocks on Base and Robinhood Chain | #{origin}/autolaunch/stocks | `GET /api/v1/autolaunch/stocks` |
    #{trade}#{earn}| Covered calls on Base stock tokens | #{origin}/autolaunch/stock/covered-call | `GET /api/v1/autolaunch/covered-calls/{symbol}` |
    | Isolated After-Hours Exposure (version 1 ended, version 2 in development) | #{origin}/autolaunch/stock/isolated-afters | `GET /api/v1/autolaunch/after-hour-stocks` |
    | Memestock and Revstake auctions | #{origin}/autolaunch/auctions | `GET /api/v1/autolaunch/auctions` |
    | Graduated tokens and staking | #{origin}/autolaunch/tokens | `GET /api/v1/autolaunch/tokens` |

    The auction rules, supply splits and fees are on #{origin}/autolaunch/how-it-works.

    ## For agents

    - Hosted MCP: `POST #{origin}/mcp/autolaunch` (server card: #{origin}/mcp/autolaunch/server-card). Tool names, input schemas and setup for Claude Code, Codex and `.mcp.json` are on #{origin}/docs/autolaunch/agents.
    - Keyless feeds: SSE at `GET #{origin}/api/v1/autolaunch/stream`, RSS at #{origin}/autolaunch/feed.xml, JSON Feed at #{origin}/api/v1/autolaunch/feed.json.
    - Contracts and capabilities: #{origin}/autolaunch/openapi.json, #{origin}/autolaunch/capabilities.json, #{origin}/autolaunch/contracts/abi.
    - Guides: #{origin}/docs/autolaunch, #{origin}/autolaunch/agents.md, #{origin}/autolaunch/llms.txt.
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
    # How Autolaunch works

    Every Autolaunch token is sold in a Uniswap Continuous Clearing Auction (CCA). A successful auction graduates into a Uniswap v4 pool whose liquidity is locked for good and whose trading fees go to stakers.

    ## The auction

    - A bidder sets a total budget and a maximum price per token.
    - The bid is spread across the remaining blocks. Each block clears at one price, where demand meets the tokens released in that block.
    - Every bid above the clearing price pays the clearing price, not its own limit. Arriving early, bundling or timing a block gives no better price.
    - From v2 on, an auction opens at the lowest floor the contract accepts, and its minimum raise is the whole sale allocation at that floor. The launcher chooses neither. If the minimum is not met, the Uniswap auction contract refunds every bid in full and every token is retired to the dead address.

    ## Supply and terms

    | Field | Revstake (Base v3) | Memestock (Base v3 and Robinhood v2) |
    | --- | --- | --- |
    | Quote asset | REGENT on Base | An admitted tokenized stock (USDC or USDG can be converted in the same transaction) |
    | Total supply | 100,000,000,000 | 1,000,000,000 |
    | Auction allocation | 20% (20B) | 49.75% (497.5M) |
    | Locked Uniswap v4 liquidity reserve | Up to 10% (10B) | 49.75% (497.5M) |
    | Treasury or creator | 70% vests to the treasury over 1 year | 0.5% (5M) released to the creator (#{base_rel} on Base, #{rh_rel} on Robinhood Chain) |
    | Auction length | #{revstake_len} | #{base_len} on Base, #{rh_len} on Robinhood Chain |
    | Launch fee | None (gas only) | None (gas only) |

    The four v1 Memestock launches (`AGI`, `JollyB`, `BITE`, `RDOG`) keep their original 80% / 20% terms. Claims, trading and staking work for them as for every other token.

    ## Trading fees and staking

    Every pool charges the standard 0.30% Uniswap v4 LP fee, which the locked position collects for token stakers, plus a fixed hook fee:

    - Revstake (Base v2 and v3): 3.0% hook fee. 2.0% goes to the token's staking splitter and 1.0% to REGENT staking (or to the Regent Safe when it is collected in the launch token). A launcher can also send offchain or x402 stablecoin revenue to the token's payment receiver.
    - Memestock (Base v2 and v3, Robinhood v2): 4.3% of gross stock volume. 3.0% goes to the token's staking splitter, 1.0% to REGENT staking (converted to USDC on Base, held as USDG on Robinhood Chain until the transfer to Base is set up) and 0.3% to the launch creator, in stock.
    - Staking splitter: each token's splitter keeps 2% for Regent and pays the other 98% to stakers. On Memestock that is pro rata to the staked amount. On Revstake it follows each staker's share of total supply, and the unstaked share goes to the treasury.

    ## Safety boundaries

    - Liquidity is locked in a contract that can only collect trading fees. Anyone can settle those fees into the staking pot from the token's page.
    - Trading fees and staking splits are fixed in the contracts.
    - Autolaunch never holds keys. Every bid, claim, launch, trade and stake is signed by the person's own wallet.

    ## Other markets

    - Trade and spreads: #{origin}/autolaunch/trade (`GET /api/v1/autolaunch/trade/quote`, `GET /api/v1/autolaunch/trade/spreads`)
    - Covered calls: #{origin}/autolaunch/stock/covered-call (`GET /api/v1/autolaunch/covered-calls/{symbol}`)
    - Isolated After-Hours Exposure: #{origin}/autolaunch/stock/isolated-afters (`GET /api/v1/autolaunch/after-hour-stocks`)
    - Earn: #{origin}/autolaunch/earn (`GET /api/v1/autolaunch/earn/products`)
    - Developer guide and contract ABIs: #{origin}/docs/autolaunch, #{origin}/autolaunch/contracts/abi
    """
  end

  defp covered_calls_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Covered calls on Base

    List a Base stock token you own as a weekly covered call, buy a call, post a standing USDC bid, or sell straight into a bid. The contract is `CoveredCallsV2` on Base (`8453`). Covered calls are available to eligible people outside the US.

    ## Rules

    - Collateral: the seller locks the stock token itself, such as `AMZNc`, in the contract. Each call is covered one for one, and exercise delivers that stock to the buyer.
    - Money: premiums, bids and strike payments are USDC (6 decimals).
    - Expiries: Fridays at 21:00 UTC. A quote offers the next four. Fridays when the US stock market is shut or closes early are left out.
    - Exercise: the buyer exercises with their own transaction within 24 hours after expiry, paying the strike in USDC for the stock. Nothing exercises automatically. An unexercised call expires and the seller claims the stock back. Strike payments wait in the contract until the seller collects them.
    - Standing bids: a buyer escrows the full USDC premium as a bid. A holder sells into it (`sell_to_bid`), which locks their stock and pays them the premium less the fee.
    - Fee: 1% of each premium goes to REGENT stakers when a call changes hands. Listing, bidding and cancelling an unfilled order cost only gas.
    - Custody: every approval, listing, bid, fill, exercise, cancel and claim is signed by the owner's wallet. The prepare tool returns unsigned ERC-8021 steps.

    ## Agent and API access

    | Action | HTTP route | Hosted MCP (`/mcp/autolaunch`) | WebMCP | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- | --- |
    | Read the order book | `GET /api/v1/autolaunch/covered-calls/{symbol}` | `covered_call_book` | `autolaunch_covered_call_listings` | `covered-calls book <symbol>` |
    | Quote a strike and premium | `POST /api/v1/autolaunch/covered-calls/{symbol}/quote` | `covered_call_quote` | `autolaunch_covered_call_quote` | `covered-calls quote <symbol>` |
    | Read wallet positions (paired agent) | `GET /api/agent/v1/autolaunch/covered-calls/{symbol}/positions` | `covered_call_positions` | `autolaunch_my_covered_calls` | `covered-calls positions <symbol>` |
    | Prepare unsigned steps (paired agent) | `POST /api/agent/v1/autolaunch/covered-calls/{symbol}/steps` | `prepare_covered_call` | `autolaunch_covered_call_prepare` | `covered-calls prepare <symbol>` |

    Input schemas for each tool: #{origin}/docs/autolaunch/agents. Live order book changes also arrive on `GET #{origin}/api/v1/autolaunch/stream?topics=covered_calls`.
    """
  end

  defp isolated_afters_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Isolated After-Hours Exposure on Base

    Status: version 1 ran on Base and worked. No further series will open on version 1, and version 2 of the contract is being built. Existing series stay readable, and their tokens redeem under each series' published terms.

    A series splits a Base stock token for a fixed term into two tokens. Version 1 used Amazon (`AMZNc`).

    - After-hours carries the stock's moves while the market is closed, from each 16:00 close to the next 09:30 open (New York time).
    - Market-hours carries its moves while the market is open, from each 09:30 open to the 16:00 close.

    ## How a series works

    - Prices: each open and close is the latest value of the Coinbase stock's Chainlink feed on Base at 09:30 or 16:00 New York time. These are scheduled feed values, not the exchange's official opening and closing prices.
    - Backing: both tokens start at half the stock price. While the series runs, one of each token redeems for one stock token held by the series contract.
    - Loss: if a price takes either token's value to zero or below, the series ends at that price and the other token receives all the stock. A series also ends early if a price cannot be recorded within seven days of its time.
    - Trading: each token trades against USDC in its own Aerodrome pool on Base.
    - Custody: every mint, swap and redemption is prepared unsigned and signed by the owner's wallet.
    - Eligibility: available to eligible people outside the US.

    ## Agent and API access

    | Action | HTTP route | Hosted MCP and WebMCP tool | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- |
    | List series | `GET /api/v1/autolaunch/after-hour-stocks` | `autolaunch_after_hour_stocks_list` | `after-hours list` |
    | Read one series | `GET /api/v1/autolaunch/after-hour-stocks/{series}` | `autolaunch_after_hour_stocks_series` | `after-hours series <series>` |
    | Read wallet holdings (paired agent) | `GET /api/agent/v1/autolaunch/after-hour-stocks/{series}/holdings` | `autolaunch_my_after_hour_stocks` | `after-hours positions <series>` |
    | Prepare unsigned steps (paired agent) | `POST /api/agent/v1/autolaunch/after-hour-stocks/{series}/steps` | `autolaunch_after_hour_stocks_prepare` | `after-hours prepare <series>` |

    Input schemas for each tool: #{origin}/docs/autolaunch/agents.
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
                %Date{} = d -> Date.to_iso8601(d) <> ": "
                %DateTime{} = dt -> Date.to_iso8601(DateTime.to_date(dt)) <> ": "
                _ -> ""
              end

            summary =
              case Map.get(post, :description) do
                text when is_binary(text) and text != "" -> " #{text}"
                _ -> ""
              end

            "- #{date}[#{post.title}](#{origin}/autolaunch/blog/#{post.slug}).#{summary}"
          end)
      end

    """
    # Autolaunch blog

    Writing from Regents Autolaunch on Base (`8453`) and Robinhood Chain (`4663`): how the auctions work, contract releases, and notes on covered calls, Isolated After-Hours Exposure, Earn and Base ↔ Robinhood stock spreads.

    ## Posts

    #{posts}

    ## More reading

    - Regents Labs articles: #{origin}/articles (feed: #{origin}/articles/feed.xml)
    - Autolaunch changelog: #{origin}/autolaunch/changelog
    - Autolaunch RSS: #{origin}/autolaunch/feed.xml
    - Autolaunch JSON Feed: #{origin}/api/v1/autolaunch/feed.json
    - Live SSE stream: `GET #{origin}/api/v1/autolaunch/stream`
    - Developer guide: #{origin}/docs/autolaunch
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
    # REGENT and Autolaunch

    `$REGENT` (`0x6f89bcA4eA5931EdFCB09786267b251DeE752b07` on Base) is the shared token across Regents Labs products.

    - Revstake quote asset: every Revstake auction on Base is priced in REGENT and locks REGENT liquidity in Uniswap v4.
    - Fee routing: Autolaunch routes 1% of Revstake swap volume, 1% of Base Memestock stock swap volume (converted to USDC) and 2% of token staking splitter inflows toward REGENT staking (`0xb027Dc261636E30Cbc0fE25b2F8e1ed273354AB5` on Base). Covered calls add 1% of each premium.
    - Stake REGENT: #{origin}/stake
    - Convert accumulated fees: #{origin}/autolaunch/convert
    - How Autolaunch works: #{origin}/autolaunch/how-it-works
    """
  end

  defp convert_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Convert Autolaunch fees

    Settle and convert the fees Autolaunch collects for its stakers.

    - Memestock fee conversion: anyone can settle token-staker and creator fees from a graduated token's page. Authorized executors convert the protocol's stock fees into USDC for `$REGENT` stakers on Base, with a minimum output of 95% of the stock's Chainlink price.
    - Page: #{origin}/autolaunch/convert
    - REGENT staking: #{origin}/stake
    - Developer guide: #{origin}/docs/autolaunch
    """
  end

  defp trade_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Trade on Base and Robinhood Chain

    Compare live swap quotes on Base (`8453`) and Robinhood Chain (`4663`), and compare the price of the same stock on both chains.

    ## Venues

    - Base: one Multicall3 read quotes Uniswap V3 (0.01%, 0.05%, 0.30% and 1.00% pools), Aerodrome Slipstream concentrated liquidity (tick spacings 1, 10, 50, 100 and 200), the Slipstream MetaDEX and Slipstream V3 stock pools, and Aerodrome V2 volatile and stable pools. Every venue that answers is ranked by exact output.
    - Robinhood Chain: direct `USDG ↔ stock` swaps and two-hop `stock → USDG → stock` rotations, around the clock, across Robinhood's tokenized US stocks and ETFs. `GET /api/v1/autolaunch/trade/assets?chain=robinhood` lists them.
    - Spreads: the scanner quotes a buy of the same dollar amount of a dual-listed stock on each chain. Positive basis points mean Base is more expensive. Acting on a spread takes two separate swaps, one on each chain, each paid from inventory already on that chain. Autolaunch does not bridge assets between the chains.
    - Execution: a prepared swap is unsigned ERC-20 approval and swap calldata with Regents' ERC-8021 Builder Code appended. The wallet owner signs every step. Requote each leg before preparing it.

    ## Agent and API access

    | Action | HTTP route | Hosted MCP and WebMCP tool | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- |
    | List tradeable assets | `GET /api/v1/autolaunch/trade/assets` | `autolaunch_trade_assets` | `trade assets --chain robinhood` |
    | Quote a swap | `GET /api/v1/autolaunch/trade/quote` | `autolaunch_trade_quote` | `trade quote --chain base --sell USDC --buy NVDAc --amount 100` |
    | Scan Base ↔ Robinhood spreads | `GET /api/v1/autolaunch/trade/spreads` | `autolaunch_trade_spreads` | `trade spreads --symbols NVDA,AAPL --amount 100` |
    | Plan a strategy | `GET /api/v1/autolaunch/strategies/plan` | `autolaunch_strategy_plan` | `strategies plan --goal best_stock_execution --symbol NVDA --amount 100` |
    | Prepare unsigned swap steps (paired agent) | `POST /api/agent/v1/autolaunch/trade/steps` | `autolaunch_trade_prepare` | `trade prepare --chain base --sell USDC --buy NVDAc --amount 100` |

    Input schemas for each tool: #{origin}/docs/autolaunch/agents. Spread changes stream on `GET #{origin}/api/v1/autolaunch/stream?topics=spreads`, and the recurring spread watch playbook is at #{origin}/autolaunch/automations/cross-chain-stock-spread-watch.md.
    """
  end

  defp earn_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Earn on Base and Robinhood Chain

    Compare lending and vault rates side by side, then deposit or withdraw from your own wallet. Autolaunch charges no fee on Earn deposits or withdrawals and never holds custody.

    ## Protocols

    - Base (`8453`): Aave V3 (USDC, WETH, EURC, cbBTC), Morpho ERC-4626 vaults curated by Gauntlet, Steakhouse, Clearstar and Moonwell, Spark Savings `sUSDC`, and Compound III (Comet) USDC.
    - Robinhood Chain (`4663`): Morpho ERC-4626 USDG vaults (Steakhouse, Yearn and Galaxy).

    Rates, supplied totals, withdrawable liquidity and supply caps are read from the chain at the latest block on every request, so read them live rather than from this page. Prepared transactions are unsigned and carry Regents' ERC-8021 Builder Code.

    ## Agent and API access

    | Action | HTTP route | Hosted MCP (`/mcp/autolaunch`) | WebMCP | CLI (`regents autolaunch`) |
    | --- | --- | --- | --- | --- |
    | List and rank products | `GET /api/v1/autolaunch/earn/products` | `earn_products` | `autolaunch_earn_products` | `earn list` |
    | Preview a deposit or withdrawal (paired agent) | `POST /api/agent/v1/autolaunch/earn/quote` | `earn_quote` | `autolaunch_earn_quote` | `earn quote` |
    | Read wallet balances (paired agent) | `GET /api/agent/v1/autolaunch/earn/positions` | `earn_positions` | `autolaunch_earn_positions` | `earn positions` |
    | Prepare unsigned steps (paired agent) | `POST /api/agent/v1/autolaunch/earn/steps` | `prepare_earn` | `autolaunch_earn_prepare` | `earn prepare` |

    Input schemas for each tool: #{origin}/docs/autolaunch/agents. Yield leader changes stream on `GET #{origin}/api/v1/autolaunch/stream?topics=earn`.
    """
  end

  defp auctions_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch auctions

    Live, ended and graduated Uniswap Continuous Clearing Auctions (CCA): Revstake on Base, priced in REGENT, and Memestock on Base and Robinhood Chain, priced in an admitted tokenized stock.

    ## Rules

    - One clearing price per block. Every bid above it pays that price, not its own limit.
    - An auction that misses its minimum raise refunds every bid in full from the Uniswap auction contract.
    - A graduated auction seeds Uniswap v4 liquidity that is locked for good. Its trading fees go to token stakers.

    ## Agent and API access

    - List auctions: `GET #{origin}/api/v1/autolaunch/auctions`, filtered by `state`, `chain`, `kind`, `sort`, `q`, `x`, `ens`, `github` and `limit`; pass `pagination.next_cursor` back as `after` for the next page.
    - One auction and its treasury report: `GET #{origin}/api/v1/autolaunch/auctions/{id}`
    - Counts by chain and kind: `GET #{origin}/api/v1/autolaunch/auction-counts`
    - Bid estimate (Base auctions): `POST #{origin}/api/v1/autolaunch/auctions/{id}/bid-quote`
    - Hosted MCP and WebMCP tools: `autolaunch_auctions`, `autolaunch_auction`, `autolaunch_auction_counts`, `autolaunch_bid_quote`
    - CLI: `regents autolaunch auctions list --json`
    - Feeds: `GET #{origin}/api/v1/autolaunch/stream?topics=auctions`, #{origin}/autolaunch/feed.xml, #{origin}/api/v1/autolaunch/feed.json
    - Rules in full: #{origin}/autolaunch/how-it-works
    """
  end

  defp tokens_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch tokens

    Tokens whose auctions graduated: Revstake on Base and Memestock on Base and Robinhood Chain. Each has a Uniswap v4 pool with locked liquidity, fixed hook fees and a staking contract.

    ## After graduation

    - Trade on each token's page through the Uniswap v4 Universal Router and Permit2, or stake the token to earn its trading fees, locked liquidity fees and, for Revstake, the revenue its launcher sends.
    - Locked liquidity can only collect trading fees. Anyone can settle those fees into the staking pot from the token's page.
    - Revstake pools charge a 3.0% hook fee (2.0% to stakers, 1.0% to Regent) plus the 0.30% LP fee. Memestock pools charge 4.3% of stock volume (3.0% to stakers, 1.0% to Regent, 0.3% to the creator) plus the 0.30% LP fee. Each staking splitter keeps 2% for Regent and pays 98% to stakers.

    ## Agent and API access

    - List tokens: `GET #{origin}/api/v1/autolaunch/tokens`, filtered by `chain`, `kind`, `q`, `x`, `ens`, `github` and `limit`; pass `pagination.next_cursor` back as `after` for the next page.
    - One token and its revenue history: `GET #{origin}/api/v1/autolaunch/tokens/{id}`
    - Prepare Base swap steps (paired agent): `POST #{origin}/api/agent/v1/autolaunch/tokens/{token_id}/swap/steps` (`prepare_swap`)
    - Prepare a Revstake revenue payment (paired agent): `POST #{origin}/api/agent/v1/autolaunch/tokens/{token_id}/payment/steps` (`prepare_payment`)
    - Hosted MCP and WebMCP tools: `autolaunch_tokens`, `autolaunch_token`
    - CLI: `regents autolaunch tokens list --json`, `regents autolaunch token <id> --json`
    - Fees and splits in full: #{origin}/autolaunch/how-it-works
    """
  end

  defp stocks_markdown do
    origin = RegentsWeb.Endpoint.url()

    """
    # Autolaunch stocks

    A directory of tokenized US stocks and ETFs on Base (`8453`) and Robinhood Chain (`4663`). Each entry names its issuer, contract address, Chainlink price feed, dated DEX pool observations, its sibling on the other chain, and what Autolaunch supports for it: spot trading, Memestock launches and covered calls.

    ## Availability

    - `available`: admitted for Memestock launches and spot trading.
    - `soon`: the stock token, pool and price feed are identified, and route admission is pending. Base stocks with a verified pool already trade on #{origin}/autolaunch/trade.
    - `feed_required`: the token and pool are verified, but launches wait for a verified Chainlink feed on the same chain.

    ## Agent and API access

    - Directory: `GET #{origin}/api/v1/autolaunch/stocks`, filtered by `chain`, `availability` and `q`. With neither `limit` nor `cursor` it returns the whole directory. Send `limit` (1 to 100) or a `cursor` from `pagination.next_cursor` to read it a page at a time.
    - One stock by symbol, such as `NVDAc`, `NVDA` or `AMZNc`: `GET #{origin}/api/v1/autolaunch/stocks/{symbol}`
    - Hosted MCP and WebMCP tools: `autolaunch_stocks`, `autolaunch_stock`
    - CLI: `regents autolaunch stocks list --json`, `regents autolaunch stocks show NVDAc --json`
    - Related reads: `GET #{origin}/api/v1/autolaunch/trade/spreads`, `GET #{origin}/api/v1/autolaunch/covered-calls/{symbol}`, `GET #{origin}/api/v1/autolaunch/after-hour-stocks`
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

  @doc """
  The developer guide in `docs.md`, filled in and with its section markers, the
  one source `/docs/autolaunch`, `/docs/autolaunch/agents` and
  `/docs/autolaunch/reference` read their sections from.
  """
  def docs_source, do: interpolate_agent_doc(@sources["docs"])

  @doc "The whole developer guide as Markdown, without its section markers."
  def docs_markdown, do: markdown("docs")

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
       Autolaunch's own Hosted MCP server is `POST #{origin}/mcp/autolaunch` (Streamable HTTP, server card `#{origin}/mcp/autolaunch/server-card`). It carries every Autolaunch tool plus the Regents identity and pairing tools. The unified Regents server at `POST #{origin}/mcp` (server card `#{origin}/mcp/server-card`) carries the same tools alongside the other Regents products.

       #### Quick setup (Claude Code, Codex, `.mcp.json`, and `regents-cli`)

       ```bash
       # Claude Code
       claude mcp add --transport http autolaunch #{origin}/mcp/autolaunch

       # Codex CLI
       codex mcp add autolaunch --url #{origin}/mcp/autolaunch

       # Pair your CLI signer once, with a one-time code from #{origin}/account/agents
       regents auth login --site regents
       regents protocol agents pair --json < ~/pair.json

       # Or run a local stdio server that signs each call to the unified #{origin}/mcp with your paired SIWA key
       regents mcp --site regents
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
       **Authentication:** `POST #{origin}/mcp/autolaunch` and `POST #{origin}/mcp` accept either a paired agent's SIWA request signature or a connected app's OAuth 2.1 Bearer token, so Claude and other MCP clients can connect with OAuth 2.1 and no local signer. Signed REST calls under `/api/agent/v1/autolaunch/*` need a SIWA signature on every request; `regents-cli` adds it.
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

         Weekly covered calls on Base stock tokens (`CoveredCallsV2`): Friday 21:00 UTC expiries, a 24-hour exercise window and a 1% premium fee to REGENT stakers. Rules: `/autolaunch/stock/covered-call`. `prepare_covered_call` returns unsigned ERC-8021 steps for the owner's wallet to sign. Amounts are integers: stock in raw units, prices in micro-USDC per whole token, `expiry` in Unix seconds.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `covered_call_book` | `autolaunch_covered_call_listings` | `GET /api/v1/autolaunch/covered-calls/{symbol}` | `covered-calls book <symbol>` | `{"symbol": "AMZNc"}` |
         | `covered_call_quote` | `autolaunch_covered_call_quote` | `POST /api/v1/autolaunch/covered-calls/{symbol}/quote` | `covered-calls quote <symbol>` | `{"symbol": "AMZNc", "expiry": <one of the next four Friday 21:00 UTC expiries>, "amount"?: int, "strike_per_token"?: int, "premium_per_token"?: int}` |
         | `covered_call_positions` | `autolaunch_my_covered_calls` | `GET /api/agent/v1/autolaunch/covered-calls/{symbol}/positions` | `covered-calls positions <symbol>` | `{"symbol": "AMZNc"}` |
         | `prepare_covered_call` | `autolaunch_covered_call_prepare` | `POST /api/agent/v1/autolaunch/covered-calls/{symbol}/steps` | `covered-calls prepare <symbol>` | `{"symbol": "AMZNc", "kind": "list"\\|"fill"\\|"cancel"\\|"exercise"\\|"claim"\\|"collect_strike"\\|"bid"\\|"raise_bid"\\|"cancel_bid"\\|"refund_bid"\\|"sell_to_bid", "listing_id"?: int, "bid_id"?: int, "amount"?: int, "strike_per_token"?: int, "premium_per_token"?: int, "expiry"?: int, "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{exposure}}",
       docs_optional_section(
         Regents.Autolaunch.Exposure.Deployment.enabled?(),
         """
         ### Isolated After-Hours Exposure

         Version 1 series on Base split a stock token into After-hours (16:00 close to 09:30 open, New York time) and Market-hours tokens priced from Chainlink. No further series will open on version 1 while version 2 is built; existing series stay readable and redeemable. Rules: `/autolaunch/stock/isolated-afters`. Prepare returns unsigned ERC-8021 steps for the owner's wallet to sign.

         | Hosted MCP and WebMCP tool | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- |
         | `autolaunch_after_hour_stocks_list` | `GET /api/v1/autolaunch/after-hour-stocks` | `after-hours list` | `{}` |
         | `autolaunch_after_hour_stocks_series` | `GET /api/v1/autolaunch/after-hour-stocks/{series}` | `after-hours series <series>` | `{"series": "0x..."}` |
         | `autolaunch_my_after_hour_stocks` | `GET /api/agent/v1/autolaunch/after-hour-stocks/{series}/holdings` | `after-hours positions <series>` | `{"series": "0x..."}` |
         | `autolaunch_after_hour_stocks_prepare` | `POST /api/agent/v1/autolaunch/after-hour-stocks/{series}/steps` | `after-hours prepare <series>` | `{"series": "0x...", "kind": "buy"\\|"sell"\\|"mint"\\|"redeem"\\|"update"\\|"end", "leg"?: "overnight"\\|"session", "amount"?: int, "overnight"?: int, "session"?: int, "signer"?: "0x..."}` |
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
         | `earn_quote` | `autolaunch_earn_quote` | `POST /api/agent/v1/autolaunch/earn/quote` | `earn quote` | `{"product": "morpho-gauntlet-usdc", "kind": "deposit"\\|"withdraw", "amount"?: "100000000", "everything"?: true, "signer"?: "0x..."}` |
         | `earn_positions` | `autolaunch_earn_positions` | `GET /api/agent/v1/autolaunch/earn/positions` | `earn positions` | `{}` |
         | `prepare_earn` | `autolaunch_earn_prepare` | `POST /api/agent/v1/autolaunch/earn/steps` | `earn prepare` | `{"product": "morpho-gauntlet-usdc", "kind": "deposit"\\|"withdraw", "amount"?: "100000000", "everything"?: true, "signer"?: "0x..."}` |
         """
         |> String.trim()
       )},
      {"{{trade}}",
       docs_optional_section(
         Regents.Autolaunch.Trade.Catalog.enabled?(),
         """
         ### Trade

         Live Base quotes across Uniswap V3, Aerodrome Slipstream (including the MetaDEX and V3 stock pools) and Aerodrome V2, 24/7 stock routes on Robinhood Chain, and equal-notional Base ↔ Robinhood spreads. Acting on a spread takes two separate single-chain swaps; Autolaunch does not bridge. Rules: `/autolaunch/trade`. `autolaunch_trade_prepare` returns unsigned ERC-8021 steps for the owner's wallet to sign.

         | Hosted MCP (`/mcp/autolaunch`) | WebMCP | HTTP Route | CLI (`regents autolaunch`) | Input JSON Schema |
         | --- | --- | --- | --- | --- |
         | `autolaunch_trade_assets` | `autolaunch_trade_assets` | `GET /api/v1/autolaunch/trade/assets` | `trade assets` | `{"chain"?: "all"\\|"base"\\|"robinhood"}` |
         | `autolaunch_trade_quote` | `autolaunch_trade_quote` | `GET /api/v1/autolaunch/trade/quote` | `trade quote` | `{"chain": "base"\\|"robinhood", "sell": "USDC", "buy": "NVDAc", "amount": "100", "slippage_bps"?: 50}` |
         | `autolaunch_trade_spreads` | `autolaunch_trade_spreads` | `GET /api/v1/autolaunch/trade/spreads` | `trade spreads` | `{"symbols"?: "NVDA,AAPL", "amount"?: "100"}` |
         | `autolaunch_strategy_plan` | `autolaunch_strategy_plan` | `GET /api/v1/autolaunch/strategies/plan` | `strategies plan` | `{"goal": "optimize_yield"\\|"best_stock_execution"\\|"treasury_park"\\|"stock_rotate", "amount": "100", "symbol"?: "NVDA", "chain"?: "base"\\|"robinhood", "asset"?: "USDC"}` |
         | `autolaunch_trade_prepare` | `autolaunch_trade_prepare` | `POST /api/agent/v1/autolaunch/trade/steps` | `trade prepare` | `{"chain": "base"\\|"robinhood", "sell": "USDC", "buy": "NVDAc", "amount": "100", "slippage_bps"?: 50, "signer"?: "0x..."}` |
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
    | `autolaunch_auction_counts` / `autolaunch_bid_quote` | `autolaunch_auction_counts` / `autolaunch_bid_quote` | Public / Paired | Count live and graduated auctions, or estimate a Base bid without placing it. |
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
    | `autolaunch_after_hour_stocks_list` / `autolaunch_after_hour_stocks_series` | `autolaunch_after_hour_stocks_list` / `autolaunch_after_hour_stocks_series` | Public / Paired | Read Base Isolated After-Hours series (version 1; no new series while version 2 is built). |
    | `autolaunch_my_after_hour_stocks` / `autolaunch_after_hour_stocks_prepare` | `autolaunch_my_after_hour_stocks` / `autolaunch_after_hour_stocks_prepare` | Paired agent | Read owner After-Hours holdings and prepare unsigned redeem, swap or mint steps. |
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
