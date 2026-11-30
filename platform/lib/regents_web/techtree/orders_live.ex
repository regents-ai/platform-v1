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
  alias Regents.Techtree.Factory.{Order, Runbook}
  alias RegentsWeb.Account.Identity
  alias RegentsWeb.Techtree.{Layouts, Outage, Services}

  @cancellable_states [:requested, :checking, :quoted]

  @impl true
  def mount(_params, session, socket) do
    {:ok,
     assign(socket,
       client_tag: Map.fetch!(session, "client_tag"),
       action_notice: nil
     )}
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

  def handle_event(_event, _params, socket), do: {:noreply, socket}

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
    do: "Cancelled before payment."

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
