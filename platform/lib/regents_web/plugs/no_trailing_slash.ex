defmodule RegentsWeb.Plugs.NoTrailingSlash do
  @moduledoc """
  Every page and API call has one canonical address without a trailing slash.

  For `GET` and `HEAD` requests to non-root page paths ending in a single `/`,
  if the stripped canonical path is safe (same-origin, no double slashes,
  backslashes, or control characters, and not under API/transport/asset
  prefixes) and matches a registered `GET` route in `RegentsWeb.Router` or a
  public document via `RegentsWeb.Plugs.LaunchGate.document/1`, this plug
  responds with a permanent `301` redirect to the canonical path (preserving
  any query string).

  Every other trailing-slash address raises `Phoenix.Router.NoRouteError`
  (`404`) in the format `RegentAgentAccess.Plug` chose for it.
  """

  @behaviour Plug

  import Plug.Conn

  @non_redirect_prefixes ~w(api mcp a2a .well-known live phoenix assets)

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{request_path: "/"} = conn, _opts), do: conn

  def call(%Plug.Conn{request_path: path} = conn, _opts) do
    if String.ends_with?(path, "/") do
      handle_trailing_slash(conn, path)
    else
      conn
    end
  end

  defp handle_trailing_slash(%Plug.Conn{method: method} = conn, path)
       when method in ["GET", "HEAD"] do
    with {:ok, canonical_path} <- safe_canonical_path(path),
         false <- control_chars?(conn.query_string),
         true <- canonical_route?(canonical_path, conn.host) do
      location =
        case conn.query_string do
          "" -> canonical_path
          query -> canonical_path <> "?" <> query
        end

      conn
      |> put_resp_header("location", location)
      |> send_resp(:moved_permanently, "")
      |> halt()
    else
      _ -> raise Phoenix.Router.NoRouteError, conn: conn, router: RegentsWeb.Router
    end
  end

  defp handle_trailing_slash(conn, _path) do
    raise Phoenix.Router.NoRouteError, conn: conn, router: RegentsWeb.Router
  end

  defp safe_canonical_path(path) do
    canonical_path = String.replace_suffix(path, "/", "")

    cond do
      canonical_path == "" -> :error
      not String.starts_with?(canonical_path, "/") -> :error
      String.contains?(canonical_path, "//") -> :error
      String.ends_with?(canonical_path, "/") -> :error
      String.contains?(canonical_path, "\\") -> :error
      control_chars?(canonical_path) -> :error
      non_redirect_prefix?(canonical_path) -> :error
      true -> {:ok, canonical_path}
    end
  end

  defp non_redirect_prefix?(canonical_path) do
    case String.split(canonical_path, "/", trim: true) do
      ["patchbay", "chatgpt", "mcp" | _] -> true
      [first | _] -> first in @non_redirect_prefixes
      [] -> true
    end
  end

  defp control_chars?(value), do: Regex.match?(~r/[\x00-\x1F\x7F]/, value)

  defp canonical_route?(canonical_path, host) do
    case Phoenix.Router.route_info(RegentsWeb.Router, "GET", canonical_path, host) do
      %{} -> true
      :error -> RegentsWeb.Plugs.LaunchGate.document(canonical_path) != nil
    end
  end
end
