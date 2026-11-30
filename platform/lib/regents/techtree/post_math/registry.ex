defmodule Regents.Techtree.PostMath.Registry do
  @moduledoc """
  Public d/acc Formal Verification & Cryptographic Conformance Proof Registry
  for Techtree (`/techtree/formal` and `/api/v1/techtree/formal-proofs`).

  Combines two transparently labeled sources of verified proof bundles, every
  single one checked fail-closed through `Regents.Techtree.PostMath.Proof.verify/1`:

    * `"committed"` — canonical `*.proof.json` bundles committed under
      `priv/techtree/formal_proofs/`, verified on load (tampered files are
      never admitted).
    * `"submitted"` — permissionlessly submitted proof bundles verified live
      through `Proof.verify/1` (RFC 8785 digests, Ed25519 / native `ML-DSA-65`
      / hybrid signatures, `sorry_count = 0`, and standard Lean 4 kernel axiom
      checks) and stored idempotently in a bounded ETS table (`@max_live_entries`)
      keyed by `report_digest`.

  Committed bundles ship permanently in git; live-submitted bundles stay
  available for the current node lifecycle and can be opened as a PR into
  `priv/techtree/formal_proofs/` for permanent inclusion.
  """

  alias Regents.Techtree.Catalog.Digest
  alias Regents.Techtree.PostMath.Proof

  @table :techtree_formal_proof_registry
  @seed_cache_key :__committed_seeds__
  @max_live_entries 200

  @seed_dir Application.app_dir(:regents, "priv/techtree/formal_proofs")
  @seed_paths @seed_dir |> Path.join("*.proof.json") |> Path.wildcard() |> Enum.sort()
  for path <- @seed_paths, do: @external_resource(path)
  @committed_seed_bytes Enum.map(@seed_paths, &File.read!/1)

  @type entry :: %{
          report_digest: String.t(),
          request_digest: String.t(),
          schema_version: String.t(),
          report_kind: String.t(),
          signer_algorithm: String.t(),
          signer_key_id: String.t(),
          post_quantum_signed?: boolean(),
          attestation: String.t(),
          source: String.t(),
          registered_at: String.t(),
          summary: map()
        }

  @doc "Folder containing committed verified `*.proof.json` seed bundles."
  @spec folder() :: Path.t()
  def folder, do: Application.app_dir(:regents, "priv/techtree/formal_proofs")

  @doc "List all verified proofs in the registry, optionally filtered."
  @spec list(keyword()) :: [entry()]
  def list(opts \\ []) do
    prover = normalize_filter(Keyword.get(opts, :prover))
    kind = normalize_filter(Keyword.get(opts, :kind))
    pq_only? = Keyword.get(opts, :post_quantum_only, false) in [true, "true", "1"]

    all_records()
    |> Enum.map(& &1.entry)
    |> Enum.filter(fn entry ->
      matches_prover?(entry, prover) and
        matches_kind?(entry, kind) and
        (not pq_only? or entry.post_quantum_signed?)
    end)
    |> Enum.sort_by(fn entry ->
      {if(entry.source == "committed", do: 0, else: 1), entry.report_digest}
    end)
  end

  @doc "Aggregate summary counters across all verified proofs in the registry."
  @spec summary() :: map()
  def summary do
    entries = list()

    %{
      total_proofs: length(entries),
      committed_count: Enum.count(entries, &(&1.source == "committed")),
      submitted_count: Enum.count(entries, &(&1.source == "submitted")),
      formal_proof_count: Enum.count(entries, &(&1.report_kind == "FormalProofReport")),
      conformance_count: Enum.count(entries, &(&1.report_kind == "CryptoConformanceReport")),
      state_machine_count:
        Enum.count(entries, &(&1.report_kind == "StateMachineConformanceReport")),
      post_quantum_signed_count: Enum.count(entries, & &1.post_quantum_signed?),
      unconditional_count:
        Enum.count(entries, fn e ->
          e.report_kind == "FormalProofReport" and Map.get(e.summary, :unconditional?, false)
        end)
    }
  end

  @doc "Fetch one verified proof entry and its full offline-verifiable JSON bundle by `report_digest`."
  @spec get(String.t()) :: {:ok, %{entry: entry(), bundle: map()}} | :error
  def get(report_digest) when is_binary(report_digest) do
    if Digest.valid?(report_digest) do
      case Enum.find(all_records(), &(&1.entry.report_digest == report_digest)) do
        nil -> :error
        record -> {:ok, record}
      end
    else
      :error
    end
  end

  def get(_other), do: :error

  @doc """
  Permissionlessly verify a `techtree.post-math.proof.v1alpha1` document via
  `Proof.verify/1` and register it idempotently by `report_digest`.
  """
  @spec submit(map()) :: {:ok, entry(), :created | :existing} | Proof.refusal()
  def submit(document) when is_map(document) do
    with {:ok, verified} <- Proof.verify(document) do
      case get(verified.report_digest) do
        {:ok, %{entry: existing}} ->
          {:ok, existing, :existing}

        :error ->
          now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

          entry =
            verified
            |> Map.put(:source, "submitted")
            |> Map.put(:registered_at, now)

          store_live_entry(entry, document)
          {:ok, entry, :created}
      end
    end
  end

  def submit(_other),
    do: {:error, %{check: "document", message: "proof document must be a JSON object"}}

  # --- Internal storage & fail-closed seed loading ---

  defp all_records do
    seeds = committed_seeds()
    seed_digests = MapSet.new(seeds, & &1.entry.report_digest)

    live =
      live_entries()
      |> Enum.reject(&MapSet.member?(seed_digests, &1.entry.report_digest))

    seeds ++ live
  end

  defp committed_seeds do
    ensure_table()

    case :ets.lookup(@table, @seed_cache_key) do
      [{@seed_cache_key, records}] ->
        records

      [] ->
        records = Enum.flat_map(@committed_seed_bytes, &verify_seed_bytes/1)
        :ets.insert(@table, {@seed_cache_key, records})
        records
    end
  end

  defp verify_seed_bytes(bytes) when is_binary(bytes) do
    with {:ok, doc} <- Proof.decode_json(bytes),
         {:ok, verified} <- Proof.verify(doc) do
      entry =
        verified
        |> Map.put(:source, "committed")
        |> Map.put(:registered_at, "2026-11-30T00:00:00Z")

      [%{entry: entry, bundle: doc}]
    else
      _ -> []
    end
  end

  defp live_entries do
    ensure_table()

    @table
    |> :ets.tab2list()
    |> Enum.flat_map(fn
      {{:live, _digest}, _seq, record} -> [record]
      _ -> []
    end)
  end

  defp store_live_entry(entry, bundle) do
    ensure_table()
    seq = System.unique_integer([:monotonic, :positive])
    :ets.insert(@table, {{:live, entry.report_digest}, seq, %{entry: entry, bundle: bundle}})
    prune_live_entries()
    :ok
  end

  defp prune_live_entries do
    rows =
      @table
      |> :ets.tab2list()
      |> Enum.filter(fn
        {{:live, _}, _, _} -> true
        _ -> false
      end)

    excess = length(rows) - @max_live_entries

    if excess > 0 do
      rows
      |> Enum.sort_by(&elem(&1, 1))
      |> Enum.take(excess)
      |> Enum.each(fn {key, _, _} -> :ets.delete(@table, key) end)
    end
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        try do
          :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
        rescue
          ArgumentError -> @table
        end

      tid ->
        tid
    end
  end

  defp normalize_filter(nil), do: nil

  defp normalize_filter(val) when is_binary(val) do
    case String.trim(val) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_filter(_), do: nil

  defp matches_prover?(_entry, nil), do: true
  defp matches_prover?(%{summary: %{prover: p}}, prover), do: p == prover
  defp matches_prover?(_entry, _prover), do: false

  defp matches_kind?(_entry, nil), do: true
  defp matches_kind?(%{report_kind: k}, kind), do: k == kind
end
