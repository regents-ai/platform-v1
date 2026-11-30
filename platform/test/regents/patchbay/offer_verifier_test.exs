defmodule Regents.Patchbay.Offers.VerifierTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Regents.Patchbay.Offers
  alias Regents.Patchbay.Offers.{Campaign, Verifier}
  alias RegentsWeb.Components.PaidOfferBanner

  @wallet "0x1111111111111111111111111111111111111111"
  @campaign %{
    advertiser: @wallet,
    title: "Search API",
    body: "Search the public catalog.",
    link: "https://example.com/api?q=service#example",
    audience: :all,
    sites: [],
    group: nil,
    notes: "",
    tags: ["search"],
    kinds: [],
    requires: [:paired],
    excluded_wallets: [@wallet],
    daily_limit: 1,
    review: :approved
  }

  test "verifies the bytes from Campaign.manifest and detects a whitespace-only edit" do
    raw = Campaign.manifest(@campaign)
    expected = "0x" <> Base.encode16(ExKeccak.hash_256(raw), case: :lower)

    assert {:ok,
            %{valid: true, computed_campaign_id: ^expected, matches_expected: true, errors: []}} =
             Verifier.verify_manifest(raw, expected)

    assert {:ok, %{valid: false, computed_campaign_id: changed, matches_expected: false}} =
             Verifier.verify_manifest(raw <> "\n", expected)

    refute expected == changed

    assert {:ok, %{valid: true, matches_expected: nil, parsed: fields}} =
             Verifier.verify_manifest(raw)

    assert fields == Jason.decode!(raw)
  end

  test "malformed JSON, duplicate keys, wrong types and nil input produce errors" do
    for raw <- [<<255>>, "{", "null", "[]", "1e999", ~s({"a":1,"a":2})] do
      assert {:ok, %{valid: false, parsed: nil, errors: [_ | _], computed_campaign_id: hash}} =
               Verifier.verify_manifest(raw)

      assert hash == Offers.hash(raw)
    end

    assert {:error, "manifest_json must be a string."} = Verifier.verify_manifest(nil)

    for {field, value} <- [
          {"title", "a"},
          {"title", String.duplicate("a", 61)},
          {"body", ["wrong type"]},
          {"body", String.duplicate("a", 201)},
          {"advertiser", String.upcase(@wallet)},
          {"audience", 3},
          {"targeting", %{"daily_limit" => "2"}},
          {"targeting", %{"requires" => ["unknown"]}}
        ] do
      refute verify_changes(%{field => value}).valid
    end
  end

  test "audience sites and groups agree with the accepted campaign" do
    assert verify_changes(%{"audience" => "sites", "sites" => ["example.com"]}).valid
    assert verify_changes(%{"audience" => "group", "group" => "browser"}).valid

    for changes <- [
          %{"audience" => "sites", "sites" => []},
          %{"audience" => "sites", "sites" => [17]},
          %{"audience" => "sites", "sites" => ["https://example.com/path"]},
          %{"audience" => "group", "group" => "imaginary"},
          %{"audience" => "all", "group" => "browser"},
          %{"audience" => "group", "group" => "browser", "sites" => ["example.com"]}
        ] do
      refute verify_changes(changes).valid
    end
  end

  test "only public HTTPS links validate" do
    for link <- [
          "data:text/html,hello",
          "javascript:alert(1)",
          "http://example.com",
          "https://example.com@localhost",
          "https://app.localhost/",
          "https://router.home.arpa",
          "https://[::1]/",
          "https://127.1",
          "https://0x7f.0.0.1/",
          "https://10.9.8.7/",
          "https://172.31.255.255/",
          "https://192.168.1.8/",
          "https://169.254.169.254/",
          "https://168.63.129.16/",
          "https://metadata.google.internal/",
          "https://example.com:65536/"
        ] do
      refute verify_changes(%{"link" => link}).valid, link
    end

    assert verify_changes(%{"link" => "https://8.8.8.8:443/"}).valid
  end

  test "eligibility reports the first failed stage and preserves the serving policy's reason" do
    placement = %{
      placement_id: 1,
      policy_hash: Offers.policy_hash(),
      source_origin: "example.com"
    }

    accepted = %{wallet: @wallet, verdict: :accepted}
    terms = %{rules: [accepted], pools: %{}, site_kinds: %{}}
    context = %{placement: placement, terms: terms, task: %{tags: ["search"], kind: :discussion}}
    reader = %{evidence: [:paired], wallet: nil}

    assert %{eligible?: true, reason: nil, checks: %{placement: :ok, reader: :ok}} =
             Verifier.simulate_eligibility(@campaign, context, reader)

    for {reason, campaign, ctx} <- [
          {:other_policy, @campaign, put_in(context.placement.policy_hash, "other")},
          {:unknown_site, @campaign, put_in(context.placement.source_origin, nil)},
          {:not_on_site, %{@campaign | audience: :sites, sites: ["elsewhere.com"]}, context},
          {:blocked, @campaign,
           put_in(context.terms.rules, [accepted, %{accepted | verdict: :blocked}])},
          {:not_accepted, @campaign, put_in(context.terms.rules, [])},
          {:not_in_pool, @campaign,
           put_in(context.terms.pools, %{1 => [%{tags: ["other"], members: []}]})},
          {:pulled, %{@campaign | review: :pulled}, context},
          {:not_approved, %{@campaign | review: :waiting}, context}
        ] do
      assert %{
               eligible?: false,
               stage: :placement,
               reason: ^reason,
               checks: %{reader: :unchecked}
             } =
               Verifier.simulate_eligibility(campaign, ctx, %{reader | evidence: []})
    end

    for {reason, ctx, who} <- [
          {:not_for_task, put_in(context.task.tags, []), reader},
          {:missing_evidence, context, %{reader | evidence: []}},
          {:excluded, context, %{reader | wallet: @wallet}}
        ] do
      assert %{eligible?: false, stage: :reader, reason: ^reason, checks: %{placement: :ok}} =
               Verifier.simulate_eligibility(@campaign, ctx, who)
    end
  end

  test "banner discloses payment, escapes text, filters both links and renders nothing when empty" do
    render = fn offers ->
      render_component(&PaidOfferBanner.paid_offer_banner/1,
        offers: offers,
        id: "paid-test",
        class: "test"
      )
    end

    manifest = "https://example.com/manifest"

    offer = %{
      title: "<script>bad</script>",
      body: "Open <img>",
      link: @campaign.link,
      manifest_url: manifest
    }

    html = render.([offer])

    assert html =~ "Paid offer"
    assert html =~ ~s(rel="sponsored noopener noreferrer")
    assert html =~ ~s(id="paid-test")
    assert html =~ ~s(class="test")
    assert html =~ ~s(href="https://example.com/manifest")
    assert html =~ "&lt;script&gt;"
    assert html =~ "&lt;img&gt;"

    unsafe = render.([%{offer | link: "javascript:alert(1)", manifest_url: "data:text/html,bad"}])
    refute unsafe =~ "href="
    assert unsafe =~ "Paid offer"

    assert String.trim(render.([])) == ""
  end

  defp verify_changes(changes) do
    raw =
      @campaign |> Campaign.manifest() |> Jason.decode!() |> Map.merge(changes) |> Jason.encode!()

    {:ok, result} = Verifier.verify_manifest(raw)
    result
  end
end
