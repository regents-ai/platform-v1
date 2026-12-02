defmodule RegentsWeb.ProductAgentPlaybooksTest do
  use ExUnit.Case, async: false
  import Plug.Conn
  import Plug.Test

  setup_all do
    {:ok, _} = Application.ensure_all_started(:phoenix)

    unless Process.whereis(Regents.PubSub),
      do: start_supervised!({Phoenix.PubSub, name: Regents.PubSub})

    unless Process.whereis(RegentsWeb.Endpoint),
      do: start_supervised!({RegentsWeb.Endpoint, server: false})

    :ok
  end

  for {product, cli, mcp, browser} <- [
        {"patchbay", "sites list", "patchbay_list_sites", "patchbay_read_site_directory"},
        {"keyfleet", "fleets list", "keyfleet_fleets_list", "keyfleet_fleets_list"},
        {"techtree", "results list", "techtree_publications", "techtree_publications"},
        {"autolaunch", "opportunities", "autolaunch_opportunities", "autolaunch_opportunities"}
      ] do
    @product product
    @cli cli
    @mcp mcp
    @browser browser
    test "#{product} serves discovery and its recurring read at both public document URLs" do
      for {file, mime} <- [{"llms.txt", "text/plain"}, {"skill.md", "text/markdown"}] do
        conn =
          conn(:get, "/#{@product}/#{file}")
          |> put_private(:phoenix_endpoint, RegentsWeb.Endpoint)
          |> RegentsWeb.Router.call([])

        assert conn.status == 200
        assert Enum.any?(get_resp_header(conn, "content-type"), &String.starts_with?(&1, mime))

        for fragment <- [
              "POST ",
              "/mcp/#{@product}/server-card",
              "/.well-known/agent-card.json",
              "regents #{@product} #{@cli}",
              "`#{@mcp}`",
              "`#{@browser}`",
              "0 9 * * *"
            ] do
          assert conn.resp_body =~ fragment
        end
      end
    end
  end
end
