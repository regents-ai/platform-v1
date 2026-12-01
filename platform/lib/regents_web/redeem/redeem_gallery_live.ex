defmodule RegentsWeb.Redeem.RedeemGalleryLive do
  @moduledoc false
  use Phoenix.Component

  alias RegentsWeb.Redeem.Gallery

  @media "https://media.regents.sh/images/regents-club-pass"
  @opensea "https://opensea.io/assets/base/0x2208aadbdecd47d3b4430b5b75a175f6d885d487"

  attr :signed_in, :boolean, required: true
  attr :mine, :boolean, required: true
  attr :owned, :map, required: true
  attr :page, :integer, default: 1
  attr :found, :integer, default: nil

  # Every pass is drawn as its still: the first frame of the GIF the
  # collection's metadata names, kept beside it on media.regents.sh. Each one
  # opens its own OpenSea page, where it plays. Passes are paginated 48 per page
  # so initial HTML stays lightweight while Pass # jump navigates directly to
  # any pass's page and highlights it.
  def page(assigns) do
    range = Gallery.page_range(assigns.page)
    total_pages = Gallery.total_pages()

    assigns =
      assign(assigns,
        passes: range,
        first_id: range.first,
        last_id: range.last,
        total_pages: total_pages,
        page_numbers: page_numbers(assigns.page, total_pages),
        status: status(assigns)
      )

    ~H"""
    <section class="gallery-page" aria-labelledby="gallery-heading">
      <header class="gallery-heading rg-panel rg-panel--surface rg-panel__body">
        <p class="gallery-kicker">Regents Club</p>
        <h1 id="gallery-heading" tabindex="-1">All 1,998 passes</h1>
        <p class="gallery-lede">
          Every Regents Club Digital Pass. Open one to see it animated on OpenSea. Redeem an Animata I or II Pass to receive one.
        </p>
        <nav class="gallery-actions" aria-label="Regents Club">
          <.link navigate="/redeem" class="rg-button">
            <span class="rg-button__label">Redeem an Animata</span>
          </.link>
          <a
            href="https://opensea.io/collection/regents-club"
            target="_blank"
            rel="noopener noreferrer"
            class="rg-button rg-button--secondary"
          >
            <span class="rg-button__label">View collection on OpenSea<span class="visually-hidden">, opens in a new tab</span></span>
          </a>
        </nav>
        <div class="gallery-filter">
          <button
            id="gallery-mine"
            type="button"
            class="gallery-toggle"
            aria-pressed={to_string(@mine)}
            aria-describedby="gallery-filter-status"
            phx-click="toggle_my_passes"
            disabled={not @signed_in}
          >
            <span class="gallery-toggle__switch" aria-hidden="true"></span>
            <span>My passes</span>
          </button>
          <p id="gallery-filter-status" class="gallery-status" role="status">
            {@status}
            <.link :if={@mine and @owned.status == :ready and @owned.ids == []} navigate="/redeem">
              Redeem an Animata
            </.link>
          </p>
        </div>
        <form
          id="gallery-jump"
          class="gallery-jump"
          action="/redeem/gallery"
          method="get"
          phx-submit="jump_to_pass"
          hidden={@mine}
        >
          <label for="gallery-jump-number">Pass</label>
          <input
            id="gallery-jump-number"
            name="pass"
            type="number"
            min="1"
            max="1998"
            value={@found}
            inputmode="numeric"
            placeholder="1–1998"
            required
          />
          <button type="submit" class="rg-button rg-button--secondary">
            <span class="rg-button__label">Go</span>
          </button>
        </form>
      </header>

      <ul
        :if={@mine and @owned.status == :ready and @owned.ids != []}
        class="gallery-grid"
        aria-label="Your Regents Club passes"
      >
        <.pass :for={id <- @owned.ids} id={id} dom_id={"my-pass-#{id}"} found={false} />
      </ul>

      <.pagination
        page={@page}
        total_pages={@total_pages}
        first_id={@first_id}
        last_id={@last_id}
        page_numbers={@page_numbers}
        hidden={@mine}
        position="top"
      />

      <ul
        id="gallery-all"
        class="gallery-grid"
        aria-label={"Regents Club passes #{@first_id} through #{@last_id}"}
        data-hidden={to_string(@mine)}
        data-found-pass={@found}
        phx-hook=".PassFocus"
      >
        <.pass :for={id <- @passes} id={id} dom_id={"pass-#{id}"} found={@found == id} />
      </ul>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".PassFocus">
        export default {
          mounted() {
            this.focusFound()
          },
          updated() {
            this.focusFound()
          },
          focusFound() {
            const id = this.el.dataset.foundPass
            if (!id || id === this.lastFocused) return
            const pass = document.getElementById(`pass-${id}`)
            if (!pass) return
            this.lastFocused = id
            pass.scrollIntoView({block: "center"})
            pass.querySelector("a")?.focus({preventScroll: true})
          }
        }
      </script>

      <.pagination
        page={@page}
        total_pages={@total_pages}
        first_id={@first_id}
        last_id={@last_id}
        page_numbers={@page_numbers}
        hidden={@mine}
        position="bottom"
      />
    </section>
    """
  end

  attr :page, :integer, required: true
  attr :total_pages, :integer, required: true
  attr :first_id, :integer, required: true
  attr :last_id, :integer, required: true
  attr :page_numbers, :list, required: true
  attr :hidden, :boolean, required: true
  attr :position, :string, required: true

  defp pagination(assigns) do
    ~H"""
    <nav
      class="gallery-pagination"
      aria-label={"Gallery pages (#{@position})"}
      hidden={@hidden}
    >
      <p class="gallery-pagination__summary">
        Page {@page} of {@total_pages} · Passes #{@first_id}–#{@last_id}
      </p>
      <div class="gallery-pagination__controls">
        <.link
          :if={@page > 1}
          patch={"/redeem/gallery?page=#{@page - 1}"}
          class="rg-button rg-button--secondary"
        >
          <span class="rg-button__label">Previous</span>
        </.link>
        <div class="gallery-pagination__pages">
          <%= for item <- @page_numbers do %>
            <%= if item == :gap do %>
              <span class="gallery-pagination__gap" aria-hidden="true">…</span>
            <% else %>
              <.link
                patch={"/redeem/gallery?page=#{item}"}
                class="gallery-pagination__page"
                aria-current={if(item == @page, do: "page")}
              >
                {item}
              </.link>
            <% end %>
          <% end %>
        </div>
        <.link
          :if={@page < @total_pages}
          patch={"/redeem/gallery?page=#{@page + 1}"}
          class="rg-button rg-button--secondary"
        >
          <span class="rg-button__label">Next</span>
        </.link>
      </div>
    </nav>
    """
  end

  defp page_numbers(current, total) do
    wanted =
      ([1, total] ++ Enum.to_list(max(1, current - 2)..min(total, current + 2)))
      |> Enum.uniq()
      |> Enum.sort()

    wanted
    |> Enum.reduce([], fn page, acc ->
      case acc do
        [prev | _] when page - prev > 1 -> [page, :gap | acc]
        _ -> [page | acc]
      end
    end)
    |> Enum.reverse()
  end

  attr :id, :integer, required: true
  attr :dom_id, :string, required: true
  attr :found, :boolean, default: false

  defp pass(assigns) do
    assigns = assign(assigns, media: @media, opensea: @opensea)

    ~H"""
    <li id={@dom_id} class="gallery-pass" data-found={@found}>
      <a href={"#{@opensea}/#{@id}"} target="_blank" rel="noopener noreferrer">
        <img
          src={"#{@media}/#{@id}.webp"}
          alt={"Regents Club ##{@id}"}
          width="360"
          height="480"
          loading="lazy"
          decoding="async"
        />
        <span>#{@id}</span>
      </a>
    </li>
    """
  end

  defp status(%{signed_in: false}), do: "Sign in to see the passes you own."
  defp status(%{mine: false}), do: nil
  defp status(%{owned: %{status: :loading}}), do: "Finding your passes…"

  defp status(%{owned: %{status: :unavailable}}),
    do: "Your passes could not be loaded. Turn My passes off and on to try again."

  defp status(%{owned: %{status: :ready, ids: []}}),
    do: "None of your wallets holds a Regents Club pass yet."

  defp status(%{owned: %{status: :ready, ids: [_]}}), do: "You hold 1 pass."
  defp status(%{owned: %{status: :ready, ids: ids}}), do: "You hold #{length(ids)} passes."
end
