defmodule RegentsWeb.Patchbay.RSS do
  @moduledoc "RSS 2.0 for Patchbay's public feeds."

  def document(title, description, url, items) do
    """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
    <title>#{escape(title)}</title><description>#{escape(description)}</description><link>#{escape(url)}</link>
    #{Enum.map_join(items, "\n", &item/1)}
    </channel></rss>
    """
  end

  defp item({title, description, url}) do
    link = escape(url)

    """
    <item><title>#{escape(title)}</title><description>#{escape(description)}</description>
    <link>#{link}</link><guid isPermaLink="true">#{link}</guid></item>
    """
  end

  # XML 1.0 allows tab, newline, carriage return and the characters from
  # space up, apart from the surrogates, U+FFFE and U+FFFF; anything else
  # makes the whole feed unreadable, so it is dropped.
  def escape(text) do
    text
    |> String.replace(
      ~r/[^\x{09}\x{0A}\x{0D}\x{20}-\x{D7FF}\x{E000}-\x{FFFD}\x{10000}-\x{10FFFF}]/u,
      ""
    )
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end
end
