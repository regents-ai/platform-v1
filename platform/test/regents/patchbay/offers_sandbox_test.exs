defmodule RegentsWeb.Patchbay.OffersSandboxTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Phoenix.LiveView.Socket
  alias Regents.Patchbay.Offers
  alias Regents.Patchbay.Offers.Receipt
  alias RegentsWeb.Patchbay.OffersLive

  @draft %{
    "advertiser" => "0x1111111111111111111111111111111111111111",
    "title" => "Documentation search",
    "body" => "Search API documentation for $0.004 USDC.",
    "link" => "https://example.com/search",
    "audience" => "sites",
    "sites" => "api.github.com, github.com",
    "tags" => "Search, api, search"
  }

  test "preview uses sealed targeting and a receipt scoped to the sandbox" do
    draft = OffersLive.evaluate_sandbox(@draft)

    assert draft.safe?
    assert Offers.hash(draft.manifest_json) == draft.campaign_id
    manifest = Jason.decode!(draft.manifest_json)
    assert manifest["sites"] == ["github.com"]
    assert manifest["targeting"]["tags"] == ["api", "search"]

    entry = Jason.decode!(draft.json_preview)
    assert entry["receipt"] == draft.receipt
    assert Receipt.verify_delivery(entry, draft.receipt) == :ok
    assert Receipt.verify_delivery(%{entry | "surface" => "mcp"}, draft.receipt) != :ok

    html = render_component(&OffersLive.sandbox_preview/1, sandbox: draft)
    assert html =~ draft.campaign_id
    assert html =~ "Ready to preview"
    assert html =~ ~s(href="https://example.com/search")
    assert draft.markdown_preview =~ @draft["title"]
  end

  test "a form change blocks the active link and renders violations in either market mode" do
    unsafe = %{@draft | "link" => "javascript:alert(1)"}

    for enabled? <- [false, true] do
      socket = %Socket{assigns: %{__changed__: %{}, enabled?: enabled?}}

      assert {:noreply, next} =
               OffersLive.handle_event("sandbox_change", %{"sandbox" => unsafe}, socket)

      refute next.assigns.sandbox.safe?

      html = render_component(&OffersLive.sandbox_preview/1, sandbox: next.assigns.sandbox)
      assert html =~ "Check your draft"
      refute html =~ ~s(href="javascript:)
      refute html =~ ~s(id="sandbox-html-preview")

      assert {:noreply, fixed} =
               OffersLive.handle_event("sandbox_change", %{"sandbox" => @draft}, next)

      assert fixed.assigns.sandbox.safe?
    end
  end
end
