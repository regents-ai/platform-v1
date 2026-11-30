defmodule RegentsWeb.AdminLinksLive do
  @moduledoc """
  Admin-only broken-link and 404/400/500 source/destination investigation view
  (`/admin/links`).

  Reads live rolling counters from `RegentsWeb.PageMissLog` (bounded in-memory
  ETS table + hourly `page_miss_summary` warning digests in Fly Sentinel). Gated
  behind `RegentsWeb.ErrorsAdmin` alongside `/admin/errors`, `/admin/messages`,
  `/admin/pictures`, and `/admin/keyfleet/inactive`.
  """

  use RegentsWeb, :live_view

  alias Regent.Primitives
  alias RegentsWeb.PageMissLog

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Link & 404 diagnostics",
       page_description:
         "Common broken destinations and referring source pages from rolling request logs.",
       snapshot: PageMissLog.snapshot()
     )}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, assign(socket, snapshot: PageMissLog.snapshot())}
  end

  def handle_event("reset", _params, socket) do
    PageMissLog.reset()
    {:noreply, assign(socket, snapshot: PageMissLog.snapshot())}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="rl-root legal-root rg-sheet rg-frame admin-links">
      <main class="legal-page">
        <header class="admin-links__head">
          <div>
            <h1>Link &amp; 404 diagnostics</h1>
            <p>
              Rolling counts of 400, 404, 410, and 5xx page responses on this machine, grouped by
              source page and destination. Same-origin broken links and hourly digests are also
              written at <code>warning</code> level to Fly Sentinel (search <code>page_miss</code>)
              without triggering per-hit alerts.
            </p>
          </div>
          <div class="admin-links__actions">
            <Primitives.button type="button" variant="secondary" phx-click="refresh">
              Refresh
            </Primitives.button>
            <Primitives.button
              type="button"
              variant="quiet"
              phx-click="reset"
              data-confirm="Reset the rolling in-memory counters on this machine?"
              data-confirm-action="Reset"
            >
              Reset counters
            </Primitives.button>
          </div>
        </header>

        <dl class="admin-links__stats">
          <div>
            <dt>Total misses</dt>
            <dd>{@snapshot.total}</dd>
          </div>
          <div>
            <dt>From internal links</dt>
            <dd>{@snapshot.internal_total}</dd>
          </div>
          <div>
            <dt>Unique destinations</dt>
            <dd>{length(@snapshot.top_destinations)}</dd>
          </div>
          <div>
            <dt>Window started</dt>
            <dd>{format_time(@snapshot.started_at)}</dd>
          </div>
        </dl>

        <section aria-labelledby="admin-links-internal-title">
          <h2 id="admin-links-internal-title">Internal broken links (same-origin referer)</h2>
          <p :if={@snapshot.internal_pairs == []}>
            No same-origin broken link hits recorded in this window.
          </p>
          <table :if={@snapshot.internal_pairs != []} class="admin-links__table">
            <thead>
              <tr>
                <th>Source page</th>
                <th>Destination</th>
                <th>Status</th>
                <th>Hits</th>
                <th>Last seen</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- Enum.take(@snapshot.internal_pairs, 50)}>
                <td><code>{row.source}</code></td>
                <td><code>{row.destination}</code></td>
                <td>{row.status}</td>
                <td>{row.count}</td>
                <td>{format_unix(row.last_seen)}</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section aria-labelledby="admin-links-destinations-title">
          <h2 id="admin-links-destinations-title">Most common broken destinations</h2>
          <p :if={@snapshot.top_destinations == []}>No missed destinations recorded yet.</p>
          <table :if={@snapshot.top_destinations != []} class="admin-links__table">
            <thead>
              <tr>
                <th>Destination</th>
                <th>Status</th>
                <th>Hits</th>
                <th>Internal</th>
                <th>Top sources</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- Enum.take(@snapshot.top_destinations, 50)}>
                <td><code>{row.destination}</code></td>
                <td>{row.status}</td>
                <td>{row.count}</td>
                <td>{row.internal_count}</td>
                <td>{Enum.join(row.sources, ", ")}</td>
              </tr>
            </tbody>
          </table>
        </section>

        <section aria-labelledby="admin-links-sources-title">
          <h2 id="admin-links-sources-title">Most common source pages &amp; referrers</h2>
          <p :if={@snapshot.top_sources == []}>No referring sources recorded yet.</p>
          <table :if={@snapshot.top_sources != []} class="admin-links__table">
            <thead>
              <tr>
                <th>Source</th>
                <th>Kind</th>
                <th>Hits</th>
                <th>Top destinations</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- Enum.take(@snapshot.top_sources, 50)}>
                <td><code>{row.source}</code></td>
                <td>{row.source_kind}</td>
                <td>{row.count}</td>
                <td>{Enum.join(row.destinations, ", ")}</td>
              </tr>
            </tbody>
          </table>
        </section>
      </main>
    </div>
    """
  end

  defp format_time(%DateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M UTC")
  defp format_time(_other), do: "—"

  defp format_unix(sec) when is_integer(sec) do
    sec |> DateTime.from_unix!() |> Calendar.strftime("%H:%M:%S UTC")
  end

  defp format_unix(_other), do: "—"
end
