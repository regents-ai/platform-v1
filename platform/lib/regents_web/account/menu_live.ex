defmodule RegentsWeb.Account.MenuLive do
  @moduledoc "Hosts the shared account menu on pages outside the main shell, including controller pages."

  use Phoenix.LiveView, layout: false

  alias RegentsWeb.Account.{Identity, MenuAgents, PairingBox}
  alias RegentsWeb.Components.Shell
  alias RegentsWeb.Live.Session

  on_mount {Session, :load_human}
  on_mount RegentsWeb.VisitLog

  def for_page(conn) do
    outside = %{conn | private: Map.delete(conn.private, :phoenix_live_view)}

    live_render(outside, __MODULE__,
      id: "workspace-account-menu",
      session: Session.render_context(conn)
    )
  end

  @impl true
  def mount(_params, _session, socket) do
    with true <- connected?(socket),
         %{privy_user_id: id} <- Identity.current_account(socket.assigns.access_context) do
      Phoenix.PubSub.subscribe(Regents.PubSub, RegentAgents.topic(id))
    end

    {:ok, socket}
  end

  @impl true
  def handle_info(:agents_changed, socket) do
    send_update(MenuAgents, id: "shell-agents", agents_changed: true)
    send_update(PairingBox, id: "shell-pairing-box", agents_changed: true)
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Shell.account_menu
      :if={account = Identity.current_account(@access_context)}
      account_control={@account_control}
      account={account}
      lease={@session_lease}
    />
    """
  end
end
