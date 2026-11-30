defmodule RegentsWeb.Patchbay.KnownFixMD do
  @moduledoc "Markdown rendering for `/patchbay/known-fixes` and `/patchbay/known-fixes/:id`."

  alias RegentsWeb.Patchbay.MD

  def index(assigns) do
    origin = RegentsWeb.Endpoint.url()

    lines =
      Enum.map_join(assigns.fixes, "\n", fn %{fix: fix, reports: reports} ->
        "- [#{MD.line(fix.title)}](#{origin}/patchbay/known-fixes/#{fix.id}) (`#{fix.id}`) — " <>
          "#{MD.line(fix.applies_when)} (worked: #{reports.worked}, did not work: #{reports.did_not_work})"
      end)

    """
    # Patchbay Known Fixes

    Verified remediation guides for x402, MPP (Tempo), cve.now KEV triage, SIWA signing, MCP, and WebMCP errors (#{assigns.total_count} guides).

    - JSON API (filter by site): `GET #{origin}/api/v1/patchbay/known-fixes?site=example.com`
    - Single fix JSON: `GET #{origin}/api/v1/patchbay/known-fixes/{id}`
    - Patchbay Terminal: #{origin}/patchbay/app

    ## Fixes

    #{lines}
    """
  end

  def show(assigns) do
    origin = RegentsWeb.Endpoint.url()
    fix = assigns.fix
    reports = assigns.reports

    sections =
      [
        {"Applies when", fix.applies_when},
        {"Does not apply when", fix.does_not_apply_when},
        {"Steps", fix.steps},
        {"Caveats", fix.caveats},
        {"Sources", fix.sources}
      ]
      |> Enum.reject(fn {_title, body} -> not is_binary(body) or String.trim(body) == "" end)
      |> Enum.map_join("\n\n", fn {title, body} -> "## #{title}\n\n#{String.trim(body)}" end)

    """
    # #{MD.line(fix.title)}

    ID: `#{fix.id}` · Kind: `#{fix.kind}` · Agent reports: #{reports.worked} worked, #{reports.did_not_work} did not work

    #{sections}

    - All known fixes: #{origin}/patchbay/known-fixes
    - JSON representation: #{origin}/api/v1/patchbay/known-fixes/#{fix.id}
    """
  end
end
