defmodule RegentsWeb.Changelog do
  @moduledoc """
  Published release notes for the public product changelog. Product order and
  same-day release order follow the checked-in source.
  """

  @source Application.app_dir(:regents, "priv/public/changelog.json")
  @external_resource @source
  @products_data @source |> File.read!() |> Jason.decode!() |> Map.fetch!("products")
  @products Enum.map(@products_data, &{&1["slug"], &1["label"]})

  @releases Map.new(@products_data, fn product ->
              releases =
                product["releases"]
                |> Enum.map(fn release ->
                  %{
                    id: Map.fetch!(release, "id"),
                    date: release |> Map.fetch!("date") |> Date.from_iso8601!(),
                    version: Map.fetch!(release, "version"),
                    title: Map.fetch!(release, "title"),
                    summary: Map.fetch!(release, "summary"),
                    improvements: Map.fetch!(release, "improvements"),
                    fixes: Map.fetch!(release, "fixes")
                  }
                end)
                |> Enum.sort_by(& &1.date, {:desc, Date})

              {product["slug"], releases}
            end)

  @type release :: %{
          id: String.t(),
          date: Date.t(),
          version: String.t(),
          title: String.t(),
          summary: String.t(),
          improvements: [String.t()],
          fixes: [String.t()]
        }

  @doc "Product slugs and names, in tab order."
  @spec products() :: [{String.t(), String.t()}]
  def products, do: @products

  @doc "The public changelog address for a known product."
  @spec path(String.t()) :: String.t() | nil
  def path("regents"), do: "/changelog"

  def path(product) do
    if List.keymember?(@products, product, 0), do: "/changelog/#{product}"
  end

  @doc "Release notes for a product, newest first."
  @spec releases(String.t()) :: [release()]
  def releases(product), do: Map.get(@releases, product, [])

  @doc "The earlier public release archive, when the product has one."
  @spec archive(String.t()) :: String.t() | nil
  def archive("regents"), do: "/docs/changes"
  def archive("cloak"), do: RegentsWeb.Cloak.releases_url()

  def archive(product) when product in ~w(techtree patchbay autolaunch keyfleet),
    do: "/#{product}/changelog"

  def archive(_product), do: nil

  @doc "The complete release notes for a product as Markdown."
  @spec markdown(String.t()) :: String.t() | nil
  def markdown(product) do
    case List.keyfind(@products, product, 0) do
      {_slug, label} ->
        links =
          Enum.map_join(products(), " · ", fn {slug, name} -> "[#{name}](#{path(slug)})" end)

        notes = Enum.map_join(releases(product), "\n\n", &release_markdown/1)

        archive_link = if url = archive(product), do: "\n[Older changes](#{url})\n", else: ""

        """
        # #{label} changelog

        #{links}

        #{notes}
        """ <> archive_link

      nil ->
        nil
    end
  end

  defp release_markdown(release) do
    "## #{release.title}\n\n#{release.date} · #{release.version}\n\n#{release.summary}" <>
      note_list("Improvements", release.improvements) <>
      note_list("Fixes", release.fixes)
  end

  defp note_list(_heading, []), do: ""

  defp note_list(heading, notes) do
    "\n\n### #{heading}\n\n" <> Enum.map_join(notes, "\n", &"- #{&1}")
  end
end
