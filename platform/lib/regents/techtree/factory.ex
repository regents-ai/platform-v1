defmodule Regents.Techtree.Factory do
  @moduledoc """
  Techtree Uplift Factory order intake, state machine, and `OrderBridge`
  operator domain (`techtree_app.job_orders`).

  All callers (controllers, LiveViews, MCP tools) interact exclusively through
  these Ash domain code interfaces rather than calling `Ash.*` or `Repo.*`
  directly.
  """

  use Ash.Domain, otp_app: :regents

  alias Regents.Account.Actors.System, as: SystemActor
  alias Regents.Techtree.Factory.{Order, PilotInvoice}

  resources do
    resource Regents.Techtree.Factory.Order do
      define :pilot_by_request,
        action: :pilot_by_request,
        args: [:request_id],
        not_found_error?: false

      define :list_pilot_refunds, action: :refunds_due
      define :list_my_orders, action: :mine
      define :get_my_order, action: :own, get_by: [:id], not_found_error?: false
      define :cancel_order, action: :cancel

      define :list_bridge_orders, action: :bridge_list
      define :get_bridge_order, action: :bridge_get, get_by: [:id], not_found_error?: false
      define :lock_order, action: :bridge_lock, get_by: [:id], not_found_error?: false

      define :get_bridge_materials,
        action: :bridge_materials,
        get_by: [:id],
        not_found_error?: false

      define :check_order, action: :check
      define :quote_order, action: :set_quote

      define :authorization_order,
        action: :bridge_authorization,
        get_by: [:id],
        not_found_error?: false

      define :store_charge_authorization, action: :authorize_payment
      define :record_cancelled_payment, action: :record_cancelled_payment
      define :record_pilot_refund, action: :record_pilot_refund
      define :record_pilot_receipt, action: :record_pilot_receipt
      define :mark_order_paid, action: :mark_paid
      define :expire_order, action: :expire
      define :refuse_order, action: :refuse
      define :claim_order, action: :claim
      define :deliver_order, action: :deliver
      define :fail_order, action: :fail
    end
  end

  @doc "A pilot request key belongs to one owner and one exact set of submitted terms."
  def request_order(input, opts \\ []) do
    changeset = Ash.Changeset.for_create(Order, :request, input, opts)

    case Ash.create(changeset) do
      {:ok, order} -> {:ok, order}
      {:error, _} = error -> retry_request(changeset, opts, error)
    end
  end

  defp retry_request(changeset, opts, original_error) do
    with true <- changeset.valid?,
         key when is_binary(key) <- Ash.Changeset.get_attribute(changeset, :request_id),
         {:ok, %Order{} = prior} <- pilot_by_request(key, opts) do
      if prior.request_digest == Ash.Changeset.get_attribute(changeset, :request_digest) do
        {:ok, prior}
      else
        {:error,
         Ash.Error.Changes.InvalidArgument.exception(
           field: :request_id,
           message: "This request id was already used for different order details."
         )}
      end
    else
      _ -> original_error
    end
  end

  def request_order!(input, opts \\ []) do
    case request_order(input, opts) do
      {:ok, order} -> order
      {:error, error} -> raise Ash.Error.to_error_class(error)
    end
  end

  def authorize_pilot_payment(id, signature, expires, actor: actor) do
    with {:ok, %Order{state: :awaiting_payment} = order} <- get_my_order(id, actor: actor),
         {:ok, sealed} <- PilotInvoice.sealed_charge(order, signature, expires),
         {:ok, _updated} <-
           store_charge_authorization(order, %{payment_authorization: sealed},
             actor: %SystemActor{}
           ) do
      get_my_order(id, actor: actor)
    else
      {:error, message} when is_binary(message) -> {:error, message}
      _ -> {:error, "This order cannot accept a payment authorization."}
    end
  end

  def pilot_charge_authorization(id, actor: %SystemActor{} = operator) do
    with {:ok, %Order{} = order} <- authorization_order(id, actor: operator),
         %{} = invoice <- PilotInvoice.details(order) do
      authorization = PilotInvoice.open_charge(order)

      invoice =
        if authorization, do: %{invoice | typed_data: authorization.typed_data}, else: invoice

      {:ok, %{invoice: invoice, authorization: authorization}}
    else
      _ -> {:error, "Order unavailable."}
    end
  end

  def pilot_refund(order), do: PilotInvoice.refund(order)

  def confirm_pilot_payment(id, hash, actor: actor), do: confirm(id, hash, actor, :charge)

  def confirm_pilot_refund(id, hash, actor: %SystemActor{} = actor),
    do: confirm(id, hash, actor, :refund)

  def confirm_pilot_refund(_, _, _), do: {:error, "Operator access required."}

  defp confirm(id, hash, actor, direction) do
    with {:ok, normalized} <- RegentChain.Abi.hash(hash),
         {:ok, %Order{} = order} <- read_invoice(id, actor) do
      if recorded_hash(order, direction) == normalized,
        do: {:ok, order},
        else: verify_and_record(order, actor, direction, normalized)
    else
      _ -> {:error, "Order or transaction unavailable."}
    end
  end

  defp verify_and_record(order, actor, direction, hash) do
    with :ok <- admit_verification(actor),
         {:ok, receipt} <- PilotInvoice.verify(terms(order, direction), hash),
         {:ok, result} <-
           Ash.transact(Order, fn -> record_locked(order.id, direction, receipt) end) do
      result
    end
  end

  defp record_locked(id, direction, receipt) do
    order = Order.lock_for_update!(__MODULE__, id)

    if recorded_hash(order, direction) == receipt.hash,
      do: {:ok, order},
      else: record(order, direction, receipt)
  end

  defp read_invoice(id, %SystemActor{} = actor), do: get_bridge_order(id, actor: actor)
  defp read_invoice(id, actor), do: get_my_order(id, actor: actor)

  defp admit_verification(%SystemActor{}), do: :ok

  defp admit_verification(actor) do
    case Regents.Limits.spend(:techtree_project_reads, "skills-payment:#{actor.human_account_id}") do
      :ok -> :ok
      _ -> {:error, "Too many verification requests. Try again in a moment."}
    end
  end

  defp terms(order, :charge), do: PilotInvoice.details(order)
  defp terms(order, :refund), do: PilotInvoice.refund(order)
  defp recorded_hash(order, :charge), do: order.payment_transaction_hash
  defp recorded_hash(order, :refund), do: order.refund_transaction_hash

  defp record(order, :charge, receipt) do
    attrs = %{payment_transaction_hash: receipt.hash, payment_log_index: receipt.log_index}

    case order.state do
      :awaiting_payment -> record_pilot_receipt(order, attrs, actor: %SystemActor{})
      :cancelled -> record_cancelled_payment(order, attrs, actor: %SystemActor{})
      _ -> {:error, "This order cannot accept another payment."}
    end
  end

  defp record(order, :refund, receipt) do
    record_pilot_refund(
      order,
      %{refund_transaction_hash: receipt.hash, refund_log_index: receipt.log_index},
      actor: %SystemActor{}
    )
  end

  @doc """
  Flattens an Ash error into a clean, user-safe message string with zero
  stacktraces or Ash Bread Crumbs.
  """
  @spec format_error(term(), String.t()) :: String.t()
  def format_error(error, fallback),
    do: Regents.Techtree.Factory.Order.format_error(error, fallback)
end
