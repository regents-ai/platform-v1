defmodule RegentsWeb.Techtree.FormalProofsController do
  @moduledoc """
  Public HTTP JSON API for Techtree's d/acc Formal Verification & Cryptographic
  Conformance Registry (`/api/v1/techtree/formal-proofs`).
  """

  use RegentsWeb, :controller

  alias Regents.Limits
  alias Regents.Techtree.PostMath.{Proof, Registry}
  alias RegentsWeb.ClientAddress

  def index(conn, params) do
    all_proofs = Registry.list()

    proofs =
      Registry.filter(all_proofs,
        prover: params["prover"],
        kind: params["kind"],
        post_quantum_only: params["post_quantum_only"]
      )

    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> json(%{
      schema_version: "techtree.post-math.registry.v1alpha1",
      summary: Registry.summary(all_proofs),
      proofs: proofs
    })
  end

  def show(conn, %{"digest" => digest}) do
    case Registry.get(digest) do
      {:ok, %{entry: entry, bundle: bundle}} ->
        conn
        |> put_resp_header("access-control-allow-origin", "*")
        |> json(%{
          verified: true,
          proof: entry,
          bundle: bundle
        })

      :error ->
        conn
        |> put_status(:not_found)
        |> json(%{
          error: %{
            code: "formal_proof_not_found",
            message: "No verified formal proof bundle matches that report_digest.",
            hint: "Call GET /api/v1/techtree/formal-proofs to list available digests."
          }
        })
    end
  end

  def create(conn, params) do
    case Limits.spend(:techtree_formal_proof_submits, ClientAddress.tag(conn)) do
      :ok ->
        submit_proof(conn, params)

      :limited ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("retry-after", "60")
        |> json(%{
          error: %{
            code: "rate_limited",
            message: "Formal proof submission rate limit reached (30/minute)."
          }
        })
    end
  end

  defp submit_proof(conn, params) do
    with {:ok, body} <- request_params(conn, params),
         {:ok, doc} <- decode_proof_param(body),
         {:ok, entry, status} <- Registry.submit(doc) do
      http_status = if status == :created, do: :created, else: :ok

      conn
      |> put_resp_header("access-control-allow-origin", "*")
      |> put_status(http_status)
      |> json(%{verified: true, status: Atom.to_string(status), proof: entry})
    else
      {:error, message} when is_binary(message) -> refusal(conn, "document", message)
      {:error, %{check: check, message: message}} -> refusal(conn, check, message)
    end
  end

  defp refusal(conn, check, message) do
    status =
      case check do
        "read_only" -> :forbidden
        "capacity" -> :service_unavailable
        _ -> :unprocessable_entity
      end

    conn
    |> put_status(status)
    |> json(%{
      verified: false,
      error: %{
        code: "proof_verification_failed",
        check: check,
        message: message,
        hint:
          "Check the reported field, ensure each JSON key appears once, and verify the bundle digests and signature."
      }
    })
  end

  # Plug has already decoded JSON bodies. Use the retained bytes so duplicate
  # keys in a direct bundle or its envelope are still visible.
  defp request_params(conn, params) do
    with raw when is_binary(raw) and raw != "" <- conn.assigns[:raw_body],
         [type | _] <- get_req_header(conn, "content-type"),
         {:ok, "application", subtype, _} <- Plug.Conn.Utils.content_type(type),
         true <- subtype == "json" or String.ends_with?(subtype, "+json") do
      Proof.decode_json(raw)
    else
      _ -> {:ok, params}
    end
  end

  defp decode_proof_param(%{"document" => inner}) when is_map(inner), do: {:ok, inner}
  defp decode_proof_param(%{"document" => raw}) when is_binary(raw), do: Proof.decode_json(raw)
  defp decode_proof_param(%{"schema_version" => _} = params), do: {:ok, params}
  defp decode_proof_param(_params), do: {:error, "proof document must be a JSON object"}
end
