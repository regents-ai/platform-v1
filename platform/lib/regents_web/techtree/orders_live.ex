defmodule RegentsWeb.Techtree.OrdersLive do
  @moduledoc """
  The signed-in person's Techtree Uplift Factory orders
  (`Regents.Techtree.Factory.Order`), listed newest first at
  `/techtree/account/orders`, and each order's detail page at
  `/techtree/account/orders/:id`.

  Every read and cancellation goes strictly through `Regents.Techtree.Factory`
  Ash domain code interfaces with `actor: Identity.human_actor(socket)`. Only
  the ordering person's own orders are visible; an order belonging to someone
  else or a malformed id raises `RegentsWeb.NotFoundError`. Signed out, the
  page reads nothing and offers the site's sign-in. Each connected read spends
  one of `:techtree_project_reads` (`Regents.Limits`) and wraps database access
  in `RegentsWeb.Techtree.Outage`.
  """

  use RegentsWeb, :live_view

  import RegentsWeb.Techtree.Components.Marketing, only: [opening: 1]

  alias Regent.Primitives
  alias Regents.Limits
  alias Regents.Techtree.Factory
  alias Regents.Techtree.Factory.{Order, PilotInvoice, Runbook}
  alias RegentsWeb.Account.Identity
  alias RegentsWeb.Techtree.{Layouts, Outage, Services}

  @cancellable_states [:requested, :checking, :quoted, :accepted, :awaiting_payment]

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     socket
     |> assign(
       client_tag: Map.fetch!(session, "client_tag"),
       action_notice: nil,
       pilot_form: to_form(%{"request_id" => Ecto.UUID.generate()}, as: :pilot),
       pilot_review: nil,
       pilot_error: nil
     )
     |> allow_upload(:materials, accept: [".gz"], max_entries: 1, max_file_size: 5_242_880)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, page_title: "Orders", orders: nil, order: nil, action_notice: nil)

    case Identity.human_actor(socket) do
      nil -> {:noreply, socket}
      actor -> {:noreply, load(socket, socket.assigns.live_action, actor, params)}
    end
  end

  defp load(socket, :index, actor, _params), do: assign(socket, orders: orders(socket, actor))

  defp load(socket, :show, actor, %{"id" => id}) do
    case order(socket, actor, id) do
      nil -> raise RegentsWeb.NotFoundError, "no order of yours has that id"
      :unreadable -> assign(socket, order: :unreadable)
      order -> assign(socket, order: order, page_title: order.title)
    end
  end

  defp orders(socket, actor) do
    with :ok <- admit(socket),
         {:ok, orders} <- Outage.read(fn -> Factory.list_my_orders!(actor: actor) end) do
      orders
    else
      _limited_or_down -> :unreadable
    end
  end

  defp order(socket, actor, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         :ok <- admit(socket),
         {:ok, %Order{} = order} <-
           Outage.read(fn -> Factory.get_my_order!(uuid, actor: actor) end) do
      order
    else
      :error -> nil
      {:ok, nil} -> nil
      _limited_or_down -> :unreadable
    end
  end

  defp admit(socket) do
    if connected?(socket),
      do: Limits.spend(:techtree_project_reads, socket.assigns.client_tag),
      else: :ok
  end

  @impl true
  def handle_event("pilot_change", %{"pilot" => params}, socket),
    do: {:noreply, assign(socket, pilot_form: to_form(params, as: :pilot), pilot_error: nil)}

  def handle_event("place_pilot", %{"pilot" => params}, socket) do
    with false <- Regents.read_only?(),
         actor when not is_nil(actor) <- Identity.human_actor(socket),
         :ok <- admit(socket),
         true <- params["accepted_max_cents"] == Integer.to_string(Order.pilot_cents()),
         {[entry], []} <- uploaded_entries(socket, :materials),
         {:ok, result} <-
           Outage.read(fn ->
             consume_uploaded_entry(
               socket,
               entry,
               &request_uploaded_pilot(&1.path, params, actor)
             )
           end) do
      case result do
        {:ok, order} ->
          {:noreply,
           socket
           |> assign(pilot_form: to_form(%{"request_id" => Ecto.UUID.generate()}, as: :pilot))
           |> push_patch(to: ~p"/techtree/account/orders/#{order.id}")}

        {:error, error} ->
          {:noreply,
           assign(socket, pilot_error: Factory.format_error(error, "Check the order details."))}
      end
    else
      false ->
        {:noreply, assign(socket, pilot_error: "Accept the $149 maximum before ordering.")}

      {_, _} ->
        {:noreply, assign(socket, pilot_error: "Attach one .tar.gz of up to 5 MiB.")}

      _other ->
        {:noreply, assign(socket, pilot_error: "The pilot could not be ordered right now.")}
    end
  end

  def handle_event(
        "confirm_pilot_payment",
        %{"transaction_hash" => hash},
        %{assigns: %{order: %Order{} = order}} = socket
      ) do
    with false <- Regents.read_only?(),
         actor when not is_nil(actor) <- Identity.human_actor(socket),
         :ok <- admit(socket),
         {:ok, result} <-
           Outage.read(fn -> Factory.confirm_pilot_payment(order.id, hash, actor: actor) end) do
      case result do
        {:ok, settled} ->
          {:noreply, assign(socket, order: settled, action_notice: {"info", "Payment verified."})}

        {:error, message} ->
          {:noreply,
           assign(socket,
             action_notice:
               {"warning", Factory.format_error(message, "Check this order and try again.")}
           )}
      end
    else
      _ ->
        {:noreply,
         assign(socket, action_notice: {"warning", "Payment verification is unavailable."})}
    end
  end

  def handle_event("cancel_order", _params, %{assigns: %{order: %Order{} = order}} = socket) do
    with false <- Regents.read_only?(),
         actor when not is_nil(actor) <- Identity.human_actor(socket),
         :ok <- admit(socket),
         {:ok, result} <- Outage.read(fn -> Factory.cancel_order(order, actor: actor) end) do
      {:noreply, apply_cancel_result(socket, result, order, actor)}
    else
      true ->
        {:noreply,
         assign(socket,
           action_notice: {"warning", "Orders cannot be modified on the read-only site."}
         )}

      nil ->
        {:noreply, socket}

      _limited_or_down ->
        {:noreply,
         assign(socket,
           action_notice:
             {"error", "The order could not be cancelled right now. Try again in a moment."}
         )}
    end
  end

  def handle_event(
        "onchain_active_wallet",
        _params,
        %{assigns: %{order: %Order{state: :awaiting_payment} = order}} = socket
      ) do
    case Identity.human_actor(socket) do
      %{wallet_addresses: wallets} ->
        if order.payer_wallet in wallets and not Regents.read_only?() do
          invoice = PilotInvoice.details(order)

          review =
            RegentChain.Review.new(
              "pilot-charge-wallet",
              order.payer_wallet,
              %{chain_id: 8453, name: "Base", rpc_url: "https://mainnet.base.org"},
              [RegentChain.Review.signature("pay", invoice.typed_data)]
            )

          {:noreply,
           socket
           |> assign(pilot_review: review)
           |> push_event("onchain-steps:review", %{
             component_id: "pilot-charge-wallet",
             review: review
           })}
        else
          {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event(
        "step_signed",
        %{"review_id" => id, "step" => "pay", "signature" => signature},
        %{assigns: %{pilot_review: %{id: id, steps: [step]}, order: order}} = socket
      ) do
    with false <- Regents.read_only?(),
         actor when not is_nil(actor) <- Identity.human_actor(socket),
         {:ok, result} <-
           Outage.read(fn ->
             Factory.authorize_pilot_payment(
               order.id,
               signature,
               step.typed_data["message"]["validBefore"],
               actor: actor
             )
           end) do
      case result do
        {:ok, charge} ->
          {:noreply,
           assign(socket,
             order: charge,
             action_notice:
               {"info", "Authorization received. Your order starts after payment is confirmed."}
           )}

        {:error, message} ->
          {:noreply,
           assign(socket,
             action_notice:
               {"warning", Factory.format_error(message, "Check this order and try again.")}
           )}
      end
    else
      _ ->
        {:noreply,
         assign(socket,
           action_notice: {"warning", "The payment authorization could not be saved."}
         )}
    end
  end

  def handle_event("step_failed", _params, socket),
    do:
      {:noreply,
       assign(socket,
         action_notice:
           {"warning", "The wallet did not sign. Open the paying wallet and try again."}
       )}

  def handle_event("remove_material", %{"ref" => ref}, socket),
    do: {:noreply, cancel_upload(socket, :materials, ref)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # consume_uploaded_entry supplies the server-created temporary path for this upload.
  # sobelow_skip ["Traversal.FileModule"]
  defp request_uploaded_pilot(path, params, actor) do
    input = %{
      lane: :skills,
      offer: Order.pilot_offer(),
      request_id: params["request_id"],
      payer_wallet: params["payer_wallet"],
      accepted_max_cents: params["accepted_max_cents"],
      title: params["title"],
      success: params["success"],
      material_archive_base64: path |> File.read!() |> Base.encode64()
    }

    # Keep the upload available if the order's fields need correcting.
    case Factory.request_order(input, actor: actor) do
      {:ok, order} -> {:ok, {:ok, order}}
      {:error, _error} = result -> {:postpone, result}
    end
  end

  defp apply_cancel_result(socket, {:ok, cancelled}, _order, _actor) do
    assign(socket, order: cancelled, action_notice: {"info", "Order cancelled."})
  end

  defp apply_cancel_result(socket, {:error, _error}, order, actor) do
    refreshed = refresh_order(order, actor)

    assign(socket,
      order: refreshed,
      action_notice:
        {"warning",
         "This order is now #{state_name(refreshed.state)} and can no longer be cancelled."}
    )
  end

  defp refresh_order(order, actor) do
    case Outage.read(fn -> Factory.get_my_order!(order.id, actor: actor) end) do
      {:ok, %Order{} = current} -> current
      _other -> order
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.page wide flush>
      <div id="account-shell" class="account-shell">
        <.opening
          eyebrow="Account"
          title="Orders"
          line="Uplift Factory requests, quotes, runs, and delivered packages."
          rise={false}
          book_call={false}
        />
        <div id="route-content" class="account-shell__body">
          <article
            id={if @live_action == :index, do: "orders-page", else: "order-page"}
            class="account-page rg-utility project-page"
          >
            <Regent.Account.signed_out
              :if={not Identity.authenticated?(@access_context)}
              id={
                if @live_action == :index,
                  do: "orders-page-signed-out",
                  else: "order-page-signed-out"
              }
              reason={@signed_out_reason}
            >
              <:sign_in>
                <Primitives.button type="button" data-account-target="sign-in">
                  Sign in
                </Primitives.button>
              </:sign_in>
            </Regent.Account.signed_out>
            <section
              :if={
                Identity.authenticated?(@access_context) and @live_action == :index and
                  not Regents.read_only?()
              }
              id="skills-pilot"
              class="account-panel"
              aria-labelledby="pilot-heading"
            >
              <h2 id="pilot-heading">Skills pilot</h2>
              <p>{Order.pilot_terms()}</p>
              <p>{Order.pilot_intake()}</p>
              <p :if={!PilotInvoice.treasury()}>Checkout is currently unavailable.</p>
              <.form
                :if={PilotInvoice.treasury()}
                for={@pilot_form}
                id="skills-pilot-form"
                class="mk-enquiry__fields"
                phx-change="pilot_change"
                phx-submit="place_pilot"
              >
                <input type="hidden" name="pilot[request_id]" value={@pilot_form[:request_id].value} />
                <label>Paying wallet<select name="pilot[payer_wallet]">
                  <option
                    :for={
                      wallet <-
                        Regents.Account.Actors.Human.for_account(
                          Identity.current_account(@access_context)
                        ).wallet_addresses
                    }
                    value={wallet}
                    selected={@pilot_form[:payer_wallet].value == wallet}
                  >
                    {wallet}
                  </option>
                </select></label>
                <label>Order title<input
                  name="pilot[title]"
                  value={@pilot_form[:title].value}
                  required
                  maxlength="200"
                /></label>
                <label>What should the Skill achieve?<textarea
                  name="pilot[success]"
                  required
                  maxlength="2000"
                >{@pilot_form[:success].value}</textarea></label>
                <label>Skill and examples (.tar.gz)<.live_file_input upload={@uploads.materials} /></label>
                <p :for={error <- upload_errors(@uploads.materials)} role="alert">
                  {upload_message(error)}
                </p>
                <div :for={entry <- @uploads.materials.entries}>
                  <span>{entry.client_name}</span>
                  <button type="button" phx-click="remove_material" phx-value-ref={entry.ref}>Remove</button>
                  <p :for={error <- upload_errors(@uploads.materials, entry)} role="alert">
                    {upload_message(error)}
                  </p>
                </div>
                <label><input
                  type="checkbox"
                  name="pilot[accepted_max_cents]"
                  value={Order.pilot_cents()}
                  checked={
                    @pilot_form[:accepted_max_cents].value == Integer.to_string(Order.pilot_cents())
                  }
                  required
                /> I accept the $149 prepaid price and the refund terms above.</label>
                <p :if={@pilot_error} role="alert">{@pilot_error}</p>
                <Primitives.button type="submit">Order Skills pilot</Primitives.button>
              </.form>
            </section>
            <.list
              :if={Identity.authenticated?(@access_context) and @live_action == :index}
              orders={@orders}
            />
            <.show
              :if={Identity.authenticated?(@access_context) and @live_action == :show}
              order={@order}
              action_notice={@action_notice}
            />
          </article>
        </div>
      </div>
    </Layouts.page>
    """
  end

  attr :orders, :any, required: true

  defp list(assigns) do
    ~H"""
    <Primitives.notice :if={@orders == :unreadable} tone="error">
      Your orders couldn’t be read. Refresh the page to try again.
    </Primitives.notice>
    <Primitives.empty_state
      :if={@orders == []}
      id="orders-empty"
      title="No orders yet"
      class="account-panel"
    >
      Submit an Uplift Factory request via <code>regents techtree orders create</code>
      or scope a Gate 0 diagnostic on a call.
      <:action>
        <ul class="project-services" aria-label="Next steps">
          <li :for={service <- Services.all() ++ [Services.forecasting()]}>
            <.link navigate={Services.path(service.id)}>{service.name}</.link>
          </li>
          <li>
            <.link navigate={~p"/techtree/account/projects"}>Delivered projects</.link>
          </li>
          <li>
            <a href={~p"/account"}>Account overview</a>
          </li>
        </ul>
      </:action>
    </Primitives.empty_state>
    <p :if={is_list(@orders) and @orders != []} class="project-note">
      Looking for completed deliverables? <.link navigate={~p"/techtree/account/projects"}>Open delivered projects</.link>.
    </p>
    <ol :if={is_list(@orders) and @orders != []} id="orders-list" class="project-list">
      <li :for={order <- @orders} id={"order-#{order.id}"}>
        <.link patch={~p"/techtree/account/orders/#{order.id}"} class="project-list__link">
          <span class="project-list__title">{order.title}</span>
          <span class="project-list__meta">
            {Services.fetch!(order.lane).name} · Requested <.day at={order.requested_at} />
            <span :if={order.quote_amount}> · {format_quote(order.quote_amount)}</span>
          </span>
        </.link>
        <.order_state state={order.state} />
      </li>
    </ol>
    """
  end

  attr :order, :any, required: true
  attr :action_notice, :any, default: nil

  defp show(assigns) do
    ~H"""
    <Primitives.notice :if={@order == :unreadable} tone="error">
      This order couldn’t be read. Refresh the page to try again.
    </Primitives.notice>
    <.order_detail
      :if={match?(%Order{}, @order)}
      order={@order}
      action_notice={@action_notice}
    />
    """
  end

  attr :order, Order, required: true
  attr :action_notice, :any, default: nil

  defp order_detail(assigns) do
    order = assigns.order
    runbook = Runbook.to_bridge_map(order.runbook)
    cancellable? = order.state in @cancellable_states and not Regents.read_only?()
    show_cli = "regents techtree orders show #{order.id}"

    package_cli =
      if order.delivered_project_id,
        do: "regents techtree account project-package #{order.delivered_project_id}"

    assigns =
      assign(assigns,
        invoice: PilotInvoice.details(order),
        refund: PilotInvoice.refund(order),
        runbook: runbook,
        cancellable?: cancellable?,
        show_cli: show_cli,
        package_cli: package_cli,
        milestones: milestones(order)
      )

    ~H"""
    <header class="project-head">
      <.link patch={~p"/techtree/account/orders"} class="project-head__back">Orders</.link>
      <h2 id="order-title">{@order.title}</h2>
      <p class="project-head__meta">
        {Services.fetch!(@order.lane).name} · Requested <.day at={@order.requested_at} />
        <span :if={@order.project_name}> · <code>{@order.project_name}</code></span>
      </p>
    </header>

    <Primitives.notice :if={@action_notice} id="order-action-notice" tone={elem(@action_notice, 0)}>
      {elem(@action_notice, 1)}
    </Primitives.notice>

    <section class="account-panel project-verdict" aria-labelledby="order-status-title">
      <div class="project-verdict__head">
        <h2 id="order-status-title">Status</h2>
        <.order_state state={@order.state} />
      </div>
      <p>{state_line(@order.state)}</p>
      <p :if={Order.skills_pilot?(@order)}>{Order.pilot_terms()}</p>
      <p :if={Order.skills_pilot?(@order) and is_integer(@order.amount_due_cents)}>
        Final pilot cost: {format_cents(@order.amount_due_cents)}.
        <span :if={@refund}>Refund {if @order.refunded_at, do: "confirmed", else: "due"}: {format_cents(
          @order.refund_cents
        )} to the original paying wallet.</span>
      </p>
      <div :if={@order.delivered_project_id || @cancellable?} class="project-download__action">
        <.link
          :if={@order.delivered_project_id}
          id="order-delivered-project-link"
          navigate={~p"/techtree/account/projects/#{@order.delivered_project_id}"}
          class="rg-button rg-button--primary"
        >
          <span class="rg-button__label">Open delivered project</span>
        </.link>
        <Primitives.button
          :if={@cancellable?}
          id="order-cancel-button"
          type="button"
          variant="secondary"
          phx-click="cancel_order"
          data-confirm="Cancel this unpaid Uplift Factory order?"
        >
          Cancel order
        </Primitives.button>
      </div>
      <dl :if={@milestones != []} class="project-facts project-facts--row">
        <div :for={{label, timestamp} <- @milestones}>
          <dt>{label}</dt>
          <dd><.day at={timestamp} /></dd>
        </div>
      </dl>
    </section>

    <section :if={@invoice} id="pilot-invoice" class="account-panel" aria-labelledby="invoice-heading">
      <h2 id="invoice-heading">Skills pilot invoice</h2>
      <p>149 USDC · {invoice_status(@invoice.status)}</p>
      <p>Paying wallet <code>{@invoice.from}</code>. Treasury <code>{@invoice.to}</code>.</p>
      <div
        :if={@order.state == :awaiting_payment and not Regents.read_only?()}
        id="pilot-charge-wallet"
        phx-hook="OnchainSteps"
      >
        <p>
          Your wallet signs a single 149 USDC payment authorization. Techtree pays the network fee and submits it.
        </p>
        <Primitives.button type="button" data-onchain-step="pay">Authorize 149 USDC</Primitives.button>
        <p :if={@order.payment_authorized_at}>Authorization received. Awaiting verified payment.</p>
      </div>
      <form
        :if={is_nil(@order.paid_at) and not Regents.read_only?()}
        phx-submit="confirm_pilot_payment"
        id="pilot-invoice-confirm"
      >
        <label>Sponsored payment transaction hash<input
          name="transaction_hash"
          required
          pattern="0x[0-9a-fA-F]{64}"
        /></label>
        <Primitives.button type="submit" variant="secondary">Verify payment</Primitives.button>
      </form>
      <p :if={@order.payment_transaction_hash}>
        Verified transaction <code>{@order.payment_transaction_hash}</code>
      </p>
    </section>

    <section class="account-panel account-details" aria-labelledby="order-scope-title">
      <h2 id="order-scope-title">Goal &amp; quote</h2>
      <dl>
        <div>
          <dt>Goal</dt>
          <dd class="project-goal">{@order.success}</dd>
        </div>
        <div :if={@order.quote_amount}>
          <dt>Quoted amount</dt>
          <dd>{format_quote(@order.quote_amount)}</dd>
        </div>
        <div :if={@order.quote_scope}>
          <dt>Quoted scope</dt>
          <dd class="project-goal">{@order.quote_scope}</dd>
        </div>
        <div :if={@order.quote_expires_at}>
          <dt>Quote expires</dt>
          <dd><.day at={@order.quote_expires_at} /></dd>
        </div>
        <div :if={@order.payment_reference}>
          <dt>Payment reference</dt>
          <dd><code>{@order.payment_reference}</code></dd>
        </div>
        <div :if={@order.external_job_id}>
          <dt>Factory job</dt>
          <dd><code>{@order.external_job_id}</code></dd>
        </div>
      </dl>
    </section>

    <section class="account-panel account-details" aria-labelledby="order-materials-title">
      <h2 id="order-materials-title">Materials &amp; runbook</h2>
      <dl>
        <div :if={@order.material_sha256}>
          <dt>Materials SHA-256</dt>
          <dd class="project-checksum">
            <code id="order-material-sha256">{@order.material_sha256}</code>
            <Primitives.copy_icon
              id="order-material-sha256-copy"
              text={@order.material_sha256}
              label="Copy the materials checksum"
            />
          </dd>
        </div>
        <div :if={is_integer(@order.material_size)}>
          <dt>Archive size</dt>
          <dd>{size(@order.material_size)}</dd>
        </div>
        <div :if={is_nil(@order.material_sha256)}>
          <dt>Materials</dt>
          <dd><span class="project-note">No materials archive attached.</span></dd>
        </div>
        <div>
          <dt>Runbook policy</dt>
          <dd>
            <ul class="project-plain-list">
              <li>Mode: <code>{@runbook["mode"]}</code></li>
              <li>Auto-deliver: {if @runbook["auto_deliver"], do: "on", else: "off"}</li>
              <li>Max GPU budget: {format_cents(@runbook["max_gpu_cents"])}</li>
              <li>Default GPU: <code>{@runbook["default_gpu"]}</code></li>
              <li>Training mode: <code>{@runbook["default_training_mode"]}</code></li>
              <li>Learning rate: <code>{@runbook["default_learning_rate"]}</code></li>
            </ul>
          </dd>
        </div>
      </dl>
    </section>

    <section class="account-panel account-details" aria-labelledby="order-cli-title">
      <h2 id="order-cli-title">CLI commands</h2>
      <dl>
        <div>
          <dt>Inspect order</dt>
          <dd class="project-checksum">
            <code id="order-cli-show">{@show_cli}</code>
            <Primitives.copy_icon
              id="order-cli-show-copy"
              text={@show_cli}
              label="Copy the CLI inspect command"
            />
          </dd>
        </div>
        <div :if={@package_cli}>
          <dt>Download verified package</dt>
          <dd class="project-checksum">
            <code id="order-cli-package">{@package_cli}</code>
            <Primitives.copy_icon
              id="order-cli-package-copy"
              text={@package_cli}
              label="Copy the CLI package download command"
            />
          </dd>
        </div>
      </dl>
    </section>
    """
  end

  attr :state, :atom, required: true

  defp order_state(assigns) do
    ~H"""
    <Primitives.status tone={state_tone(@state)} class="project-verdict__status">
      {state_name(@state)}
    </Primitives.status>
    """
  end

  attr :at, DateTime, required: true

  defp day(assigns) do
    ~H"""
    <time datetime={DateTime.to_iso8601(@at)}>{Calendar.strftime(@at, "%-d %b %Y")}</time>
    """
  end

  defp milestones(order) do
    [
      {"Requested", order.requested_at},
      {"Checking", order.checking_at},
      {"Quoted", order.quoted_at},
      {"Paid", order.paid_at},
      {"Claimed", order.claimed_at},
      {"Delivered", order.delivered_at},
      {"Cancelled", order.cancelled_at},
      {"Refused", order.refused_at},
      {"Expired", order.expired_at}
    ]
    |> Enum.filter(fn {_label, ts} -> match?(%DateTime{}, ts) end)
  end

  defp state_name(:awaiting_payment), do: "Awaiting payment"
  defp state_name(:accepted), do: "Accepted"
  defp state_name(:requested), do: "Requested"
  defp state_name(:checking), do: "Checking"
  defp state_name(:quoted), do: "Quoted"
  defp state_name(:paid), do: "Paid"
  defp state_name(:running), do: "Running"
  defp state_name(:awaiting_decision), do: "Awaiting review"
  defp state_name(:delivered), do: "Delivered"
  defp state_name(:failed), do: "Failed"
  defp state_name(:refused), do: "Refused"
  defp state_name(:expired), do: "Expired"
  defp state_name(:cancelled), do: "Cancelled"

  defp state_tone(:delivered), do: "success"
  defp state_tone(state) when state in [:paid, :running, :quoted], do: "info"
  defp state_tone(state) when state in [:failed, :refused, :awaiting_decision], do: "warning"
  defp state_tone(_state), do: "neutral"

  defp upload_message(:too_large), do: "The file exceeds 5 MiB."
  defp upload_message(:too_many_files), do: "Attach one archive."
  defp upload_message(_error), do: "Attach a .tar.gz archive."

  defp state_line(:awaiting_payment), do: "The pilot starts when the prepaid $149 is verified."

  defp state_line(:accepted),
    do: "You accepted an earlier Skills pilot offer."

  defp state_line(:requested),
    do: "Request received. Techtree’s team will review the materials and issue a fixed quote."

  defp state_line(:checking),
    do: "Materials and scope are being checked before quoting."

  defp state_line(:quoted),
    do: "Quote ready. Once paid, Uplift Factory claims the job automatically."

  defp state_line(:paid),
    do: "Payment confirmed. Waiting for Uplift Factory’s OrderBridge to claim the run."

  defp state_line(:running),
    do: "Uplift Factory has claimed this order and is running the workflow."

  defp state_line(:awaiting_decision),
    do: "Run paused awaiting operator review before final delivery."

  defp state_line(:delivered),
    do: "Verified package delivered. Open the project to inspect results and download."

  defp state_line(:failed),
    do: "The run stopped with an error. Techtree’s team will follow up with diagnostics."

  defp state_line(:refused),
    do: "This request was declined during scoping."

  defp state_line(:expired),
    do: "The quote expired before payment."

  defp state_line(:cancelled),
    do: "Your order was cancelled."

  defp invoice_status("paid"), do: "Payment confirmed"
  defp invoice_status("cancelled"), do: "Cancelled"
  defp invoice_status("awaiting_payment"), do: "Prepayment required"

  defp format_quote(usdc_micro) when is_integer(usdc_micro) and usdc_micro > 0 do
    cents = Order.quote_cents(usdc_micro)
    format_cents(cents) <> " USDC"
  end

  defp format_quote(_other), do: "—"

  defp format_cents(cents) when is_integer(cents) and cents >= 0 do
    dollars = div(cents, 100)
    rem_cents = rem(cents, 100)

    "$" <>
      RegentFormat.add_delimiters(Integer.to_string(dollars)) <>
      "." <> String.pad_leading(Integer.to_string(rem_cents), 2, "0")
  end

  defp format_cents(_other), do: "—"

  defp size(bytes) when bytes < 1024, do: "#{bytes} bytes"
  defp size(bytes) when bytes < 1_048_576, do: "#{Float.round(bytes / 1024, 1)} KB"
  defp size(bytes), do: "#{Float.round(bytes / 1_048_576, 1)} MB"
end
