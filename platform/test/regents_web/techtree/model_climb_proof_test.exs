defmodule RegentsWeb.Techtree.ModelClimbProofTest do
  use ExUnit.Case, async: true

  alias Regents.Techtree.Canonical
  alias Regents.Techtree.Catalog.Digest
  alias Regents.Techtree.ModelClimb.Proof

  @version "techtree.model-climb.proof.v1alpha1"

  setup do
    artifact = object("ModelArtifact", %{})
    benchmark = object("BenchmarkRelease", %{})
    report = object("ModelUpliftReport", report_spec(artifact["digest"], benchmark["digest"]))
    objects = [report, artifact, benchmark]
    {public, private} = :crypto.generate_key(:eddsa, :ed25519)

    payload = %{
      "schema_version" => @version,
      "report" => report["digest"],
      "objects" => Enum.sort(Enum.map(objects, & &1["digest"])),
      "signer" => %{
        "kind" => "local_ed25519",
        "algorithm" => "ed25519",
        "key_id" => Digest.hash_bytes(public),
        "public_key" => Base.encode64(public)
      }
    }

    doc = %{
      "schema_version" => @version,
      "objects" => objects,
      "manifest" => sign(payload, private)
    }

    %{doc: doc, private: private, report: report}
  end

  test "returns the signed report and the canonical bytes and digest of the full request",
       %{doc: doc, report: report} do
    bytes = Canonical.encode!(doc)

    assert Proof.verify(doc) ==
             {:ok,
              %{
                report_digest: report["digest"],
                signer_key_id: doc["manifest"]["payload"]["signer"]["key_id"],
                request_digest: Digest.hash_bytes(bytes),
                results: report["spec"]["results"],
                paired_outcomes: report["spec"]["paired_outcomes"],
                proof: bytes
              }}
  end

  test "rejects an object whose claimed digest differs from its content", %{doc: doc} do
    [report | rest] = doc["objects"]
    changed = put_in(report, ["spec", "results", "outcome"], "regression")
    assert {:error, %{check: "objects"}} = Proof.verify(%{doc | "objects" => [changed | rest]})
  end

  test "rejects a manifest whose payload digest differs from the signed payload", %{doc: doc} do
    changed = put_in(doc, ["manifest", "payload_digest"], Digest.hash_bytes("another payload"))
    assert {:error, %{check: "manifest"}} = Proof.verify(changed)
  end

  test "rejects a properly encoded signature made with a different key", %{doc: doc} do
    {_public, other_private} = :crypto.generate_key(:eddsa, :ed25519)
    changed = Map.put(doc, "manifest", sign(doc["manifest"]["payload"], other_private))
    assert {:error, %{check: "signature"}} = Proof.verify(changed)
  end

  test "refuses an invalid or truncated public key before checking the payload digest", %{
    doc: doc
  } do
    for encoded <- [nil, false, true, 123, [], %{}, "!", Base.encode64(<<0::248>>)] do
      changed = put_in(doc, ["manifest", "payload", "signer", "public_key"], encoded)

      assert {:error, %{check: "manifest", message: "the signer is a local Ed25519 key"}} =
               Proof.verify(changed)
    end

    extra_signer = put_in(doc, ["manifest", "payload", "signer", "extra"], "nope")

    assert {:error, %{check: "manifest", message: "the signer is a local Ed25519 key"}} =
             Proof.verify(extra_signer)
  end

  test "rejects a valid signature when the claimed key ID does not fingerprint its public key",
       %{doc: doc, private: private} do
    payload = put_in(doc["manifest"]["payload"], ["signer", "key_id"], Digest.hash_bytes("other"))
    changed = Map.put(doc, "manifest", sign(payload, private))
    assert {:error, %{check: "signature", message: message}} = Proof.verify(changed)
    assert message =~ "key_id"
  end

  test "requires exactly the objects listed in the signed manifest", %{doc: doc} do
    assert {:error, %{check: "carried"}} = Proof.verify(Map.update!(doc, "objects", &tl/1))

    [report, artifact, benchmark] = doc["objects"]
    other_body = Map.take(artifact, ["schema_version", "kind"]) |> Map.put("spec", Map.put(artifact["spec"], "extra", true))
    other_artifact = Map.merge(other_body, %{"digest" => Digest.hash_bytes(Canonical.encode!(other_body)), "operational" => %{}})

    assert {:error, %{check: "carried"}} =
             Proof.verify(%{doc | "objects" => [report, other_artifact, benchmark]})
  end

  test "rejects a signed manifest and object list that both omit a required artifact",
       %{doc: doc, private: private} do
    [report, artifact, benchmark] = doc["objects"]

    payload =
      Map.update!(doc["manifest"]["payload"], "objects", &List.delete(&1, artifact["digest"]))

    changed = %{doc | "objects" => [report, benchmark], "manifest" => sign(payload, private)}
    assert {:error, %{check: "references"}} = Proof.verify(changed)
  end

  test "requires the signed object list to be sorted and free of duplicates", %{
    doc: doc,
    private: private
  } do
    payload = doc["manifest"]["payload"]
    [first | _] = listed = payload["objects"]

    for invalid <- [[], Enum.reverse(listed), [first | listed], [first, "z-invalid"]] do
      changed = Map.put(doc, "manifest", sign(%{payload | "objects" => invalid}, private))
      assert {:error, %{check: "manifest", message: message}} = Proof.verify(changed)
      assert message =~ "once, sorted"
    end
  end

  test "accepts the maximum canonical size and refuses one more byte", %{doc: doc} do
    [report | rest] = doc["objects"]

    with_padding = fn padding ->
      padded = put_in(report, ["operational", "padding"], padding)
      %{doc | "objects" => [padded | rest]}
    end

    room = Proof.maximum_bytes() - byte_size(Canonical.encode!(with_padding.("")))
    padding = :binary.copy("a", room)
    assert {:ok, _proof} = Proof.verify(with_padding.(padding))

    assert {:error, %{check: "document", message: message}} =
             Proof.verify(with_padding.(padding <> "a"))

    assert message =~ "larger"
  end

  test "refuses unsupported document and object schema versions", %{doc: doc} do
    assert {:error, %{check: "document"}} = Proof.verify(%{doc | "schema_version" => "future"})
    [first | rest] = doc["objects"]
    changed = %{doc | "objects" => [%{first | "schema_version" => "future"} | rest]}
    assert {:error, %{check: "objects"}} = Proof.verify(changed)
  end

  defp sign(payload, private) do
    digest = payload |> Canonical.encode!() |> Digest.hash_bytes()
    signature = :crypto.sign(:eddsa, :none, digest, [private, :ed25519])

    %{
      "payload" => payload,
      "payload_digest" => digest,
      "signature" => %{
        "algorithm" => "ed25519",
        "key_id" => payload["signer"]["key_id"],
        "signature" => Base.encode64(signature)
      }
    }
  end

  defp object(kind, spec) do
    body = %{"schema_version" => "techtree.model-climb.v1alpha1", "kind" => kind, "spec" => spec}
    digest = body |> Canonical.encode!() |> Digest.hash_bytes()
    Map.merge(body, %{"digest" => digest, "operational" => %{}})
  end

  defp report_spec(artifact, benchmark) do
    %{
      "artifact" => artifact,
      "benchmark_release" => benchmark,
      "evaluator_outputs" => [Digest.hash_bytes("evaluation")],
      "paired_outcomes" => %{
        "cases" => 2,
        "positives" => 1,
        "negatives" => 1,
        "both_correct" => 1,
        "base_only_correct" => 0,
        "candidate_only_correct" => 1,
        "neither_correct" => 0
      },
      "uncertainty" => %{
        "method" => "bootstrap",
        "confidence" => 0.95,
        "interval_low" => 0,
        "interval_high" => 1
      },
      "results" => %{
        "execution" => "succeeded",
        "integrity" => "verified",
        "comparison" => "valid",
        "outcome" => "uplift",
        "release_gate" => "pass",
        "attestation" => "participant"
      },
      "limitations" => []
    }
  end
end
