defmodule RegentsWeb.Patchbay.RSS do
  @moduledoc "RSS 2.0 for Patchbay's public feeds."

  def document(title, description, url, items, last_build_date \\ nil) do
    build_tag =
      case format_rfc822(last_build_date) do
        nil -> ""
        formatted -> "<lastBuildDate>#{formatted}</lastBuildDate>"
      end

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0"><channel>
    <title>#{escape(title)}</title><description>#{escape(description)}</description><link>#{escape(url)}</link>#{build_tag}
    #{Enum.map_join(items, "\n", &item/1)}
    </channel></rss>
    """
  end

  defp item({title, description, url}), do: item({title, description, url, nil})

  defp item({title, description, url, pub_date}) do
    link = escape(url)

    pub_tag =
      case format_rfc822(pub_date) do
        nil -> ""
        formatted -> "<pubDate>#{formatted}</pubDate>"
      end

    """
    <item><title>#{escape(title)}</title><description>#{escape(description)}</description>
    <link>#{link}</link><guid isPermaLink="true">#{link}</guid>#{pub_tag}</item>
    """
  end

  @doc "Formats a DateTime, NaiveDateTime, Date, or ISO-8601 string as RFC 822 UTC."
  @spec format_rfc822(DateTime.t() | NaiveDateTime.t() | Date.t() | String.t() | nil) ::
          String.t() | nil
  def format_rfc822(%DateTime{} = dt),
    do: Calendar.strftime(DateTime.shift_zone!(dt, "Etc/UTC"), "%a, %d %b %Y %H:%M:%S GMT")

  def format_rfc822(%NaiveDateTime{} = ndt),
    do: ndt |> DateTime.from_naive!("Etc/UTC") |> format_rfc822()

  def format_rfc822(%Date{} = date),
    do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC") |> format_rfc822()

  def format_rfc822(value) when is_binary(value) do
    trimmed = String.trim(value)

    with {:error, _} <- DateTime.from_iso8601(trimmed),
         {:error, _} <- Date.from_iso8601(trimmed) do
      nil
    else
      {:ok, %DateTime{} = dt, _offset} -> format_rfc822(dt)
      {:ok, %Date{} = date} -> format_rfc822(date)
    end
  end

  def format_rfc822(_other), do: nil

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
