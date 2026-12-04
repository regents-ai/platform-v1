defmodule RegentsWeb.ChangelogPage do
  @moduledoc "The public changelog as product navigation and a list of release notes."

  use Phoenix.Component

  alias RegentsWeb.Changelog

  attr :product, :string, required: true

  def page(assigns) do
    releases = Changelog.releases(assigns.product)

    assigns =
      assign(assigns,
        products: Changelog.products(),
        releases: releases,
        archive: Changelog.archive(assigns.product),
        release_dates: Enum.frequencies_by(releases, & &1.date),
        groups?: Enum.any?(releases, &(&1.improvements != [] or &1.fixes != []))
      )

    ~H"""
    <main id="product-changelog" class="changelog" data-changelog aria-labelledby="changelog-title">
      <div class="changelog__layout">
        <div class="changelog__content">
          <header class="changelog__header">
            <div class="changelog__header-line">
              <nav aria-label="Breadcrumb">
                <ol class="changelog__crumbs">
                  <li><a href="/docs">Docs</a></li>
                  <li>
                    <Regent.Icons.icon name="chevron-right" />
                    <span aria-current="page">Changelog</span>
                  </li>
                </ol>
              </nav>
              <a
                class="changelog__markdown"
                href={Changelog.path(@product) <> ".md"}
                aria-label="View this product’s changelog as Markdown"
              >
                <Regent.Icons.icon name="file-text" /> Markdown
              </a>
            </div>

            <h1 id="changelog-title">Changelog</h1>
            <p>Features, improvements, and fixes across Regents products.</p>
          </header>

          <nav class="changelog__products" data-changelog-products aria-label="Product changelogs">
            <ul>
              <li :for={{slug, label} <- @products}>
                <a
                  href={Changelog.path(slug)}
                  aria-current={if slug == @product, do: "page"}
                >
                  {label}
                </a>
              </li>
            </ul>
          </nav>

          <div :if={@groups?} class="changelog__controls">
            <button
              type="button"
              class="changelog__bulk"
              data-changelog-bulk
              aria-controls="changelog-releases"
              hidden
            >
              <Regent.Icons.icon name="chevrons-down" />
              <span data-changelog-bulk-label>Expand all</span>
            </button>
          </div>

          <ol :if={@releases != []} id="changelog-releases" class="changelog__releases">
            <li :for={{release, index} <- Enum.with_index(@releases)}>
              <.release release={release} latest?={index == 0} />
            </li>
          </ol>
          <p :if={@releases == []} class="changelog__empty">No release notes yet.</p>

          <a :if={@archive} class="changelog__archive" href={@archive}>
            Older changes <Regent.Icons.icon name="arrow-right" />
          </a>
        </div>

        <nav :if={@releases != []} class="changelog__index" aria-label="On this page">
          <p>On this page</p>
          <ol>
            <li :for={release <- @releases}>
              <a href={"##{release.id}"} data-changelog-index>
                {index_label(release, @release_dates)}
              </a>
            </li>
          </ol>
        </nav>
      </div>
    </main>
    """
  end

  attr :release, :map, required: true
  attr :latest?, :boolean, required: true

  defp release(assigns) do
    ~H"""
    <article class="changelog__release" id={@release.id} aria-labelledby={"#{@release.id}-title"}>
      <div class="changelog__release-meta">
        <a :if={@release.version} href={"##{@release.id}"} class="changelog__version">
          {@release.version}
        </a>
        <span :if={@latest?} class="changelog__latest">Latest</span>
        <time datetime={Date.to_iso8601(@release.date)}>
          {Calendar.strftime(@release.date, "%B %-d, %Y")}
        </time>
      </div>
      <div class="changelog__panel">
        <h2 id={"#{@release.id}-title"}>{@release.title}</h2>
        <p :if={@release.summary not in [nil, ""]}>{@release.summary}</p>
        <.notes :if={@release.improvements != []} label="Improvements" notes={@release.improvements} />
        <.notes :if={@release.fixes != []} label="Fixes" notes={@release.fixes} />
      </div>
    </article>
    """
  end

  attr :label, :string, required: true
  attr :notes, :list, required: true

  defp notes(assigns) do
    ~H"""
    <details class="changelog__notes" data-changelog-group>
      <summary>
        <span>{@label} <span class="changelog__count">({length(@notes)})</span></span>
        <Regent.Icons.icon name="chevron-down" />
      </summary>
      <ul>
        <li :for={note <- @notes}>{note}</li>
      </ul>
    </details>
    """
  end

  defp index_label(release, dates) do
    if release.version in [nil, "", "Web update", "Web guide"] do
      date = Calendar.strftime(release.date, "%b %-d, %Y")
      if dates[release.date] > 1, do: "#{date} · #{release.title}", else: date
    else
      release.version
    end
  end
end
