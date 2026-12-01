defmodule RegentsWeb.Patchbay.Search do
  @moduledoc "Public Patchbay matches for the shared workspace search and terminal."

  import RegentsWeb.Patchbay.Forum.BoardHTML,
    only: [
      site_name: 1,
      site_domain: 1,
      site_path: 1,
      tool_path: 2,
      tool_count: 1,
      tool_count_label: 3
    ]

  import Regents.Patchbay.Forum.PostSummary, only: [post_title: 1]

  alias Regents.Patchbay.Assist.KnownFixes
  alias Regents.Patchbay.Commerce.Catalog
  alias Regents.Patchbay.Forum
  alias Regents.Patchbay.Forum.{PostAddress, ProductBoards, SiteDirectory}
  alias Regents.Patchbay.Incidents
  alias Regents.Patchbay.Playbooks
  alias RegentsWeb.Patchbay.{Forum.Board, IncidentHTML}

  @doc """
  Searches public Patchbay product forums, DB sites, 4,008-site WebMCP directory,
  commerce services, tools, discussions, CVEs, playbooks, and verified known fixes.

  In-memory catalog/directory/forum matches always succeed even if Postgres is busy.
  """
  def matches(q) do
    needle = q |> to_string() |> String.trim() |> String.downcase()
    {db_questions, db_sites, db_tools} = read_db_matches(q)

    forums = product_board_matches(needle)
    catalog_sites = catalog_site_matches(needle)
    directory_sites = directory_site_matches(needle)

    merged_sites =
      (db_sites ++ catalog_sites ++ directory_sites)
      |> Enum.uniq_by(& &1.path)
      |> Enum.take(10)

    {:ok, forums ++ merged_sites ++ db_tools ++ db_questions ++ terminal(needle)}
  end

  defp read_db_matches(q) do
    questions =
      case Forum.search_threads(q, page: [limit: 6], load: [:site]) do
        {:ok, page} -> Enum.map(page.results, &question/1)
        _ -> []
      end

    {sites, tools} =
      case Board.matches(q) do
        {:ok, %{sites: s, tools: t}} ->
          {Enum.map(Enum.take(s, 6), &site/1), Enum.map(Enum.take(t, 4), &tool/1)}

        _ ->
          {[], []}
      end

    {questions, sites, tools}
  rescue
    _ -> {[], [], []}
  end

  defp product_board_matches(""), do: []

  defp product_board_matches(needle) do
    words = String.split(needle)

    ProductBoards.all()
    |> Enum.filter(fn board ->
      haystack =
        [
          board.slug,
          board.name,
          board.title,
          board.tagline,
          board.description,
          board.default_tags
        ]
        |> Enum.join(" ")
        |> String.downcase()

      Enum.all?(words, &String.contains?(haystack, &1))
    end)
    |> Enum.map(fn board ->
      %{
        kind: :forum,
        label: board.title,
        path: board.path,
        detail: "Patchbay · #{board.tagline}",
        product: "patchbay",
        match_keys: [board.slug, board.name, board.title],
        fallback: 12
      }
    end)
  end

  defp catalog_site_matches(""), do: []

  defp catalog_site_matches(needle) do
    Catalog.filter(%{"q" => needle})
    |> Enum.take(6)
    |> Enum.map(fn svc ->
      domain = svc["domain"] || ""
      name = svc["name"] || domain
      protos = Enum.map_join(svc["protocols"] || [], " · ", &String.upcase/1)
      price = svc["avg_price"] || ""
      detail = Enum.reject([domain, protos, price], &(&1 == "")) |> Enum.join(" · ")

      %{
        kind: :site,
        label: name,
        path: "/patchbay/#{domain}",
        detail: detail,
        product: "patchbay",
        match_keys: site_match_keys(name, domain),
        fallback: 9
      }
    end)
  end

  defp directory_site_matches(""), do: []

  defp directory_site_matches(needle) do
    words = String.split(needle)

    tracked =
      SiteDirectory.tracked_entries()
      |> Enum.filter(fn entry ->
        haystack =
          [entry["display_name"], entry["origin"], entry["organization_name"]]
          |> Enum.reject(&is_nil/1)
          |> Enum.join(" ")
          |> String.downcase()

        Enum.all?(words, &String.contains?(haystack, &1))
      end)
      |> Enum.take(5)
      |> Enum.map(fn entry ->
        origin = entry["origin"]
        name = entry["display_name"] || origin

        %{
          kind: :site,
          label: name,
          path: "/patchbay/#{origin}",
          detail: "#{origin} · WebMCP surface",
          product: "patchbay",
          match_keys: site_match_keys(name, origin),
          fallback: 9
        }
      end)

    listed =
      SiteDirectory.search_listed(%{"q" => needle}).sites
      |> Enum.take(6)
      |> Enum.map(fn entry ->
        domain = entry.domain || entry.host
        name = entry.name || domain
        cat = entry.category || "WebMCP site"

        %{
          kind: :site,
          label: name,
          path: "/patchbay/#{domain}",
          detail: "#{domain} · #{cat}",
          product: "patchbay",
          match_keys: site_match_keys(name, domain),
          fallback: 8
        }
      end)

    Enum.uniq_by(tracked ++ listed, & &1.path)
  end

  defp site_match_keys(name, domain) do
    bare =
      domain
      |> to_string()
      |> String.downcase()
      |> String.replace_prefix("www.", "")
      |> String.split(".")
      |> List.first()

    [name, domain, bare]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
  end

  defp question(post),
    do:
      item(
        :question,
        post_title(post),
        PostAddress.path(post),
        if(post.site, do: site_name(post.site), else: "Thread")
      )

  defp site(site) do
    domain = site_domain(site)
    name = site_name(site)

    detail =
      domain <>
        " · " <> tool_count_label(tool_count(site), "WebMCP tool", "WebMCP tools")

    %{
      kind: :site,
      label: name,
      path: site_path(site),
      detail: detail,
      product: "patchbay",
      match_keys: site_match_keys(name, domain),
      fallback: 9
    }
  end

  defp tool(tool),
    do: item(:tool, tool.name, tool_path(tool.site, tool.name), site_name(tool.site))

  defp item(kind, label, path, detail),
    do: %{kind: kind, label: label, path: path, detail: detail, product: "patchbay", fallback: 7}

  def cve_matches_query?(_post, _facts, ""), do: true

  def cve_matches_query?(post, facts, q) do
    haystack =
      [
        post.cve_now_id,
        post.title,
        facts && facts.product,
        Enum.join((facts && facts.ecosystems) || [], " ")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> String.downcase()

    String.contains?(haystack, q)
  end

  def filter_incidents(incidents, q) do
    needle = String.downcase(String.trim(q || ""))

    if needle == "" do
      incidents
    else
      Enum.filter(incidents, fn inc ->
        haystack =
          String.downcase("#{inc.name} #{inc.title} #{inc.summary} #{inc.post_site} #{inc.tag}")

        String.contains?(haystack, needle)
      end)
    end
  end

  def filter_known_fixes(fixes, q, protocol) do
    q = String.downcase(q || "")
    proto = String.downcase(protocol || "")

    Enum.filter(fixes, fn fix ->
      haystack = String.downcase("#{fix.id} #{fix.title} #{fix.applies_when} #{fix.tools}")

      (q == "" or String.contains?(haystack, q)) and
        (proto == "" or String.contains?(haystack, proto))
    end)
  end

  defp terminal(needle) do
    cves = read_cves()

    matched_cves =
      cves
      |> Enum.filter(&cve_matches_query?(&1, &1.cve_facts, needle))
      |> Enum.take(4)
      |> Enum.map(fn post ->
        %{
          label: post.cve_now_id,
          meta: (post.cve_facts && post.cve_facts.product) || IncidentHTML.cve_title(post),
          href: PostAddress.path(post)
        }
      end)

    matched_incidents =
      if matched_cves == [] do
        Incidents.active()
        |> filter_incidents(needle)
        |> Enum.take(3)
        |> Enum.map(fn inc ->
          %{
            label: inc.title,
            meta: inc.post_site,
            href: "/patchbay/incidents/#{inc.name}"
          }
        end)
      else
        []
      end

    matched_playbooks =
      Playbooks.search(needle)
      |> Enum.take(4)
      |> Enum.map(fn pb ->
        %{
          label: pb.title,
          meta: pb.estimated_cost,
          href: "/patchbay/playbooks/#{pb.slug}"
        }
      end)

    matched_fixes =
      filter_known_fixes(KnownFixes.fixes(), needle, "")
      |> Enum.take(4)
      |> Enum.map(fn fix ->
        %{label: fix.title, meta: fix.id, href: "/patchbay/known-fixes/#{fix.id}"}
      end)

    Enum.map(
      matched_cves ++ matched_incidents ++ matched_playbooks ++ matched_fixes,
      &item(:page, &1.label, &1.href, &1.meta)
    )
  end

  defp read_cves do
    case Forum.list_cve_now_posts(page: [limit: 50]) do
      {:ok, %{results: posts}} -> posts
      _ -> []
    end
  rescue
    _ -> []
  end
end
