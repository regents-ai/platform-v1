defmodule Regents.Techtree.Factory.ForecastMaterials do
  @moduledoc false

  @leaks ~r/^(future|lead|next|target_next|target_t_plus|label_next)_|_(lead|future)$/i
  @field ~r/\A(?:"((?:[^"]++|"")*)"|([^,"\r\n]*))(,|\r\n|\n|\r|\z)/

  def valid?(csv) when is_binary(csv) do
    with true <- String.valid?(csv),
         {:ok, header, rest} <- row(csv, 0, %{}, :header),
         true <- Enum.all?(~w(timestamp target), &(&1 in Map.values(header))) do
      series(rest, header, %{})
    else
      _ -> false
    end
  end

  def valid?(_), do: false

  defp series("", _, series),
    do: map_size(series) > 0 and Enum.all?(series, fn {_, {count, _}} -> count >= 60 end)

  defp series(csv, header, seen) do
    with {:ok, values, rest} <- row(csv, 0, %{}, header),
         {:ok, updated} <- advance(values, seen) do
      series(rest, header, updated)
    else
      _ -> false
    end
  end

  defp advance(:empty, seen), do: {:ok, seen}

  defp advance(%{"target" => target, "timestamp" => stamp} = row, seen) do
    id = String.trim(row["series_id"] || "")
    {count, previous} = Map.get(seen, id, {0, nil})

    with {_finite, ""} <- Float.parse(String.trim(target)),
         %DateTime{} = time <- timestamp(String.trim(stamp)),
         true <- is_nil(previous) or DateTime.compare(time, previous) == :gt do
      {:ok, Map.put(seen, id, {count + 1, time})}
    else
      _ -> :error
    end
  end

  defp advance(_, _), do: :error

  defp timestamp(<<date::binary-size(10)>>) do
    with {:ok, date} <- Date.from_iso8601(date), do: DateTime.new!(date, ~T[00:00:00], "Etc/UTC")
  end

  defp timestamp(stamp) do
    case DateTime.from_iso8601(stamp) do
      {:ok, date, _} ->
        date

      {:error, :missing_offset} ->
        with {:ok, naive} <- NaiveDateTime.from_iso8601(stamp),
             do: DateTime.from_naive!(naive, "Etc/UTC")

      _ ->
        nil
    end
  end

  # Retain only the three columns used by the check, including for a very wide CSV.
  defp row(bytes, index, acc, columns) do
    with [{0, size}, quoted, plain, {at, count}] <- Regex.run(@field, bytes, return: :index),
         value = field(bytes, quoted, plain),
         {:ok, fields} <- keep(columns, index, value, acc) do
      rest = binary_part(bytes, size, byte_size(bytes) - size)

      case binary_part(bytes, at, count) do
        "," -> row(rest, index + 1, fields, columns)
        _ when size == count and index == 0 and is_map(columns) -> {:ok, :empty, rest}
        _ -> {:ok, fields, rest}
      end
    else
      _ -> :error
    end
  end

  defp keep(:header, index, name, fields) do
    cond do
      Regex.match?(@leaks, String.trim(name)) ->
        :error

      name in ~w(target timestamp series_id) ->
        # Match DictReader's last-wins behavior for duplicate column names.
        fields = Map.reject(fields, fn {_position, previous} -> previous == name end)
        {:ok, Map.put(fields, index, name)}

      true ->
        {:ok, fields}
    end
  end

  defp keep(columns, index, value, fields) do
    case columns[index] do
      nil -> {:ok, fields}
      name -> {:ok, Map.put(fields, name, value)}
    end
  end

  defp field(bytes, {-1, 0}, {start, size}), do: binary_part(bytes, start, size)

  defp field(bytes, {start, size}, _),
    do: bytes |> binary_part(start, size) |> String.replace("\"\"", "\"")
end
