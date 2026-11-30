defmodule Regents.Patchbay.Reviews402Test do
  use ExUnit.Case, async: false

  alias Regents.Patchbay.Commerce.Catalog
  alias Regents.Patchbay.Commerce.Reviews402
  alias Regents.Patchbay.Commerce.Reviews402Store
  alias Regents.Patchbay.TelemetryBoard

  setup do
    Reviews402Store.clear()
    on_exit(fn -> Reviews402Store.clear() end)
    :ok
  end

  test "normalize_rating and normalize_recent_review parse 402reviews payloads cleanly" do
    raw = %{
      "rank" => 1,
      "tier" => "ranked",
      "domain" => "netintel.dev",
      "verdict" => "use",
      "stars" => 5,
      "works_for_task" => 0.74,
      "satisfied" => 1,
      "confidence" => "low",
      "buyers" => 3,
      "reviews" => 5,
      "price_usd" => 0.003,
      "typical_latency_ms" => 5734,
      "notes" => ["Cheapest of the two scrapers with matching title and body."]
    }

    assert {:ok, rating} = Reviews402.normalize_rating(raw)
    assert rating["domain"] == "netintel.dev"
    assert rating["verdict"] == "use"
    assert rating["stars"] == 5.0
    assert rating["reviews"] == 5
    assert rating["buyers"] == 3
    assert rating["review_url"] == "https://402reviews.xyz/s/netintel.dev"

    assert :skip = Reviews402.normalize_rating(%{"domain" => "empty.dev", "reviews" => 0})

    recent_raw = %{
      "domain" => "api.financialdatasets.ai",
      "endpoint" => "/filings",
      "task" => "financial-data",
      "satisfaction" => "worked",
      "note" => "Accurate filing list with working SEC links. Paid $0.02 via x402.",
      "created_at" => "2026-11-25T10:00:00Z"
    }

    assert {:ok, recent} = Reviews402.normalize_recent_review(recent_raw)
    assert recent["domain"] == "api.financialdatasets.ai"
    assert recent["task"] == "financial-data"
  end

  test "Reviews402Store enriches curated Catalog services and promotes top-rated x402 APIs" do
    {:ok, exa_rating} =
      Reviews402.normalize_rating(%{
        "domain" => "api.exa.ai",
        "verdict" => "unknown",
        "stars" => 4.1,
        "reviews" => 3,
        "buyers" => 2,
        "works_for_task" => 0.66,
        "notes" => ["Solid search recall."]
      })

    {:ok, netintel_rating} =
      Reviews402.normalize_rating(%{
        "rank" => 1,
        "domain" => "netintel.dev",
        "verdict" => "use",
        "stars" => 5.0,
        "reviews" => 5,
        "buyers" => 3,
        "works_for_task" => 0.74,
        "price_usd" => 0.003,
        "notes" => ["Clean markdown extraction."]
      })

    {:ok, _snap} =
      Reviews402Store.put_snapshot(%{
        by_domain: %{
          "api.exa.ai" => exa_rating,
          "exa.ai" => exa_rating,
          "netintel.dev" => netintel_rating
        },
        top: [netintel_rating],
        recent: [],
        total_reviews: 172,
        total_apis: 97,
        ranked_apis: 5
      })

    # Curated Exa gets enriched with live 402reviews buyer rating
    exa = Catalog.get("exa.ai")
    assert exa["review_402"]["stars"] == 4.1
    assert exa["review_402"]["reviews"] == 3

    # Top-rated netintel.dev gets promoted into live Catalog
    rated = Catalog.filter(%{"sort" => "rated", "source" => "402reviews.xyz"})
    assert hd(rated)["domain"] == "netintel.dev"
    assert hd(rated)["review_402"]["verdict"] == "use"

    # TelemetryBoard exposes reviews_402 KPIs and leaderboard
    board = TelemetryBoard.snapshot()
    assert board.kpis.reviews_402_total == 172
    assert board.kpis.reviews_402_apis == 97
    assert hd(board.leaderboards.reviews_402)["domain"] == "netintel.dev"
  end
end
