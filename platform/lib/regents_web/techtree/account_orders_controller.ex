defmodule RegentsWeb.Techtree.AccountOrdersController do
  @moduledoc """
  Paired-agent SIWA endpoints for creating, listing, reading, and cancelling
  Techtree Uplift Factory orders belonging to the paired person:

  - `GET  /api/v1/techtree/account/orders`
  - `POST /api/v1/techtree/account/orders`
  - `GET  /api/v1/techtree/account/orders/:id`
  - `POST /api/v1/techtree/account/orders/:id/cancel`
  """

  use RegentsWeb, :controller

  alias Regents.Techtree.Factory
  alias Regents.Techtree.Factory.{Order, PilotInvoice, Runbook}
  alias RegentsWeb.Techtree.{ExactResponse, Outage}

  @lanes %{
    "skills" => :skills,
    "skill" => :skills,
    "evals" => :evals,
    "eval" => :evals,
    "environments" => :environments,
    "environment" => :environments,
    "forecasting" => :forecasting,
    "models" => :models,
    "model" => :models
  }

  def index(conn, _params) do
    case Outage.read(fn -> Factory.list_my_orders!(actor: conn.assigns.actor) end) do
      {:ok, orders} ->
        private_json(conn, %{orders: Enum.map(orders, &serialize_order/1)})

      :database_down ->
        unavailable(conn)
    end
  end

  def show(conn, %{"id" => id}) do
    with {:ok, uuid} <- cast_uuid(id),
         {:ok, %Order{} = order} <-
           Outage.read(fn -> Factory.get_my_order!(uuid, actor: conn.assigns.actor) end) do
      private_json(conn, serialize_order(order))
    else
      :database_down -> unavailable(conn)
      _missing -> order_not_found(conn)
    end
  end

  def create(conn, params) do
    with {:ok, input} <- build_request_input(params),
         {:ok, result} <-
           Outage.read(fn -> Factory.request_order(input, actor: conn.assigns.actor) end) do
      case result do
        {:ok, order} ->
          conn
          |> put_resp_header("cache-control", "no-store")
          |> put_status(201)
          |> json(serialize_order(order))

        {:error, error} ->
          ExactResponse.send_error(
            conn,
            422,
            :order_invalid,
            validation_message(error, "Order fields or materials failed validation."),
            "Check lane (skills|evals|environments|models|forecasting), title, success, runbook, and material_archive_base64 (<= 5 MiB .tar.gz)."
          )
      end
    else
      {:error, code, message, hint} ->
        ExactResponse.send_error(conn, 422, code, message, hint)

      :database_down ->
        unavailable(conn)
    end
  end

  def materials(conn, %{"id" => id} = params) do
    case Outage.read(fn ->
           Factory.submit_pilot_materials(id, params["material_archive_base64"],
             actor: conn.assigns.actor
           )
         end) do
      {:ok, {:ok, order}} ->
        private_json(conn, serialize_order(order))

      {:ok, {:error, reason}} ->
        ExactResponse.send_error(
          conn,
          422,
          :materials_invalid,
          Factory.format_error(reason, "The archive could not be accepted."),
          "Use the materials request from your open invoice."
        )

      :database_down ->
        unavailable(conn)
    end
  end

  def authorize_payment(conn, %{"id" => id} = params) do
    case Outage.read(fn ->
           Factory.authorize_pilot_payment(id, params["signature"], params["valid_before"],
             actor: conn.assigns.actor
           )
         end) do
      {:ok, {:ok, order}} ->
        private_json(conn, serialize_order(order))

      {:ok, {:error, message}} ->
        ExactResponse.send_error(
          conn,
          422,
          :invalid_authorization,
          message,
          "Sign the payment terms from your outstanding order."
        )

      :database_down ->
        unavailable(conn)
    end
  end

  def confirm_payment(conn, %{"id" => id} = params) do
    case Outage.read(fn ->
           Factory.confirm_pilot_payment(id, params["transaction_hash"],
             actor: conn.assigns.actor
           )
         end) do
      {:ok, {:ok, order}} ->
        private_json(conn, serialize_order(order))

      {:ok, {:error, message}} ->
        ExactResponse.send_error(
          conn,
          422,
          :unverified_payment,
          validation_message(message, "Payment could not be recorded."),
          "Check the sponsored transaction for this invoice."
        )

      :database_down ->
        unavailable(conn)
    end
  end

  def cancel(conn, %{"id" => id}) do
    with {:ok, uuid} <- cast_uuid(id),
         {:ok, %Order{} = order} <-
           Outage.read(fn -> Factory.get_my_order!(uuid, actor: conn.assigns.actor) end),
         {:ok, result} <-
           Outage.read(fn -> Factory.cancel_order(order, actor: conn.assigns.actor) end) do
      case result do
        {:ok, cancelled} ->
          private_json(conn, serialize_order(cancelled))

        {:error, _error} ->
          ExactResponse.send_error(
            conn,
            409,
            :order_not_cancellable,
            "Order is in state #{order.state} and can no longer be cancelled.",
            "You can cancel a pilot while payment is pending, or managed work before payment."
          )
      end
    else
      :database_down -> unavailable(conn)
      _missing -> order_not_found(conn)
    end
  end

  @doc "Canonical JSON serialization of a customer/agent order."
  @spec serialize_order(Order.t()) :: map()
  def serialize_order(order) do
    %{
      id: order.id,
      lane: order.lane,
      kind: Order.bridge_kind(order.lane),
      title: order.title,
      success: order.success,
      project_name: order.project_name,
      state: order.state,
      invoice: PilotInvoice.details(order),
      refund: PilotInvoice.refund(order),
      refund_cents: order.refund_cents,
      refunded_at: order.refunded_at,
      refund_transaction_hash: order.refund_transaction_hash,
      refund_log_index: order.refund_log_index,
      payment_log_index: order.payment_log_index,
      payment_authorized_at: order.payment_authorized_at,
      request_id: order.request_id,
      offer: order.offer,
      accepted_max_cents: order.accepted_max_cents,
      amount_due_cents: order.amount_due_cents,
      payment_transaction_hash: order.payment_transaction_hash,
      quote:
        if order.quote_amount do
          %{
            amount_usdc_micro: order.quote_amount,
            cents: Order.quote_cents(order.quote_amount),
            scope: order.quote_scope,
            expires_at: order.quote_expires_at,
            payment_reference: order.payment_reference
          }
        end,
      materials:
        if order.material_sha256 do
          %{
            sha256: order.material_sha256,
            size_bytes: order.material_size
          }
        end,
      requested_at: order.requested_at,
      quoted_at: order.quoted_at,
      paid_at: order.paid_at,
      claimed_at: order.claimed_at,
      delivered_at: order.delivered_at,
      payment_approved_at: order.payment_approved_at,
      materials_approved_at: order.materials_approved_at,
      started_at: order.started_at,
      handoff_explanation: if(order.state == :delivered, do: order.handoff_explanation),
      trace_url:
        if(order.state == :delivered and order.include_trace,
          do: url(~p"/api/v1/techtree/account/orders/#{order.id}/trace")
        ),
      cancelled_at: order.cancelled_at,
      delivered_project_id: order.delivered_project_id,
      delivered_project_url:
        if order.delivered_project_id do
          url(~p"/techtree/account/projects/#{order.delivered_project_id}")
        end,
      delivered_project_api_url:
        if order.delivered_project_id do
          url(~p"/api/v1/techtree/account/projects/#{order.delivered_project_id}")
        end
    }
    |> Map.merge(customer_terms(order))
  end

  defp customer_terms(order) do
    if Order.pilot?(order) do
      %{
        terms: Order.pilot_terms(order),
        materials_request: Order.pilot_intake(order),
        diagnostic_fee_cents: order.diagnostic_fee_cents,
        runbook: nil
      }
    else
      %{
        terms: nil,
        materials_request: nil,
        diagnostic_fee_cents: nil,
        runbook: Runbook.to_bridge_map(order.runbook)
      }
    end
  end

  @doc false
  @spec build_request_input(map()) ::
          {:ok, map()} | {:error, atom(), String.t(), String.t()}
  def build_request_input(params) when is_map(params) do
    with {:ok, lane} <- parse_lane(params["lane"] || params["kind"]),
         {:ok, runbook} <- parse_runbook(params["runbook"]) do
      input =
        %{
          lane: lane,
          title: params["title"],
          success: params["success"]
        }
        |> maybe_put(:offer, params["offer"])
        |> maybe_put(:request_id, params["request_id"])
        |> maybe_put(:payer_wallet, params["payer_wallet"])
        |> maybe_put(:accepted_max_cents, params["accepted_max_cents"])
        |> maybe_put(:project_name, params["project_name"])
        |> maybe_put(:customer_company, params["customer_company"])
        |> maybe_put(:customer_contact_name, params["customer_contact_name"])
        |> maybe_put(:customer_contact_email, params["customer_contact_email"])
        |> maybe_put(:material_archive_base64, params["material_archive_base64"])
        |> maybe_put(:runbook, runbook)

      {:ok, input}
    end
  end

  defp parse_lane(raw) do
    case Map.get(@lanes, to_string(raw || "")) do
      nil ->
        {:error, :invalid_lane,
         "lane must be one of skills, evals, environments, models, or forecasting.",
         "Pass lane: \"skills\" | \"evals\" | \"environments\" | \"models\" | \"forecasting\"."}

      lane ->
        {:ok, lane}
    end
  end

  @runbook_keys ~w(mode auto_deliver max_gpu_cents default_gpu default_learning_rate default_training_mode)
  @runbook_modes %{"supervised" => :supervised, "auto" => :auto}
  @runbook_gpus %{"auto" => :auto, "L4" => :L4, "G4" => :G4, "A100" => :A100, "H100" => :H100}
  @runbook_train_modes %{"sft" => :sft, "rl" => :rl}

  @doc false
  @spec parse_runbook(term()) ::
          {:ok, map() | nil} | {:error, :invalid_runbook, String.t(), String.t()}
  def parse_runbook(nil), do: {:ok, nil}

  def parse_runbook(raw) when is_map(raw) do
    unknown = Map.keys(raw) |> Enum.map(&to_string/1) |> Enum.reject(&(&1 in @runbook_keys))

    with [] <- unknown,
         {:ok, mode} <- parse_runbook_atom(raw, "mode", @runbook_modes),
         {:ok, auto_deliver} <- parse_runbook_bool(raw, "auto_deliver"),
         {:ok, max_gpu_cents} <- parse_runbook_int(raw, "max_gpu_cents", 0, 1_000_000),
         {:ok, default_gpu} <- parse_runbook_atom(raw, "default_gpu", @runbook_gpus),
         {:ok, lr} <- parse_runbook_lr(raw, "default_learning_rate"),
         {:ok, train_mode} <-
           parse_runbook_atom(raw, "default_training_mode", @runbook_train_modes) do
      parsed =
        %{}
        |> maybe_put(:mode, mode)
        |> maybe_put(:auto_deliver, auto_deliver)
        |> maybe_put(:max_gpu_cents, max_gpu_cents)
        |> maybe_put(:default_gpu, default_gpu)
        |> maybe_put(:default_learning_rate, lr)
        |> maybe_put(:default_training_mode, train_mode)

      {:ok, parsed}
    else
      unknown when is_list(unknown) ->
        runbook_error("Unsupported runbook field(s): #{Enum.join(Enum.sort(unknown), ", ")}.")

      {:error, reason} ->
        runbook_error(reason)
    end
  end

  def parse_runbook(_other), do: runbook_error("runbook must be a JSON object.")

  defp parse_runbook_atom(raw, key, allowed_map) do
    case Map.fetch(raw, key) do
      :error ->
        {:ok, nil}

      {:ok, nil} ->
        {:ok, nil}

      {:ok, val} when is_binary(val) ->
        case Map.fetch(allowed_map, val) do
          {:ok, atom} ->
            {:ok, atom}

          :error ->
            {:error,
             "runbook.#{key} must be one of: #{allowed_map |> Map.keys() |> Enum.sort() |> Enum.join(", ")}."}
        end

      {:ok, _other} ->
        {:error,
         "runbook.#{key} must be one of: #{allowed_map |> Map.keys() |> Enum.sort() |> Enum.join(", ")}."}
    end
  end

  defp parse_runbook_bool(raw, key) do
    case Map.fetch(raw, key) do
      :error -> {:ok, nil}
      {:ok, nil} -> {:ok, nil}
      {:ok, val} when is_boolean(val) -> {:ok, val}
      {:ok, _other} -> {:error, "runbook.#{key} must be a boolean."}
    end
  end

  defp parse_runbook_int(raw, key, min_v, max_v) do
    case Map.fetch(raw, key) do
      :error ->
        {:ok, nil}

      {:ok, nil} ->
        {:ok, nil}

      {:ok, val} when is_integer(val) and val >= min_v and val <= max_v ->
        {:ok, val}

      {:ok, _other} ->
        {:error, "runbook.#{key} must be an integer between #{min_v} and #{max_v}."}
    end
  end

  defp parse_runbook_lr(raw, key) do
    case Map.fetch(raw, key) do
      :error -> {:ok, nil}
      {:ok, nil} -> {:ok, nil}
      {:ok, val} when is_number(val) and val > 0 and val <= 1 -> {:ok, val * 1.0}
      {:ok, _other} -> {:error, "runbook.#{key} must be a number in (0, 1]."}
    end
  end

  defp runbook_error(message) do
    {:error, :invalid_runbook, message,
     "Allowed runbook fields: mode (supervised|auto), auto_deliver (boolean), max_gpu_cents (0..1000000), default_gpu (auto|L4|G4|A100|H100), default_learning_rate ((0,1]), default_training_mode (sft|rl)."}
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp cast_uuid(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> :not_found
    end
  end

  defp order_not_found(conn) do
    ExactResponse.send_error(
      conn,
      404,
      :order_not_found,
      "Your person has no Techtree order with that id.",
      "List orders at #{url(~p"/api/v1/techtree/account/orders")}."
    )
  end

  defp private_json(conn, answer),
    do: conn |> put_resp_header("cache-control", "no-store") |> json(answer)

  defp unavailable(conn) do
    ExactResponse.send_error(
      conn,
      503,
      :unavailable,
      "That could not be reached right now.",
      "Try again in a moment."
    )
  end

  @doc false
  def validation_message(error, fallback), do: Factory.format_error(error, fallback)
end
