defmodule RegentsWeb.Techtree.FormalProofsController do
  @moduledoc """
  Public HTTP JSON API for Techtree's d/acc Formal Verification & Cryptographic
  Conformance Registry (`/api/v1/techtree/formal-proofs`).
  """

  use RegentsWeb, :controller

  alias Regents.Limits
  alias Regents.Techtree.PostMath.Registry
  alias RegentsWeb.ClientAddress

  def index(conn, params) do
    proofs =
      Registry.list(
        prover: params["prover"],
        kind: params["kind"],
        post_quantum_only: params["post_quantum_only"]
      )

    conn
    |> put_resp_header("access-control-allow-origin", "*")
    |> json(%{
      schema_version: "techtree.post-math.registry.v1alpha1",
      summary: Registry.summary(),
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
    case Limits.spend(:patchbay_stack_checks, ClientAddress.tag(conn)) do
      :ok ->
        submit_proof(conn, decode_proof_param(params))

      :limited ->
        conn
        |> put_status(:too_many_requests)
        |> put_resp_header("retry-after", "60")
        |> json(%{
          error: %{
            code: "rate_limited",
            message: "Formal proof submission rate limit reached (60/minute)."
          }
        })
    end
  end

  defp submit_proof(conn, doc) do
    case Registry.submit(doc) do
      {:ok, entry, status} ->
        http_status = if status == :created, do: :created, else: :ok

        conn
        |> put_resp_header("access-control-allow-origin", "*")
        |> put_status(http_status)
        |> json(%{
          verified: true,
          status: Atom.to_string(status),
          proof: entry
        })

      {:error, %{check: check, message: message}} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{
          verified: false,
          error: %{
            code: "proof_verification_failed",
            check: check,
            message: message,
            hint:
              "Ensure RFC 8785 digests, Ed25519/ML-DSA-65 signature, sorry_count=0, and standard axioms match."
          }
        })
    end
  end

  defp decode_proof_param(%{"document" => inner}) when is_map(inner), do: inner

  defp decode_proof_param(%{"document" => raw}) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, map} when is_map(map) -> map
      _ -> nil
    end
  end

  defp decode_proof_param(%{"schema_version" => _} = params), do: params
  defp decode_proof_param(_params), do: nil
end
