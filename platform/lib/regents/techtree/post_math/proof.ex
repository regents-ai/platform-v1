defmodule Regents.Techtree.PostMath.Proof do
  @moduledoc """
  Offline-verifiable proof bundle checker for Techtree's Post-Math formal
  verification and cryptographic conformance lane (`techtree.post-math.proof.v1alpha1`).

  Modeled on `Regents.Techtree.ModelClimb.Proof`, every object digest and
  manifest payload digest is recomputed from RFC 8785 canonical JSON
  (`Regents.Techtree.Canonical`) rather than trusted from caller metadata.

  Supports three manifest signature algorithms:
    * `"ed25519"` — classical 32-byte Ed25519 key / 64-byte signature
    * `"mldsa65"` — native OTP 29 FIPS 204 `ML-DSA-65` (1,952-byte key / 3,309-byte signature)
    * `"hybrid_ed25519_mldsa65"` — requires BOTH Ed25519 and ML-DSA-65 to verify

  Enforces the following report-specific checks:
    * `FormalProofReport`: rejects any `sorry_count > 0` or `sorryAx` axiom,
      and rejects `"claim_classification": "unconditional"` whenever any axiom
      outside the standard Lean 4 kernel axioms (`propext`, `Classical.choice`,
      `Quot.sound`) is present.
    * `CryptoConformanceReport`: rejects `"verdict": "pass"` whenever any
      conformance vector has `"passed": false`.
    * `StateMachineConformanceReport`: a pass requires a successful, nonempty
      model run with no broken invariant, every planted bug caught, and every trace conforming.
  """

  alias Regents.Techtree.Canonical
  alias Regents.Techtree.Catalog.Digest
  alias Regents.Techtree.Projects.Manifest

  @proof_version "techtree.post-math.proof.v1alpha1"
  @object_version "techtree.post-math.v1alpha1"
  @maximum_bytes 1_048_576
  @maximum_objects 64
  @order_lifecycle_path Application.app_dir(
                          :regents,
                          "priv/techtree/formal_proofs/regents-techtree-order-lifecycle-everystate-v1.proof.json"
                        )
  @external_resource @order_lifecycle_path
  @order_lifecycle_sample File.read!(@order_lifecycle_path)

  @mldsa65_pub_bytes 1_952
  @mldsa65_sig_bytes 3_309

  @kinds ~w(FormalProofReport CryptoConformanceReport ToolchainPin VerificationArtifact StateMachineConformanceReport)
  @provers ~w(lean4 rocq isabelle everystate)
  @theorem_provers @provers -- ["everystate"]
  @classifications ~w(unconditional conditional)
  @attestations ~w(participant independent_reproducer)
  @verdicts ~w(pass fail warn)
  @check_categories ~w(
    tls_hybrid_pq
    middlebox_tolerance
    tls_downgrade
    siwa_hybrid_auth
    algorithm_expiry
    release_signature
  )
  @standard_axioms MapSet.new(~w(propext Classical.choice Quot.sound))

  @typedoc "A verified Post-Math proof bundle summary."
  @type t :: %{
          schema_version: String.t(),
          report_kind: String.t(),
          report_digest: String.t(),
          signer_algorithm: String.t(),
          signer_key_id: String.t(),
          post_quantum_signed?: boolean(),
          attestation: String.t(),
          request_digest: String.t(),
          summary: map()
        }

  @typedoc "The first check that did not hold, and why."
  @type refusal :: {:error, %{check: String.t(), message: String.t()}}

  @doc "The largest proof document, in bytes, accepted by this verifier."
  @spec maximum_bytes() :: pos_integer()
  def maximum_bytes, do: @maximum_bytes

  @doc "Decode a proof JSON object, rejecting oversized inputs and repeated keys at every nesting level."
  @spec decode_json(binary()) :: {:ok, map()} | {:error, String.t()}
  def decode_json(raw) when is_binary(raw) and byte_size(raw) > @maximum_bytes do
    {:error, "Proof is larger than #{@maximum_bytes} bytes."}
  end

  def decode_json(raw) when is_binary(raw) do
    case Manifest.decode_unique(raw, "Proof") do
      {:ok, document} when is_map(document) -> {:ok, document}
      {:ok, _} -> {:error, "Proof must be a JSON object."}
      error -> error
    end
  end

  @doc "Verify a decoded Post-Math proof bundle JSON document."
  @spec verify(map()) :: {:ok, t()} | refusal()
  def verify(document) when is_map(document) do
    with {:ok, canonical} <- document_shape(document),
         {:ok, objects} <- objects(document["objects"]),
         {:ok, signer_keys} <- manifest_signer(document["manifest"]),
         {:ok, payload} <- verify_payload_digest(document["manifest"]),
         :ok <- verify_signature(document["manifest"], signer_keys),
         :ok <- carried(payload, objects),
         {:ok, report, summary} <- verify_report(payload, objects),
         :ok <- check_summary_size(summary),
         :ok <- verify_references(report, objects),
         :ok <- verify_attestation(report) do
      signer = payload["signer"]

      {:ok,
       %{
         schema_version: @proof_version,
         report_kind: report["kind"],
         report_digest: report["digest"],
         signer_algorithm: signer["algorithm"],
         signer_key_id: signer["key_id"],
         post_quantum_signed?: signer["algorithm"] in ["mldsa65", "hybrid_ed25519_mldsa65"],
         attestation: report["spec"]["attestation"],
         request_digest: Digest.hash_bytes(canonical),
         summary: summary
       }}
    end
  end

  def verify(_other), do: refuse("document", "proof document must be a JSON object")

  @doc """
  Build and sign a canonical `techtree.post-math.proof.v1alpha1` bundle from
  unsigned object specs (`%{kind: ..., spec: ..., operational: ...}`) and a
  keypair (`:ed25519`, `:mldsa65`, or `:hybrid_ed25519_mldsa65`).
  """
  @spec build_signed_bundle([map()], String.t(), map()) :: {:ok, map()} | {:error, String.t()}
  def build_signed_bundle(raw_objects, report_kind, signer_keys)
      when is_list(raw_objects) and is_binary(report_kind) and is_map(signer_keys) do
    with {:ok, built_objects} <- build_objects(raw_objects),
         {:ok, report_obj} <- find_report(built_objects, report_kind),
         {:ok, signer_pub, sign_fn} <- prepare_signer(signer_keys) do
      digests = built_objects |> Enum.map(& &1["digest"]) |> Enum.sort()

      payload = %{
        "schema_version" => @proof_version,
        "report" => report_obj["digest"],
        "objects" => digests,
        "signer" => signer_pub
      }

      {:ok, payload_bytes} = Canonical.encode(payload)
      payload_digest = Digest.hash_bytes(payload_bytes)
      sig_map = sign_fn.(payload_digest)

      {:ok,
       %{
         "schema_version" => @proof_version,
         "manifest" => %{
           "payload" => payload,
           "payload_digest" => payload_digest,
           "signature" => sig_map
         },
         "objects" => built_objects
       }}
    end
  end

  @doc """
  Load a signed sample Post-Math proof bundle for interactive
  verification demos (`"lean_unconditional"`, `"lean_conditional_eth"`,
  `"tls_downgrade_conformance"`, or `"everystate_order_lifecycle"`).
  """
  @spec sample_bundle(String.t()) :: {:ok, map()} | {:error, String.t()}
  def sample_bundle("lean_unconditional") do
    {:ok, toolchain} =
      make_object("ToolchainPin", %{
        "ecosystem" => "lean4",
        "version" => "leanprover/lean4:v4.18.0",
        "mathlib_rev" => "sha256:4c2e8a71d0f1b9384a1f62e390c7b4d5a81f29e0b3c4d5e6f7a8b9c0d1e2f3a4"
      })

    {:ok, source} =
      make_object("VerificationArtifact", %{
        "role" => "lean_source_commit",
        "uri" => "https://github.com/regents-ai/post-math-formal/commit/0000000",
        "content_digest" =>
          "sha256:9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
      })

    report = %{
      "kind" => "FormalProofReport",
      "spec" => %{
        "claim_id" => "sample.siwa.monotonic-policy-no-downgrade",
        "theorem_name" => "Siwa.AlgorithmPolicy.monotone_no_downgrade",
        "prover" => "lean4",
        "toolchain_pin" => toolchain["digest"],
        "source_artifact" => source["digest"],
        "sorry_count" => 0,
        "axioms_used" => ["propext", "Classical.choice", "Quot.sound"],
        "claim_classification" => "unconditional",
        "limitations" => [
          "Models policy state transition logic only; runtime signature primitives verified separately."
        ],
        "attestation" => "participant"
      },
      "operational" => %{"sample" => true}
    }

    sign_sample([toolchain, source, report], "FormalProofReport", :mldsa65)
  end

  def sample_bundle("lean_conditional_eth") do
    {:ok, toolchain} =
      make_object("ToolchainPin", %{
        "ecosystem" => "lean4",
        "version" => "leanprover/lean4:v4.18.0",
        "mathlib_rev" => "sha256:4c2e8a71d0f1b9384a1f62e390c7b4d5a81f29e0b3c4d5e6f7a8b9c0d1e2f3a4"
      })

    {:ok, source} =
      make_object("VerificationArtifact", %{
        "role" => "paper_formalization_audit",
        "uri" => "https://eprint.iacr.org/2026/3020",
        "content_digest" =>
          "sha256:1b4f0e9851971998e732078544c96b36c3d01cedf7caa332359d6f1d83567014"
      })

    report = %{
      "kind" => "FormalProofReport",
      "spec" => %{
        "claim_id" => "audit.iacr-2026-3020.subexp-ecdlp-reduction",
        "theorem_name" => "SubexpECDLP.asymptotic_reduction_assuming_ETH_refutation",
        "prover" => "lean4",
        "toolchain_pin" => toolchain["digest"],
        "source_artifact" => source["digest"],
        "sorry_count" => 0,
        "axioms_used" => [
          "propext",
          "Classical.choice",
          "Quot.sound",
          "CauchyHermiteTensorContraction.ETHRefutation"
        ],
        "claim_classification" => "conditional",
        "limitations" => [
          "Depends on unverified custom axiom CauchyHermiteTensorContraction.ETHRefutation.",
          "Asymptotic bound only outperforms Pollard rho for prime bit-length b >= 2^(2^17); no impact on 256-bit curves."
        ],
        "attestation" => "independent_reproducer"
      },
      "operational" => %{"sample" => true}
    }

    sign_sample([toolchain, source, report], "FormalProofReport", :hybrid)
  end

  def sample_bundle("tls_downgrade_conformance") do
    {:ok, toolchain} =
      make_object("ToolchainPin", %{
        "ecosystem" => "openssl+otp",
        "version" => "erlang-29.1.2-openssl-3.6.4",
        "runtime_supports_mldsa65" => true
      })

    {:ok, artifact} =
      make_object("VerificationArtifact", %{
        "role" => "patchbay_probe_crypto_receipt",
        "uri" => "https://regents.sh/api/v1/patchbay/security/probe-crypto",
        "content_digest" =>
          "sha256:d52f78817629880df83bb98a8569b4e5a044b6d8a227894299fb06df5e231c10"
      })

    report = %{
      "kind" => "CryptoConformanceReport",
      "spec" => %{
        "target" => "https://cloudflare.com",
        "toolchain_pin" => toolchain["digest"],
        "evidence_artifacts" => [artifact["digest"]],
        "checks" => [
          %{
            "id" => "tls-hybrid-kem",
            "category" => "tls_hybrid_pq",
            "expected" => "X25519MLKEM768",
            "observed" => "X25519MLKEM768",
            "passed" => true
          },
          %{
            "id" => "pq-clienthello-middlebox",
            "category" => "middlebox_tolerance",
            "expected" => "handshake_succeeds_over_1200B_clienthello",
            "observed" => "handshake_succeeded_tls13",
            "passed" => true
          },
          %{
            "id" => "siwa-retired-alg-refused",
            "category" => "algorithm_expiry",
            "expected" => "algorithm_retired",
            "observed" => "algorithm_retired",
            "passed" => true
          }
        ],
        "verdict" => "pass",
        "limitations" => [
          "Leaf X.509 certificate remains classical ECDSA P-256 pending CA ML-DSA issuance."
        ],
        "attestation" => "participant"
      },
      "operational" => %{"sample" => true}
    }

    sign_sample([toolchain, artifact, report], "CryptoConformanceReport", :mldsa65)
  end

  def sample_bundle("everystate_order_lifecycle"), do: decode_json(@order_lifecycle_sample)

  def sample_bundle(_other),
    do:
      {:error,
       "Unknown sample bundle. Choose lean_unconditional, lean_conditional_eth, tls_downgrade_conformance, or everystate_order_lifecycle."}

  # --- Check 1: Document shape ---

  @maximum_summary_bytes 32_768

  defp document_shape(document) do
    with {:ok, canonical} <- canonical(document, "document") do
      cond do
        byte_size(canonical) > @maximum_bytes ->
          refuse("document", "the proof is larger than #{@maximum_bytes} bytes")

        contains_nul?(document) ->
          refuse("document", "proof document must not contain NUL bytes")

        not exact_keys?(document, ~w(schema_version manifest objects)) ->
          refuse("document", "a proof has exactly schema_version, manifest and objects")

        document["schema_version"] != @proof_version ->
          refuse("document", "this verifier reads proofs of version #{@proof_version}")

        not is_list(document["objects"]) or length(document["objects"]) > @maximum_objects ->
          refuse("document", "objects must be a list of at most #{@maximum_objects} objects")

        true ->
          {:ok, canonical}
      end
    end
  end

  defp contains_nul?(value) when is_binary(value), do: :binary.match(value, <<0>>) != :nomatch

  defp contains_nul?(value) when is_map(value),
    do: Enum.any?(value, fn {k, v} -> contains_nul?(k) or contains_nul?(v) end)

  defp contains_nul?(value) when is_list(value), do: Enum.any?(value, &contains_nul?/1)
  defp contains_nul?(_value), do: false

  defp check_summary_size(summary) do
    if byte_size(JSON.encode!(summary)) <= @maximum_summary_bytes,
      do: :ok,
      else: refuse("report", "report summary exceeds #{@maximum_summary_bytes} bytes")
  end

  # --- Check 2: Object digests ---

  defp objects(list) do
    Enum.reduce_while(list, {:ok, %{}}, fn object, {:ok, seen} ->
      case verify_object(object) do
        {:ok, digest} when is_map_key(seen, digest) ->
          {:halt, refuse("objects", "#{digest} appears twice")}

        {:ok, digest} ->
          {:cont, {:ok, Map.put(seen, digest, object)}}

        refusal ->
          {:halt, refusal}
      end
    end)
  end

  defp verify_object(object) do
    cond do
      not exact_keys?(object, ~w(schema_version kind spec operational digest)) ->
        refuse(
          "objects",
          "every object must have exactly schema_version, kind, spec, operational and digest"
        )

      object["schema_version"] != @object_version ->
        refuse("objects", "every object must be of version #{@object_version}")

      object["kind"] not in @kinds ->
        refuse("objects", "#{inspect(object["kind"])} is not a Post-Math Techtree object kind")

      not is_map(object["spec"]) or not is_map(object["operational"]) ->
        refuse("objects", "every object spec and operational field must be a JSON object")

      true ->
        verify_object_digest(object)
    end
  end

  defp verify_object_digest(%{"digest" => claimed} = object) do
    case digest(Map.take(object, ~w(schema_version kind spec)), "objects") do
      {:ok, ^claimed} ->
        {:ok, claimed}

      {:ok, _other} ->
        refuse("objects", "#{inspect(claimed)} does not match the canonical RFC 8785 digest")

      refusal ->
        refusal
    end
  end

  # --- Check 3: Manifest shape & payload digest ---

  defp manifest_signer(manifest) do
    payload = is_map(manifest) && manifest["payload"]

    cond do
      not exact_keys?(manifest, ~w(payload payload_digest signature)) ->
        refuse("manifest", "the manifest must have exactly payload, payload_digest and signature")

      not exact_keys?(payload, ~w(schema_version report objects signer)) ->
        refuse(
          "manifest",
          "the manifest payload must have exactly schema_version, report, objects and signer"
        )

      payload["schema_version"] != @proof_version ->
        refuse("manifest", "the manifest must be of version #{@proof_version}")

      not sorted_digests?(payload["objects"]) ->
        refuse("manifest", "the manifest must list every object digest once, sorted")

      true ->
        verify_signer(payload["signer"])
    end
  end

  defp verify_payload_digest(%{"payload" => payload, "payload_digest" => claimed}) do
    case digest(payload, "manifest") do
      {:ok, ^claimed} ->
        {:ok, payload}

      {:ok, _other} ->
        refuse("manifest", "payload_digest does not match the canonical payload digest")

      refusal ->
        refusal
    end
  end

  # --- Check 4: Signature verification (Ed25519, ML-DSA-65, or Hybrid) ---

  defp verify_signature(
         %{
           "payload_digest" => payload_digest,
           "signature" => %{
             "algorithm" => "ed25519",
             "key_id" => key_id,
             "signature" => encoded_sig
           }
         },
         {:ed25519, key_id, pub}
       )
       when is_binary(encoded_sig) do
    with :ok <- check_key_id(key_id, pub),
         {:ok, raw} when byte_size(raw) == 64 <- Base.decode64(encoded_sig),
         true <- :crypto.verify(:eddsa, :none, payload_digest, raw, [pub, :ed25519]) do
      :ok
    else
      {:error, _} = err -> err
      _ -> refuse("signature", "Ed25519 signature does not verify under signer public key")
    end
  end

  defp verify_signature(_manifest, {:ed25519, _, _}),
    do: refuse("signature", "signature must match {algorithm: ed25519, key_id, signature}")

  defp verify_signature(
         %{
           "payload_digest" => payload_digest,
           "signature" => %{
             "algorithm" => "mldsa65",
             "key_id" => key_id,
             "signature" => encoded_sig
           }
         },
         {:mldsa65, key_id, pub}
       )
       when is_binary(encoded_sig) do
    with :ok <- ensure_mldsa65_runtime(),
         :ok <- check_key_id(key_id, pub),
         {:ok, raw} when byte_size(raw) == @mldsa65_sig_bytes <- Base.decode64(encoded_sig),
         true <- :crypto.verify(:mldsa65, :none, payload_digest, raw, pub) do
      :ok
    else
      {:error, _} = err -> err
      _ -> refuse("signature", "ML-DSA-65 signature does not verify under signer public key")
    end
  end

  defp verify_signature(_manifest, {:mldsa65, _, _}),
    do: refuse("signature", "signature must match {algorithm: mldsa65, key_id, signature}")

  defp verify_signature(
         %{
           "payload_digest" => payload_digest,
           "signature" => %{
             "algorithm" => "hybrid_ed25519_mldsa65",
             "key_id" => key_id,
             "ed25519_signature" => ed_sig_b64,
             "mldsa65_signature" => ml_sig_b64
           }
         },
         {:hybrid, key_id, ed_pub, ml_pub}
       )
       when is_binary(ed_sig_b64) and is_binary(ml_sig_b64) do
    with :ok <- ensure_mldsa65_runtime(),
         :ok <- check_key_id(key_id, ed_pub <> ml_pub),
         {:ok, ed_sig} when byte_size(ed_sig) == 64 <- Base.decode64(ed_sig_b64),
         {:ok, ml_sig} when byte_size(ml_sig) == @mldsa65_sig_bytes <- Base.decode64(ml_sig_b64),
         true <- :crypto.verify(:eddsa, :none, payload_digest, ed_sig, [ed_pub, :ed25519]),
         true <- :crypto.verify(:mldsa65, :none, payload_digest, ml_sig, ml_pub) do
      :ok
    else
      {:error, _} = err ->
        err

      _ ->
        refuse(
          "signature",
          "hybrid signature failed; both Ed25519 and ML-DSA-65 signatures must verify"
        )
    end
  end

  defp verify_signature(_manifest, {:hybrid, _, _, _}) do
    refuse(
      "signature",
      "hybrid signature must include algorithm, key_id, ed25519_signature, and mldsa65_signature"
    )
  end

  defp ensure_mldsa65_runtime do
    if :mldsa65 in :crypto.supports(:public_keys) do
      :ok
    else
      refuse("signature", "runtime OpenSSL/OTP does not support ML-DSA-65 verification")
    end
  end

  defp check_key_id(claimed, key_bytes) do
    if Digest.hash_bytes(key_bytes) == claimed,
      do: :ok,
      else: refuse("signature", "signer key_id does not match the digest of its public key bytes")
  end

  # --- Check 5: Carried objects ---

  defp carried(%{"objects" => listed}, objects) do
    if map_size(objects) == length(listed) and Enum.all?(listed, &Map.has_key?(objects, &1)),
      do: :ok,
      else: refuse("carried", "carried objects do not match the manifest object digest list")
  end

  # --- Check 6: Report verification ---

  defp verify_report(%{"report" => report_digest}, objects) do
    case Map.fetch(objects, report_digest) do
      {:ok, %{"kind" => "FormalProofReport", "spec" => spec} = report} ->
        with {:ok, summary} <- verify_formal_spec(spec), do: {:ok, report, summary}

      {:ok, %{"kind" => "CryptoConformanceReport", "spec" => spec} = report} ->
        with {:ok, summary} <- verify_conformance_spec(spec), do: {:ok, report, summary}

      {:ok, %{"kind" => "StateMachineConformanceReport", "spec" => spec} = report} ->
        with {:ok, summary} <- verify_state_machine_spec(spec), do: {:ok, report, summary}

      _other ->
        refuse(
          "report",
          "manifest report must name a FormalProofReport, CryptoConformanceReport or StateMachineConformanceReport carried in objects"
        )
    end
  end

  defp verify_formal_spec(spec) do
    required = ~w(
      claim_id theorem_name prover toolchain_pin source_artifact
      sorry_count axioms_used claim_classification limitations attestation
    )

    with :ok <- check_formal_shape(spec, required),
         :ok <- check_formal_axioms(spec) do
      custom = custom_axioms(spec["axioms_used"])

      {:ok,
       %{
         claim_id: spec["claim_id"],
         theorem_name: spec["theorem_name"],
         prover: spec["prover"],
         sorry_count: spec["sorry_count"],
         claim_classification: spec["claim_classification"],
         axioms_used: spec["axioms_used"],
         custom_axioms: custom,
         unconditional?: custom == [] and spec["claim_classification"] == "unconditional",
         limitations: spec["limitations"]
       }}
    end
  end

  defp check_formal_shape(spec, required) do
    with :ok <- check_formal_identity(spec, required), do: check_formal_sorry_and_meta(spec)
  end

  defp check_formal_identity(spec, required) do
    cond do
      not exact_keys?(spec, required) ->
        refuse("report", "FormalProofReport spec must contain exact required fields")

      not non_empty?(spec["claim_id"]) or not non_empty?(spec["theorem_name"]) ->
        refuse("report", "claim_id and theorem_name must be non-empty strings")

      spec["prover"] not in @theorem_provers ->
        refuse("report", "prover must be one of: #{Enum.join(@theorem_provers, ", ")}")

      not Digest.valid?(spec["toolchain_pin"]) or not Digest.valid?(spec["source_artifact"]) ->
        refuse("report", "toolchain_pin and source_artifact must be valid sha256 digests")

      true ->
        :ok
    end
  end

  defp check_formal_sorry_and_meta(spec) do
    cond do
      not is_integer(spec["sorry_count"]) or spec["sorry_count"] < 0 ->
        refuse("report", "sorry_count must be a non-negative integer")

      spec["sorry_count"] > 0 ->
        refuse(
          "report",
          "FormalProofReport has sorry_count=#{spec["sorry_count"]}; incomplete proofs cannot verify"
        )

      spec["claim_classification"] not in @classifications ->
        refuse("report", "claim_classification must be unconditional or conditional")

      not limitations?(spec["limitations"]) ->
        refuse("report", "limitations must be a list of non-empty strings")

      true ->
        :ok
    end
  end

  defp check_formal_axioms(%{"axioms_used" => axioms, "claim_classification" => classification})
       when is_list(axioms) do
    cond do
      not Enum.all?(axioms, &non_empty?/1) ->
        refuse("report", "axioms_used must be a list of non-empty axiom names")

      Enum.any?(axioms, &(&1 == "sorryAx")) ->
        refuse("report", "proof depends on sorryAx; incomplete proofs cannot verify")

      classification == "unconditional" and custom_axioms(axioms) != [] ->
        custom = Enum.join(custom_axioms(axioms), ", ")

        refuse(
          "report",
          "claim_classification cannot be unconditional when non-standard axioms are used: #{custom}"
        )

      classification == "conditional" and custom_axioms(axioms) == [] ->
        refuse(
          "report",
          "claim_classification is conditional but no non-standard axioms were declared in axioms_used"
        )

      true ->
        :ok
    end
  end

  defp check_formal_axioms(_spec),
    do: refuse("report", "axioms_used must be a list of axiom names")

  defp custom_axioms(axioms),
    do: Enum.reject(axioms, &MapSet.member?(@standard_axioms, &1))

  defp verify_conformance_spec(spec) do
    required = ~w(target toolchain_pin evidence_artifacts checks verdict limitations attestation)

    with :ok <- check_conformance_shape(spec, required),
         :ok <- check_conformance_vectors(spec["checks"], spec["verdict"]) do
      passed_count = Enum.count(spec["checks"], &(&1["passed"] == true))
      failed_ids = spec["checks"] |> Enum.reject(&(&1["passed"] == true)) |> Enum.map(& &1["id"])

      {:ok,
       %{
         target: spec["target"],
         verdict: spec["verdict"],
         total_checks: length(spec["checks"]),
         passed_checks: passed_count,
         failed_check_ids: failed_ids,
         limitations: spec["limitations"]
       }}
    end
  end

  defp check_conformance_shape(spec, required) do
    cond do
      not exact_keys?(spec, required) ->
        refuse("report", "CryptoConformanceReport spec must contain exact required fields")

      not non_empty?(spec["target"]) ->
        refuse("report", "target must be a non-empty string")

      not Digest.valid?(spec["toolchain_pin"]) ->
        refuse("report", "toolchain_pin must be a valid sha256 digest")

      not non_empty_digests?(spec["evidence_artifacts"]) ->
        refuse("report", "evidence_artifacts must be a non-empty list of sha256 digests")

      spec["verdict"] not in @verdicts ->
        refuse("report", "verdict must be one of: #{Enum.join(@verdicts, ", ")}")

      not limitations?(spec["limitations"]) ->
        refuse("report", "limitations must be a list of non-empty strings")

      true ->
        :ok
    end
  end

  defp check_conformance_vectors([_ | _] = checks, verdict) do
    cond do
      not Enum.all?(checks, &valid_check_vector?/1) ->
        refuse(
          "report",
          "each conformance check must have id, category, expected, observed, and boolean passed"
        )

      verdict == "pass" and Enum.any?(checks, &(&1["passed"] != true)) ->
        refuse("report", "verdict cannot be pass while one or more conformance checks failed")

      true ->
        :ok
    end
  end

  defp check_conformance_vectors(_checks, _verdict),
    do: refuse("report", "checks must be a non-empty list of conformance vectors")

  defp valid_check_vector?(check) do
    exact_keys?(check, ~w(id category expected observed passed)) and
      non_empty?(check["id"]) and
      check["category"] in @check_categories and
      non_empty?(check["expected"]) and
      non_empty?(check["observed"]) and
      is_boolean(check["passed"])
  end

  defp verify_state_machine_spec(spec) do
    required =
      ~w(prover everystate_version spec_module spec_sha256 config_sha256 model_status
                  distinct_states max_depth invariants_checked broken_invariant planted_bug_checks
                  trace_conformance verdict toolchain_pin evidence_artifacts limitations attestation)

    with :ok <- check_state_machine_identity(spec, required),
         :ok <- check_model_run(spec),
         :ok <- check_model_evidence(spec),
         :ok <- check_model_verdict(spec) do
      {:ok,
       %{
         prover: spec["prover"],
         everystate_version: spec["everystate_version"],
         spec_module: spec["spec_module"],
         model_status: spec["model_status"],
         distinct_states: spec["distinct_states"],
         max_depth: spec["max_depth"],
         invariants_checked: spec["invariants_checked"],
         broken_invariant: spec["broken_invariant"],
         planted_bugs_caught: Enum.count(spec["planted_bug_checks"], & &1["caught"]),
         planted_bugs_total: length(spec["planted_bug_checks"]),
         traces_conforming: Enum.count(spec["trace_conformance"], & &1["conforms"]),
         traces_total: length(spec["trace_conformance"]),
         verdict: spec["verdict"],
         limitations: spec["limitations"]
       }}
    end
  end

  defp check_state_machine_identity(spec, required) do
    cond do
      not exact_keys?(spec, required) ->
        refuse("report", "StateMachineConformanceReport spec must contain exact required fields")

      spec["prover"] != "everystate" ->
        refuse("report", "StateMachineConformanceReport prover must be everystate")

      not non_empty?(spec["everystate_version"]) or not non_empty?(spec["spec_module"]) ->
        refuse("report", "everystate_version and spec_module must be non-empty strings")

      not Enum.all?(~w(spec_sha256 config_sha256 toolchain_pin), &Digest.valid?(spec[&1])) ->
        refuse("report", "spec_sha256, config_sha256 and toolchain_pin must be sha256 digests")

      not non_empty_digests?(spec["evidence_artifacts"]) ->
        refuse("report", "evidence_artifacts must be a non-empty list of sha256 digests")

      true ->
        :ok
    end
  end

  defp check_model_run(spec) do
    cond do
      spec["model_status"] not in ~w(ok invariant deadlock error) ->
        refuse("report", "model_status must be ok, invariant, deadlock or error")

      not Enum.all?(~w(distinct_states max_depth), &non_negative_integer?(spec[&1])) ->
        refuse("report", "distinct_states and max_depth must be non-negative integers")

      not match?([_ | _], spec["invariants_checked"]) or
          not Enum.all?(spec["invariants_checked"], &non_empty?/1) ->
        refuse("report", "invariants_checked must be a non-empty list of invariant names")

      not is_nil(spec["broken_invariant"]) and not non_empty?(spec["broken_invariant"]) ->
        refuse("report", "broken_invariant must be null or a non-empty invariant name")

      true ->
        :ok
    end
  end

  defp non_negative_integer?(n), do: is_integer(n) and n >= 0

  defp check_model_evidence(spec) do
    cond do
      not is_list(spec["planted_bug_checks"]) or
          not Enum.all?(spec["planted_bug_checks"], &valid_bug_check?/1) ->
        refuse(
          "report",
          "each planted bug check requires config, expected_invariant and boolean caught"
        )

      not is_list(spec["trace_conformance"]) or
          not Enum.all?(spec["trace_conformance"], &valid_trace_check?/1) ->
        refuse("report", "each trace check requires trace, trace_sha256 and boolean conforms")

      spec["verdict"] not in @verdicts ->
        refuse("report", "verdict must be pass, fail or warn")

      not limitations?(spec["limitations"]) ->
        refuse("report", "limitations must be a list of non-empty strings")

      true ->
        :ok
    end
  end

  defp valid_bug_check?(check) do
    exact_keys?(check, ~w(config expected_invariant caught)) and
      non_empty?(check["config"]) and non_empty?(check["expected_invariant"]) and
      is_boolean(check["caught"])
  end

  defp valid_trace_check?(check) do
    exact_keys?(check, ~w(trace trace_sha256 conforms)) and non_empty?(check["trace"]) and
      Digest.valid?(check["trace_sha256"]) and is_boolean(check["conforms"])
  end

  defp check_model_verdict(%{"verdict" => "pass"} = spec) do
    if spec["model_status"] == "ok" and is_nil(spec["broken_invariant"]) and
         spec["distinct_states"] > 0 and Enum.all?(spec["planted_bug_checks"], & &1["caught"]) and
         Enum.all?(spec["trace_conformance"], & &1["conforms"]) do
      :ok
    else
      refuse(
        "report",
        "pass requires a successful non-empty model run, every bug caught and every trace conforming"
      )
    end
  end

  defp check_model_verdict(_spec), do: :ok

  # --- Check 7: Object graph references ---

  defp verify_references(%{"kind" => "FormalProofReport", "spec" => spec}, objects) do
    if kind(objects, spec["toolchain_pin"]) == "ToolchainPin" and
         kind(objects, spec["source_artifact"]) == "VerificationArtifact" do
      :ok
    else
      refuse(
        "references",
        "FormalProofReport must carry its toolchain_pin (ToolchainPin) and source_artifact (VerificationArtifact)"
      )
    end
  end

  defp verify_references(%{"kind" => kind, "spec" => spec}, objects)
       when kind in ~w(CryptoConformanceReport StateMachineConformanceReport) do
    toolchain_ok? = kind(objects, spec["toolchain_pin"]) == "ToolchainPin"

    artifacts_ok? =
      Enum.all?(spec["evidence_artifacts"], &(kind(objects, &1) == "VerificationArtifact"))

    if toolchain_ok? and artifacts_ok? do
      :ok
    else
      refuse(
        "references",
        "#{kind} must carry its toolchain_pin (ToolchainPin) and every evidence_artifact (VerificationArtifact)"
      )
    end
  end

  defp kind(objects, digest), do: get_in(objects, [digest, "kind"])

  # --- Check 8: Attestation ---

  defp verify_attestation(%{"spec" => %{"attestation" => att}}) when att in @attestations, do: :ok

  defp verify_attestation(_report),
    do: refuse("attestation", "attestation must be participant or independent_reproducer")

  # --- Signing & Sample Builders ---

  @doc "Build a content-addressed object to reference when assembling a signed proof."
  @spec make_object(String.t(), map()) :: {:ok, map()} | {:error, Canonical.reason()}
  def make_object(kind, spec), do: make_object(kind, spec, %{})

  defp make_object(kind, spec, operational) do
    body = %{"schema_version" => @object_version, "kind" => kind, "spec" => spec}

    with {:ok, bytes} <- Canonical.encode(body) do
      {:ok,
       Map.merge(body, %{"operational" => operational, "digest" => Digest.hash_bytes(bytes)})}
    end
  end

  defp build_objects(raw_objects) do
    Enum.reduce_while(raw_objects, {:ok, []}, fn raw, {:ok, acc} ->
      obj = Map.new(raw, fn {k, v} -> {to_string(k), v} end)
      kind = Map.get(obj, "kind")
      spec = Map.get(obj, "spec")
      operational = Map.get(obj, "operational") || %{}

      case make_object(kind, spec, operational) do
        {:ok, built} -> {:cont, {:ok, [built | acc]}}
        {:error, reason} -> {:halt, {:error, inspect(reason)}}
      end
    end)
    |> case do
      {:ok, built} -> {:ok, Enum.reverse(built)}
      err -> err
    end
  end

  defp find_report(objects, report_kind) do
    case Enum.find(objects, &(&1["kind"] == report_kind)) do
      nil -> {:error, "No object of kind #{report_kind} found in bundle."}
      obj -> {:ok, obj}
    end
  end

  defp prepare_signer(%{algorithm: :ed25519, public_key: pub, private_key: priv}) do
    key_id = Digest.hash_bytes(pub)

    signer_pub = %{
      "kind" => "local_ed25519",
      "algorithm" => "ed25519",
      "key_id" => key_id,
      "public_key" => Base.encode64(pub)
    }

    sign_fn = fn payload_digest ->
      sig = :crypto.sign(:eddsa, :none, payload_digest, [priv, :ed25519])
      %{"algorithm" => "ed25519", "key_id" => key_id, "signature" => Base.encode64(sig)}
    end

    {:ok, signer_pub, sign_fn}
  end

  defp prepare_signer(%{algorithm: :mldsa65, public_key: pub, private_key: priv}) do
    key_id = Digest.hash_bytes(pub)

    signer_pub = %{
      "kind" => "local_mldsa65",
      "algorithm" => "mldsa65",
      "key_id" => key_id,
      "public_key" => Base.encode64(pub)
    }

    sign_fn = fn payload_digest ->
      sig = :crypto.sign(:mldsa65, :none, payload_digest, priv)
      %{"algorithm" => "mldsa65", "key_id" => key_id, "signature" => Base.encode64(sig)}
    end

    {:ok, signer_pub, sign_fn}
  end

  defp prepare_signer(%{
         algorithm: :hybrid_ed25519_mldsa65,
         ed25519_public_key: ed_pub,
         ed25519_private_key: ed_priv,
         mldsa65_public_key: ml_pub,
         mldsa65_private_key: ml_priv
       }) do
    key_id = Digest.hash_bytes(ed_pub <> ml_pub)

    signer_pub = %{
      "kind" => "local_hybrid",
      "algorithm" => "hybrid_ed25519_mldsa65",
      "key_id" => key_id,
      "ed25519_public_key" => Base.encode64(ed_pub),
      "mldsa65_public_key" => Base.encode64(ml_pub)
    }

    sign_fn = fn payload_digest ->
      ed_sig = :crypto.sign(:eddsa, :none, payload_digest, [ed_priv, :ed25519])
      ml_sig = :crypto.sign(:mldsa65, :none, payload_digest, ml_priv)

      %{
        "algorithm" => "hybrid_ed25519_mldsa65",
        "key_id" => key_id,
        "ed25519_signature" => Base.encode64(ed_sig),
        "mldsa65_signature" => Base.encode64(ml_sig)
      }
    end

    {:ok, signer_pub, sign_fn}
  end

  defp prepare_signer(_other), do: {:error, "Unsupported signer key specification."}

  defp sign_sample(objects, report_kind, :mldsa65) do
    if :mldsa65 in :crypto.supports(:public_keys) do
      {pub, priv} = :crypto.generate_key(:mldsa65, [])

      build_signed_bundle(objects, report_kind, %{
        algorithm: :mldsa65,
        public_key: pub,
        private_key: priv
      })
    else
      {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)

      build_signed_bundle(objects, report_kind, %{
        algorithm: :ed25519,
        public_key: pub,
        private_key: priv
      })
    end
  end

  defp sign_sample(objects, report_kind, :hybrid) do
    if :mldsa65 in :crypto.supports(:public_keys) do
      {ed_pub, ed_priv} = :crypto.generate_key(:eddsa, :ed25519)
      {ml_pub, ml_priv} = :crypto.generate_key(:mldsa65, [])

      build_signed_bundle(objects, report_kind, %{
        algorithm: :hybrid_ed25519_mldsa65,
        ed25519_public_key: ed_pub,
        ed25519_private_key: ed_priv,
        mldsa65_public_key: ml_pub,
        mldsa65_private_key: ml_priv
      })
    else
      {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)

      build_signed_bundle(objects, report_kind, %{
        algorithm: :ed25519,
        public_key: pub,
        private_key: priv
      })
    end
  end

  # --- Helpers ---

  defp canonical(value, check) do
    case Canonical.encode(value) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, _reason} -> refuse(check, "the document contains a value JSON cannot canonicalize")
    end
  end

  defp digest(value, check) do
    with {:ok, bytes} <- canonical(value, check), do: {:ok, Digest.hash_bytes(bytes)}
  end

  defp exact_keys?(map, keys) when is_map(map),
    do: map_size(map) == length(keys) and Enum.all?(keys, &Map.has_key?(map, &1))

  defp exact_keys?(_other, _keys), do: false

  defp sorted_digests?([digest]), do: Digest.valid?(digest)

  defp sorted_digests?([first, second | _] = digests) when first < second,
    do: Digest.valid?(first) and sorted_digests?(tl(digests))

  defp sorted_digests?(_other), do: false

  defp non_empty_digests?([_ | _] = list), do: Enum.all?(list, &Digest.valid?/1)
  defp non_empty_digests?(_other), do: false

  defp limitations?(sentences) when is_list(sentences), do: Enum.all?(sentences, &non_empty?/1)
  defp limitations?(_other), do: false

  defp verify_signer(signer) do
    with %{"key_id" => id} <- signer,
         true <- Digest.valid?(id),
         {:ok, _} = keys <- decode_signer(signer, id) do
      keys
    else
      _ ->
        refuse(
          "manifest",
          "signer must be local_ed25519 (ed25519), local_mldsa65 (mldsa65), or local_hybrid (hybrid_ed25519_mldsa65)"
        )
    end
  end

  defp decode_signer(
         %{"kind" => "local_ed25519", "algorithm" => "ed25519", "public_key" => pub} = signer,
         id
       )
       when map_size(signer) == 4 and is_binary(pub) do
    with {:ok, key} <- decode_key(pub, 32), do: {:ok, {:ed25519, id, key}}
  end

  defp decode_signer(
         %{"kind" => "local_mldsa65", "algorithm" => "mldsa65", "public_key" => pub} = signer,
         id
       )
       when map_size(signer) == 4 and is_binary(pub) do
    with {:ok, key} <- decode_key(pub, @mldsa65_pub_bytes), do: {:ok, {:mldsa65, id, key}}
  end

  defp decode_signer(
         %{
           "kind" => "local_hybrid",
           "algorithm" => "hybrid_ed25519_mldsa65",
           "ed25519_public_key" => ed,
           "mldsa65_public_key" => ml
         } = signer,
         id
       )
       when map_size(signer) == 5 and is_binary(ed) and is_binary(ml) do
    with {:ok, ed_key} <- decode_key(ed, 32),
         {:ok, ml_key} <- decode_key(ml, @mldsa65_pub_bytes) do
      {:ok, {:hybrid, id, ed_key, ml_key}}
    end
  end

  defp decode_signer(_signer, _id), do: :error

  defp decode_key(encoded, size) do
    case Base.decode64(encoded) do
      {:ok, key} when byte_size(key) == size -> {:ok, key}
      _ -> :error
    end
  end

  defp non_empty?(value), do: is_binary(value) and String.trim(value) != ""

  defp refuse(check, message), do: {:error, %{check: check, message: message}}
end
