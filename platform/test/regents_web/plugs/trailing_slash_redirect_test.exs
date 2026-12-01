defmodule RegentsWeb.Plugs.TrailingSlashRedirectTest do
  use ExUnit.Case, async: false

  import Plug.Conn
  import Plug.Test

  alias RegentsWeb.Endpoint
  alias RegentsWeb.Plugs.NoTrailingSlash

  @redirect_paths [
    {"/keyfleet/", "/keyfleet"},
    {"/patchbay/", "/patchbay"},
    {"/techtree/", "/techtree"},
    {"/autolaunch/", "/autolaunch"},
    {"/cloak/", "/cloak"},
    {"/keyfleet/trading/", "/keyfleet/trading"},
    {"/docs/keyfleet/", "/docs/keyfleet"},
    {"/keyfleet/about/", "/keyfleet/about"},
    {"/app/", "/app"},
    {"/start/", "/start"}
  ]

  setup_all do
    {:ok, _} = Application.ensure_all_started(:phoenix)

    children =
      if(Process.whereis(Regents.PubSub), do: [], else: [{Phoenix.PubSub, name: Regents.PubSub}]) ++
        if(Process.whereis(Regents.RateLimiter), do: [], else: [Regents.RateLimiter]) ++
        if(Process.whereis(RegentsWeb.Endpoint),
          do: [],
          else: [{RegentsWeb.Endpoint, server: false}]
        )

    case children do
      [] ->
        :ok

      list ->
        {:ok, sup} = Supervisor.start_link(list, strategy: :one_for_one)

        on_exit(fn ->
          try do
            if Process.alive?(sup), do: Supervisor.stop(sup)
          catch
            :exit, _ -> :ok
          end
        end)

        :ok
    end
  end

  defp isolated_conn(method, path) do
    octet = rem(System.unique_integer([:positive]), 250) + 1
    %{conn(method, path) | remote_ip: {10, 240, 1, octet}}
  end

  describe "canonical 301 trailing-slash redirects" do
    test "GET and HEAD on valid page routes return 301 to canonical path without trailing slash" do
      for {source, expected_location} <- @redirect_paths, method <- [:get, :head] do
        conn =
          isolated_conn(method, source)
          |> put_req_header("accept", "text/html")
          |> Endpoint.call(Endpoint.init([]))

        assert conn.status == 301,
               "expected 301 for #{String.upcase(to_string(method))} #{source}, got #{conn.status}"

        assert get_resp_header(conn, "location") == [expected_location]
        assert conn.halted
      end
    end

    test "preserves query strings on GET and HEAD redirects" do
      for method <- [:get, :head] do
        conn =
          isolated_conn(method, "/keyfleet/?utm_source=chatgpt.com")
          |> put_req_header("accept", "text/html")
          |> Endpoint.call(Endpoint.init([]))

        assert conn.status == 301
        assert get_resp_header(conn, "location") == ["/keyfleet?utm_source=chatgpt.com"]
        assert conn.halted
      end
    end

    test "GET with Accept: text/markdown redirects with 301 and Vary: Accept, then target serves markdown" do
      for {source, expected_location} <- [
            {"/keyfleet/?utm_source=chatgpt.com", "/keyfleet?utm_source=chatgpt.com"},
            {"/docs/keyfleet/", "/docs/keyfleet"},
            {"/keyfleet/about/", "/keyfleet/about"},
            {"/patchbay/", "/patchbay"}
          ] do
        redirect_conn =
          isolated_conn(:get, source)
          |> put_req_header("accept", "text/markdown")
          |> Endpoint.call(Endpoint.init([]))

        assert redirect_conn.status == 301
        assert get_resp_header(redirect_conn, "location") == [expected_location]

        assert redirect_conn
               |> get_resp_header("vary")
               |> Enum.any?(&String.contains?(String.downcase(&1), "accept"))

        followed =
          isolated_conn(:get, expected_location)
          |> put_req_header("accept", "text/markdown")
          |> Endpoint.call(Endpoint.init([]))

        assert followed.status == 200
        assert [ct | _] = get_resp_header(followed, "content-type")
        assert String.starts_with?(ct, "text/markdown")
      end
    end

    test "root path / passes through untouched" do
      conn =
        isolated_conn(:get, "/")
        |> put_req_header("accept", "text/markdown")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      assert get_resp_header(conn, "location") == []
    end
  end

  describe "404 preservation, API invariants, and open-redirect defenses" do
    test "genuinely missing trailing-slash pages return 404 through the endpoint and raise NoRouteError in the plug" do
      for path <- [
            "/definitely-missing-page/",
            "/definitely-missing-page/?utm_source=chatgpt.com"
          ] do
        assert_raise Phoenix.Router.NoRouteError, fn ->
          isolated_conn(:get, path)
          |> NoTrailingSlash.call(NoTrailingSlash.init([]))
        end

        conn =
          isolated_conn(:get, path)
          |> put_req_header("accept", "text/html")
          |> Endpoint.call(Endpoint.init([]))

        assert conn.status == 404
        assert get_resp_header(conn, "location") == []
      end
    end

    test "API trailing-slash paths return 404 JSON through the endpoint" do
      conn =
        isolated_conn(:get, "/api/v1/health/")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 404
      assert get_resp_header(conn, "location") == []
      assert [ct | _] = get_resp_header(conn, "content-type")
      assert String.starts_with?(ct, "application/json")
    end

    test "API, MCP, A2A, well-known, live, phoenix, and asset trailing-slash paths still raise NoRouteError" do
      blocked = [
        "/api/v1/health/",
        "/api/",
        "/mcp/server-card/",
        "/mcp/",
        "/patchbay/chatgpt/mcp/",
        "/a2a/v1/",
        "/.well-known/agent-card.json/",
        "/live/",
        "/phoenix/",
        "/assets/app.css/"
      ]

      for path <- blocked do
        assert_raise Phoenix.Router.NoRouteError, fn ->
          conn(:get, path)
          |> NoTrailingSlash.call(NoTrailingSlash.init([]))
        end
      end
    end

    test "non-GET/HEAD methods on trailing-slash paths still raise NoRouteError" do
      for method <- [:post, :put, :patch, :delete] do
        assert_raise Phoenix.Router.NoRouteError, fn ->
          conn(method, "/keyfleet/")
          |> NoTrailingSlash.call(NoTrailingSlash.init([]))
        end
      end
    end

    test "protocol-relative, double-slash, backslash, and control-char paths are never redirected" do
      unsafe_paths = [
        "//evil.com/",
        "///evil.com/",
        "//keyfleet/",
        "/keyfleet//",
        "/keyfleet//trading/",
        "/\\evil.com/",
        "/keyfleet\\/",
        "/keyfleet/\r\n/"
      ]

      for path <- unsafe_paths do
        conn = %{conn(:get, "/") | request_path: path}

        assert_raise Phoenix.Router.NoRouteError, fn ->
          NoTrailingSlash.call(conn, NoTrailingSlash.init([]))
        end
      end

      unsafe_query_conn = %{
        conn(:get, "/keyfleet/")
        | query_string: "utm_source=ok\r\nX-Injected: bad"
      }

      assert_raise Phoenix.Router.NoRouteError, fn ->
        NoTrailingSlash.call(unsafe_query_conn, NoTrailingSlash.init([]))
      end
    end
  end
end
