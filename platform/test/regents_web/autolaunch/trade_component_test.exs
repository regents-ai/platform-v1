defmodule RegentsWeb.Autolaunch.TradeComponentTest do
  use ExUnit.Case, async: true

  alias Phoenix.LiveView.Socket
  alias RegentChain.Presses
  alias RegentsWeb.Autolaunch.TradeComponent

  for {step, failed} <- [
        {"usdg_approval", "The USDG approval reverted."},
        {"swap_hop_2", "The second swap reverted."}
      ] do
    test "a reverted #{step} after the stock sale requires a fresh USDG quote" do
      hash = "0x" <> String.duplicate("1", 64)

      steps =
        Enum.map(~w(token_approval swap_hop_1 usdg_approval swap_hop_2), fn step ->
          %{step: step, kind: "transaction"}
        end)

      review = %{id: "stock-rotation", steps: steps}
      presses = Presses.remember(Presses.new(), review)

      {:ok, _, presses} =
        Presses.sent(presses, %{
          "review_id" => review.id,
          "step" => unquote(step),
          "transaction_hash" => hash
        })

      socket =
        Phoenix.Component.assign(%Socket{},
          id: "trade-wallet-panel",
          review: review,
          reviewed: %{quote: %{buy: %{symbol: "TSLA"}}},
          landed: MapSet.new(["token_approval", "swap_hop_1"]),
          openings: 1,
          presses: presses
        )

      assert {:noreply, recovered} =
               TradeComponent.handle_async({:onchain_step, hash}, {:ok, {:ok, :reverted}}, socket)

      assert is_nil(recovered.assigns.review)
      assert is_nil(recovered.assigns.reviewed)
      assert recovered.assigns.notice =~ "The first swap settled into USDG."
      assert recovered.assigns.notice =~ unquote(failed)
      assert recovered.assigns.notice =~ "fresh USDG → TSLA quote"
      assert [%{outcome: :reverted}] = Presses.shown(recovered.assigns.presses)
      assert {:noreply, ^recovered} = TradeComponent.handle_event("close_review", %{}, recovered)
      assert {:noreply, ^recovered} = TradeComponent.handle_event("review", %{}, recovered)
    end
  end
end
