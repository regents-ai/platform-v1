defmodule RegentsWeb.Autolaunch.ContractAbiController do
  @moduledoc """
  Publishes committed Autolaunch contract ABI JSON files from `priv/autolaunch/abi/`
  at `/autolaunch/contracts/abi` (JSON index) and `/autolaunch/contracts/abi/:name`
  (individual ABI document). Every served filename is strictly allowlisted at compile
  time from the committed directory.
  """

  use RegentsWeb, :controller

  alias RegentsWeb.PublicResponse

  @abi_dir Application.app_dir(:regents, "priv/autolaunch/abi")
  @abi_files @abi_dir |> Path.join("*.json") |> Path.wildcard() |> Enum.sort()
  for file <- @abi_files, do: @external_resource(file)

  @abis Map.new(@abi_files, fn file ->
          filename = Path.basename(file)
          body = File.read!(file)
          sha256 = Base.encode16(:crypto.hash(:sha256, body), case: :lower)

          {filename,
           %{filename: filename, name: Path.basename(file, ".json"), body: body, sha256: sha256}}
        end)

  @filenames @abis |> Map.keys() |> Enum.sort()

  @doc "Lists all committed Autolaunch ABI filenames."
  def filenames, do: @filenames

  def index(conn, _params) do
    origin = RegentsWeb.Endpoint.url()

    entries =
      Enum.map(@filenames, fn filename ->
        entry = Map.fetch!(@abis, filename)

        %{
          name: entry.name,
          filename: entry.filename,
          url: "#{origin}/autolaunch/contracts/abi/#{entry.filename}",
          sha256: entry.sha256
        }
      end)

    body =
      Jason.encode!(%{
        product: "autolaunch",
        count: length(entries),
        source: "https://github.com/regents-ai/autolaunch",
        abis: entries
      })

    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> PublicResponse.send_cached("application/json", body, nil)
  end

  def show(conn, %{"name" => raw_name}) do
    filename = if String.ends_with?(raw_name, ".json"), do: raw_name, else: raw_name <> ".json"

    case Map.get(@abis, filename) do
      %{body: body} ->
        conn
        |> put_resp_header("access-control-allow-origin", "*")
        |> PublicResponse.send_cached("application/json", body, nil)

      nil ->
        conn
        |> put_status(:not_found)
        |> json(%{
          error: %{
            code: "abi_not_found",
            message: "No Autolaunch contract ABI exists with that name.",
            hint: "Read GET /autolaunch/contracts/abi for the list of published ABI files."
          }
        })
    end
  end
end
