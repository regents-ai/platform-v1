defmodule Regents.Techtree.Factory.PilotPaymentWatch do
  @moduledoc """
  Finds the receipt of a customer-signed pilot invoice. USDC's per-payer nonce
  tells us whether a log search is needed. The existing payment verifier checks
  the transfer and records it for Sean's review. This job only reads the chain.
  """
  use Oban.Worker,
    queue: :default,
    unique: [period: :infinity, states: [:available, :scheduled, :retryable]]

  alias RegentChain.Call
  alias Regents.Account.Actors.System, as: Operator
  alias Regents.Chain.{Abi, Rpc}
  alias Regents.Techtree.Factory
  alias Regents.Techtree.Factory.PilotInvoice

  @span 10_000

  def enqueue(id), do: %{"id" => id} |> new() |> Oban.insert()

  @impl true
  def perform(%Oban.Job{args: %{"id" => id}}) do
    case Factory.get_bridge_order(id, actor: %Operator{}) do
      {:ok, %{paid_at: nil, payment_authorized_at: %DateTime{}} = order} -> observe(order)
      {:ok, _} -> :ok
      {:error, _} -> {:snooze, 60}
    end
  end

  defp observe(order) do
    invoice = PilotInvoice.details(order)
    calldata = Call.encode("authorizationState(address,bytes32)", [invoice.from, invoice.nonce])

    with {:ok, head} <- Rpc.safe_block(),
         {:ok, used?} <- Rpc.call_bool(invoice.usdc, calldata, head) do
      if used?,
        do: find_receipt(order, invoice, head.number),
        else: await_expiry(order, head.timestamp)
    else
      _ -> {:snooze, 60}
    end
  end

  # The wallet may renew a signature. All signatures use the same nonce and
  # expire within 24 hours of authorization. Use the safe chain's clock.
  defp await_expiry(order, timestamp) do
    if timestamp >= DateTime.to_unix(order.payment_authorized_at) + 86_400,
      do: :ok,
      else: {:snooze, 60}
  end

  defp find_receipt(order, invoice, last) do
    first = max(last - @span + 1, 0)
    "0x" <> payer = invoice.from

    topics = [
      Abi.topic0("AuthorizationUsed(address,bytes32)"),
      "0x" <> String.pad_leading(payer, 64, "0"),
      invoice.nonce
    ]

    case Rpc.logs(invoice.usdc, topics, first, last, []) do
      {:ok, [%{"transactionHash" => hash}]} ->
        case Factory.confirm_pilot_payment(order.id, hash, actor: %Operator{}) do
          {:ok, _} -> :ok
          {:error, _} -> {:snooze, 60}
        end

      {:ok, []} ->
        earlier(order, invoice, first)

      _ ->
        {:snooze, 60}
    end
  end

  defp earlier(_order, _invoice, 0), do: :ok

  defp earlier(order, invoice, first) do
    # A consumed nonce can also mean that the wallet cancelled authorization.
    # No corresponding signed transfer can predate the creation of this invoice.
    case Rpc.block_timestamp(first) do
      {:ok, time} ->
        if time < DateTime.to_unix(order.requested_at) - 60,
          do: :ok,
          else: find_receipt(order, invoice, first - 1)

      _ ->
        {:snooze, 60}
    end
  end
end
