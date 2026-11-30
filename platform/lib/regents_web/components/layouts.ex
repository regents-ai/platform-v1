defmodule RegentsWeb.Layouts do
  @moduledoc "Root document layout for the public page and persistent shell."

  use RegentsWeb, :html

  embed_templates("layouts/*")

  @doc """
  The home colour the root writes as `data-home`: `ink`, `tangerine` or `blue`, from
  `config :regents, :home_colour`.
  """
  def home_colour(conn) do
    # ONE-SITE PREVIEW: `?home=ink|tangerine|blue` shows that home colour for one page
    # load, so the three can be compared. Delete this case once one is chosen.
    case conn.query_params do
      %{"home" => colour} when colour in ~w(ink tangerine blue) -> colour
      _query -> Application.fetch_env!(:regents, :home_colour)
    end
  end

  @doc """
  The home hero mode written as `data-hero-mode` on `/` (`open`, `canvas`, or
  `crown`). Defaults to `open` (click-to-reveal center hero with cursor-steered
  infinite canvas) and honors `?hero=open|canvas|crown` when passed explicitly.
  """
  def hero_mode(conn) do
    case conn.query_params do
      %{"hero" => mode} when mode in ~w(open canvas crown) -> mode
      _query -> "open"
    end
  end

  @doc """
  Assigns `@current_path` on every LiveView navigation so product bars and
  navigation links highlight the active route identically across controller
  and LiveView pages.
  """
  def on_mount(:page, _params, _session, socket) do
    {:cont,
     Phoenix.LiveView.attach_hook(socket, :page, :handle_params, fn _params, uri, socket ->
       path =
         case URI.parse(uri).path do
           value when is_binary(value) and value != "" -> value
           _other -> "/"
         end

       {:cont, assign(socket, :current_path, path)}
     end)}
  end

  attr(:flash, :map, required: true)
  attr(:inner_content, :any, required: true)

  def app(assigns) do
    ~H"""
    {@inner_content}
    <div id="flash-region" aria-live="polite">
      <Regent.Primitives.notice :if={message = Phoenix.Flash.get(@flash, :info)}>
        {message}
      </Regent.Primitives.notice>
      <Regent.Primitives.notice :if={message = Phoenix.Flash.get(@flash, :error)} tone="error">
        {message}
      </Regent.Primitives.notice>
    </div>
    """
  end

  @doc "Keeps the dashboard's own navigation and list styles inside the Regents workspace."
  def error_dashboard(assigns) do
    ~H"""
    <section id="error-dashboard" class="bg-gray-800 text-white">
      {ErrorTracker.Web.Layouts.live(assigns)}
    </section>
    """
  end

  @doc "The site footer and this product's destinations."
  def product_links(assigns) do
    ~H"""
    <RegentsWeb.Components.SiteFooter.footer product="regents">
      <a href={~p"/contact"}>Contact</a>
    </RegentsWeb.Components.SiteFooter.footer>
    """
  end
end
