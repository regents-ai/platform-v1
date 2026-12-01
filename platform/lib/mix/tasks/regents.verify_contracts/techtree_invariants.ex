defmodule Mix.Tasks.Regents.VerifyContracts.TechtreeInvariants do
  @moduledoc """
  Formal exhaustive BFS state-space model checker and git-history-mined
  shrinking property tests for Techtree Uplift Factory (`Factory.Order`,
  `Projects.Package`, `AccountOrdersController.parse_runbook`, and
  `AgentBodyReader`). Executed on every `mix regents.verify_contracts` run
  with zero database requirement.
  """

  use Boundary, classify_to: Mix.Tasks.Regents.VerifyContracts

  alias Regents.Techtree.Catalog.Digest
  alias Regents.Techtree.Factory
  alias Regents.Techtree.PostMath.Proof
  alias Regents.Techtree.Projects.Package
  alias RegentsWeb.Techtree.AccountOrdersController

  @doc "Runs all formal state-space proofs and shrinking property suites."
  @spec run() :: [String.t()]
  def run do
    check_everystate_bundles() ++
      check_wasm_worker_csp() ++
      check_state_machine_bfs() ++
      check_runbook_properties() ++
      check_format_error_zero_leaks() ++
      check_intake_archive_properties() ++
      check_delivery_package_properties() ++
      check_body_reader_auth_cap()
  end

  defp check_wasm_worker_csp do
    worker_csp = RegentsWeb.Endpoint.wasm_worker_static_headers()["content-security-policy"] || ""
    default_csp = RegentsWeb.Endpoint.default_static_headers()["content-security-policy"] || ""
    endpoint_src = File.read!("lib/regents_web/endpoint.ex")

    []
    |> maybe_add(
      not valid_worker_csp?(worker_csp),
      "everystate_worker.mjs must allow same-origin WASM fetch & compile in its worker CSP, got: #{inspect(worker_csp)}"
    )
    |> maybe_add(
      default_csp != "default-src 'none'; frame-ancestors 'none'",
      "Non-worker static assets must keep strict default-src 'none' CSP, got: #{inspect(default_csp)}"
    )
    |> maybe_add(
      not worker_static_precedes_root?(endpoint_src),
      "Plug.Static for everystate_worker.mjs must precede the catch-all static plug in endpoint.ex"
    )
  end

  defp valid_worker_csp?(csp),
    do:
      String.contains?(csp, "script-src 'self' 'wasm-unsafe-eval'") and
        String.contains?(csp, "connect-src 'self'")

  defp worker_static_precedes_root?(src) do
    case {:binary.match(src, "only: ~w(everystate_worker.mjs)"),
          :binary.match(src, "only: RegentsWeb.static_paths()")} do
      {{worker_pos, _}, {root_pos, _}} -> worker_pos < root_pos
      _ -> false
    end
  end

  defp maybe_add(errors, true, message), do: [message | errors]
  defp maybe_add(errors, false, _message), do: errors

  defp check_everystate_bundles do
    swarm = "priv/techtree/swarm_verify"

    [
      {"OrderLifecycle", "order-lifecycle", "../formal/techtree/models", "OrderLifecycle.cfg",
       "../formal/techtree/conformance"},
      {"FactorySpendLease", "factory-spend-lease", swarm, "FactorySpendLease.cfg", swarm},
      {"TaskLease", "task-lease", swarm, "TaskLeaseRun.cfg", swarm},
      {"SessionHistoryIsolation", "session-history-isolation", swarm,
       "SessionHistoryIsolation.cfg", swarm}
    ]
    |> Enum.flat_map(&check_everystate_bundle/1)
  end

  defp check_everystate_bundle({model, slug, model_dir, config, trace_dir}) do
    bundle = "priv/techtree/formal_proofs/regents-techtree-#{slug}-everystate-v1.proof.json"

    with {:ok, bytes} <- File.read(bundle),
         {:ok, document} <- Proof.decode_json(bytes),
         {:ok,
          %{
            report_kind: "StateMachineConformanceReport",
            signer_algorithm: "hybrid_ed25519_mldsa65",
            report_digest: digest,
            summary: %{spec_module: ^model, verdict: "pass"}
          }} <- Proof.verify(document) do
      report = Enum.find(document["objects"], &(&1["digest"] == digest))

      spec_errors =
        for {field, file} <- [{"spec_sha256", "#{model}.tla"}, {"config_sha256", config}],
            path = Path.join(model_dir, file),
            not matches_file?(report["spec"][field], path),
            do: "Signed #{model} proof does not match #{path} (#{field})."

      trace_errors =
        for %{"trace" => trace_file, "trace_sha256" => trace_digest} <-
              report["spec"]["trace_conformance"],
            path = Path.join(trace_dir, trace_file),
            not matches_file?(trace_digest, path),
            do: "Signed #{model} proof trace does not match #{path} (#{trace_file})."

      spec_errors ++ trace_errors
    else
      {:error, reason} -> ["Signed #{model} proof failed verification: #{inspect(reason)}"]
      {:ok, _} -> ["Expected a passing hybrid-signed #{model} state machine report."]
    end
  end

  defp matches_file?(digest, path) do
    case File.read(path) do
      {:ok, bytes} -> Digest.hash_bytes(bytes) == digest
      {:error, _reason} -> false
    end
  end

  # ---------------------------------------------------------------------------
  # 1. Exhaustive BFS Formal State-Space Model Checker
  # ---------------------------------------------------------------------------

  defp check_state_machine_bfs do
    legacy = bfs_explore(:legacy)
    hardened = bfs_explore(:hardened)

    Enum.reject(
      [
        unless(legacy.violations >= 4,
          do:
            "Formal BFS model checker is vacuous: legacy model found only #{legacy.violations} violation classes (expected >= 4)"
        ),
        unless(hardened.visited >= 100,
          do:
            "Formal BFS hardened model explored too few states (#{hardened.visited}); check transition generator"
        ),
        if(hardened.first_counterexample != nil,
          do:
            "Formal BFS hardened model counterexample: #{inspect(hardened.first_counterexample)}"
        )
      ],
      &is_nil/1
    )
  end

  defp bfs_explore(mode) do
    initial = %{
      state: :requested,
      has_materials: true,
      quote_expired: false,
      ever_paid: false,
      paid_while_expired: false,
      claim_wins: 0,
      delivered_count: 0,
      delivered_line_ok: true,
      snap_cancel: nil,
      snap_deliver_a: nil,
      snap_deliver_b: nil
    }

    do_bfs(:queue.from_list([{initial, []}]), MapSet.new([initial]), mode, MapSet.new(), nil)
  end

  defp do_bfs(queue, visited, mode, violation_kinds, first_ce) do
    case :queue.out(queue) do
      {:empty, _} ->
        %{
          visited: MapSet.size(visited),
          violations: MapSet.size(violation_kinds),
          violation_kinds: violation_kinds,
          first_counterexample: first_ce
        }

      {{:value, {s, trace}}, rest} ->
        {violation_kinds, first_ce} = record_violations(s, trace, violation_kinds, first_ce)
        {next_queue, next_visited} = enqueue_neighbors(s, trace, mode, rest, visited)
        do_bfs(next_queue, next_visited, mode, violation_kinds, first_ce)
    end
  end

  defp record_violations(s, trace, violation_kinds, first_ce) do
    case state_violations(s) do
      [] ->
        {violation_kinds, first_ce}

      viol ->
        {
          Enum.reduce(viol, violation_kinds, &MapSet.put(&2, &1)),
          first_ce || {viol, Enum.reverse(trace), s}
        }
    end
  end

  defp enqueue_neighbors(s, trace, mode, queue, visited) do
    Enum.reduce(next_transitions(s, mode), {queue, visited}, fn {action, ns}, {q, vis} ->
      if MapSet.member?(vis, ns) do
        {q, vis}
      else
        {:queue.in({ns, [action | trace]}, q), MapSet.put(vis, ns)}
      end
    end)
  end

  defp state_violations(s) do
    []
    |> add_if(s.delivered_count > 0 and not s.delivered_line_ok, :cross_lane_delivery)
    |> add_if(s.ever_paid and s.state in [:cancelled, :expired, :refused], :paid_overwritten)
    |> add_if(s.delivered_count > 1, :orphaned_double_delivery)
    |> add_if(s.paid_while_expired, :paid_on_expired_quote)
    |> add_if(s.claim_wins > 1, :double_claim)
    |> add_if(s.state == :delivered and s.delivered_count != 1, :delivered_count_mismatch)
  end

  defp add_if(list, true, item), do: [item | list]
  defp add_if(list, false, _item), do: list

  defp next_transitions(s, mode) do
    lifecycle_transitions(s, mode) ++
      snapshot_transitions(s) ++
      concurrent_commit_transitions(s, mode)
  end

  defp lifecycle_transitions(s, mode) do
    []
    |> maybe_transition(:check, s.state == :requested, %{s | state: :checking})
    |> maybe_transition(:quote, s.state in [:requested, :checking], %{
      s
      | state: :quoted,
        quote_expired: false
    })
    |> maybe_transition(:clock_expire, s.state == :quoted and not s.quote_expired, %{
      s
      | quote_expired: true
    })
    |> maybe_transition(:expire, s.state == :quoted, %{s | state: :expired})
    |> maybe_transition(:refuse, s.state in [:requested, :checking], %{s | state: :refused})
    |> maybe_transition(
      :mark_paid,
      s.state == :quoted and (mode == :legacy or not s.quote_expired),
      %{
        s
        | state: :paid,
          ever_paid: true,
          paid_while_expired: s.paid_while_expired or s.quote_expired
      }
    )
    |> maybe_transition(:claim, s.state == :paid and s.has_materials, %{
      s
      | state: :running,
        claim_wins: s.claim_wins + 1
    })
    |> maybe_transition(:fail, s.state in [:paid, :running], %{s | state: :failed})
  end

  defp snapshot_transitions(s) do
    []
    |> maybe_transition(
      :snap_cancel,
      is_nil(s.snap_cancel) and s.state in [:requested, :checking, :quoted],
      %{s | snap_cancel: s.state}
    )
    |> maybe_transition(
      :snap_deliver_a,
      is_nil(s.snap_deliver_a) and s.state in [:paid, :running],
      %{s | snap_deliver_a: s.state}
    )
    |> maybe_transition(
      :snap_deliver_b,
      is_nil(s.snap_deliver_b) and s.state in [:paid, :running],
      %{s | snap_deliver_b: s.state}
    )
  end

  defp concurrent_commit_transitions(s, mode) do
    can_cancel? = mode == :legacy or s.state in [:requested, :checking, :quoted]
    can_deliver? = mode == :legacy or (s.state in [:paid, :running] and s.delivered_count == 0)

    []
    |> maybe_transition(
      :commit_cancel,
      not is_nil(s.snap_cancel) and can_cancel?,
      %{s | state: :cancelled, snap_cancel: nil}
    )
    |> maybe_transition(
      :commit_deliver_a,
      not is_nil(s.snap_deliver_a) and can_deliver?,
      %{s | state: :delivered, delivered_count: s.delivered_count + 1, snap_deliver_a: nil}
    )
    |> maybe_transition(
      :commit_deliver_wrong_lane,
      not is_nil(s.snap_deliver_b) and mode == :legacy,
      %{
        s
        | state: :delivered,
          delivered_count: s.delivered_count + 1,
          delivered_line_ok: false,
          snap_deliver_b: nil
      }
    )
    |> maybe_transition(
      :commit_deliver_b,
      not is_nil(s.snap_deliver_b) and can_deliver?,
      %{s | state: :delivered, delivered_count: s.delivered_count + 1, snap_deliver_b: nil}
    )
  end

  defp maybe_transition(acc, _name, false, _next), do: acc
  defp maybe_transition(acc, name, true, next), do: [{name, next} | acc]

  # ---------------------------------------------------------------------------
  # 2. Shrinking Property Tests — Runbook Strictness (Historical Bug: silent coercion)
  # ---------------------------------------------------------------------------

  defp check_runbook_properties do
    rng = :rand.seed_s(:exsss, {2026, 11, 28})
    {valid_errs, rng} = check_valid_runbooks(rng)
    valid_errs ++ check_invalid_runbooks(rng)
  end

  defp check_valid_runbooks(rng) do
    valid_modes = ["supervised", "auto"]
    valid_gpus = ["auto", "L4", "G4", "A100", "H100"]
    valid_tmodes = ["sft", "rl"]

    Enum.reduce(1..60, {[], rng}, fn _i, {errs, r} ->
      {m_i, r} = :rand.uniform_s(2, r)
      {g_i, r} = :rand.uniform_s(5, r)
      {t_i, r} = :rand.uniform_s(2, r)
      {cents, r} = :rand.uniform_s(1_000_001, r)
      {lr_num, r} = :rand.uniform_s(10_000, r)
      {auto_i, r} = :rand.uniform_s(2, r)

      input = %{
        "mode" => Enum.at(valid_modes, m_i - 1),
        "auto_deliver" => auto_i == 1,
        "max_gpu_cents" => cents - 1,
        "default_gpu" => Enum.at(valid_gpus, g_i - 1),
        "default_learning_rate" => lr_num / 10_000.0,
        "default_training_mode" => Enum.at(valid_tmodes, t_i - 1)
      }

      case AccountOrdersController.parse_runbook(input) do
        {:ok, parsed} when is_map(parsed) -> {errs, r}
        other -> {["Valid runbook rejected: #{inspect(input)} -> #{inspect(other)}" | errs], r}
      end
    end)
  end

  defp check_invalid_runbooks(rng) do
    seed_invalid = [
      %{"unknown_key" => 1},
      %{"mode" => "yolo"},
      %{"mode" => 123},
      %{"auto_deliver" => "true"},
      %{"max_gpu_cents" => -1},
      %{"max_gpu_cents" => 1_000_001},
      %{"max_gpu_cents" => "500"},
      %{"default_gpu" => "RTX4090"},
      %{"default_learning_rate" => 0},
      %{"default_learning_rate" => -0.001},
      %{"default_learning_rate" => 1.0001},
      %{"default_learning_rate" => "0.0002"},
      %{"default_training_mode" => "ppo"},
      "not-a-map",
      123,
      ["list"]
    ]

    {fuzzed, _rng} =
      Enum.reduce(1..40, {seed_invalid, rng}, fn idx, {acc, r} ->
        {pick, r} = :rand.uniform_s(4, r)
        {[random_invalid_runbook(pick, idx) | acc], r}
      end)

    for bad <- fuzzed, match?({:ok, _}, AccountOrdersController.parse_runbook(bad)) do
      shrunk = shrink_map(bad, &match?({:ok, _}, AccountOrdersController.parse_runbook(&1)))
      "Invalid runbook silently coerced (shrunk): #{inspect(shrunk)}"
    end
  end

  defp random_invalid_runbook(1, idx), do: %{"extra_#{idx}" => idx, "mode" => "auto"}
  defp random_invalid_runbook(2, idx), do: %{"max_gpu_cents" => -idx}
  defp random_invalid_runbook(3, idx), do: %{"default_learning_rate" => 1.0 + idx / 100.0}
  defp random_invalid_runbook(4, idx), do: %{"default_gpu" => "GPU_#{idx}"}

  defp shrink_map(map, still_fails?) when is_map(map) do
    Enum.find_value(Map.keys(map), map, fn k ->
      smaller = Map.delete(map, k)

      if map_size(smaller) > 0 and still_fails?.(smaller),
        do: shrink_map(smaller, still_fails?),
        else: nil
    end)
  end

  defp shrink_map(other, _still_fails?), do: other

  # ---------------------------------------------------------------------------
  # 3. Zero-Leak Error Formatting (Historical Bug: Ash Bread Crumbs in 422s)
  # ---------------------------------------------------------------------------

  defp check_format_error_zero_leaks do
    samples = [
      %{
        errors: [
          %{field: :lane, message: "is invalid", bread_crumbs: ["Bread Crumbs: Elixir.Ash"]},
          %{errors: [%{field: :package_bytes, message: "sha256 mismatch"}]}
        ]
      },
      %{errors: []},
      :unexpected_atom,
      nil
    ]

    Enum.flat_map(samples, fn err ->
      msg = Factory.format_error(err, "fallback")

      if String.contains?(msg, "Bread Crumbs") or String.contains?(msg, "Elixir.") do
        ["Factory.format_error leaked internals: #{inspect(msg)}"]
      else
        []
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # 4. Single-Pass Tar & Intake Archive Properties (Secrets, PAX, Bombs, Streams)
  # ---------------------------------------------------------------------------

  defp check_intake_archive_properties do
    check_secret_intake_entries() ++
      check_safe_pax_intake() ++
      check_pathological_intake_archives()
  end

  defp check_secret_intake_entries do
    secrets = [
      "a/.env",
      "a/sub/.env.local",
      "a/.envrc",
      "a/id_rsa",
      "a/keys/id_ed25519",
      "a/cert.pem",
      "a/priv.key",
      "a/.git/config",
      "a/.ssh/known_hosts",
      "a/__MACOSX/._SKILL.md",
      "a/.DS_Store",
      "a/._appledouble"
    ]

    secrets
    |> Enum.map(&verify_secret_rejected/1)
    |> Enum.reject(&is_nil/1)
  end

  defp verify_secret_rejected(name) do
    case Package.check_intake_archive(make_tgz([{name, "secret"}])) do
      {:error, msg} ->
        if String.contains?(msg, "sensitive or disallowed"),
          do: nil,
          else: "Intake #{name} failed with unexpected error: #{msg}"

      {:ok, _} ->
        "Intake archive FAILED to reject secret/disallowed entry: #{name}"
    end
  end

  defp check_safe_pax_intake do
    safe_tgz =
      make_tgz([
        {"bundle/.env.example", "FOO=bar\n"},
        {"bundle/.env.sample", "BAR=baz\n"},
        {"bundle/.env.template", "BAZ=qux\n"},
        {"bundle/#{String.duplicate("long_dir_", 14)}/café.json", ~s({"ok":true})}
      ])

    case Package.check_intake_archive(safe_tgz) do
      {:ok, _} -> []
      {:error, msg} -> ["Valid PAX/.env.example intake archive rejected: #{msg}"]
    end
  end

  defp check_pathological_intake_archives do
    raw_tar = make_raw_tar([{"a/SKILL.md", "# Skill\n"}])
    half = div(byte_size(raw_tar), 2)

    multi_gzip =
      :zlib.gzip(binary_part(raw_tar, 0, half)) <>
        :zlib.gzip(binary_part(raw_tar, half, byte_size(raw_tar) - half))

    corrupt_hdr_tar =
      <<Bitwise.bxor(:binary.at(raw_tar, 0), 0xFF),
        binary_part(raw_tar, 1, byte_size(raw_tar) - 1)::binary>>

    pathological = [
      {"multi-stream gzip", multi_gzip},
      {"trailing garbage gzip", :zlib.gzip(raw_tar) <> <<0, 1, 2, 3>>},
      {"duplicate tar path", make_tgz([{"a/SKILL.md", "v1"}, {"a/SKILL.md", "v2"}])},
      {"path traversal", make_tgz([{"a/../evil.txt", "x"}])},
      {"absolute path", make_tgz([{"/etc/passwd", "x"}])},
      {"backslash path", make_tgz([{"a\\b.txt", "x"}])},
      {"symlink entry", :zlib.gzip(make_raw_tar_with_type("a/link", ?2, ""))},
      {"corrupted tar checksum", :zlib.gzip(corrupt_hdr_tar)}
    ]

    for {label, bytes} <- pathological, match?({:ok, _}, Package.check_intake_archive(bytes)) do
      "Package.check_intake_archive accepted pathological archive: #{label}"
    end
  end

  # ---------------------------------------------------------------------------
  # 5. Delivery Package Properties (Lane Integrity, serve/, Fast-Fail, 1-Bit Tamper)
  # ---------------------------------------------------------------------------

  defp check_delivery_package_properties do
    pkg_bytes = build_sample_models_package()
    pkg_sha = Package.sha256(pkg_bytes)

    check_package_assertions(pkg_bytes, pkg_sha) ++
      check_package_bit_flips(pkg_bytes) ++ check_forecasting_packages()
  end

  defp build_sample_models_package do
    files = %{
      "adapter/adapter_config.json" => ~s({"r":16}),
      "adapter/adapter_model.safetensors" => "lora-weights",
      "cases/held-out/c1.json" => ~s({"id":"c1"}),
      "plan/sft.toml" => "[sft]\nsteps=60\n",
      "plan/dataset/train.jsonl" => ~s({"prompt":"a","completion":"b"}\n),
      "report.md" => "# Report\n",
      "rerun/README.md" => "# Rerun\n",
      "rerun/test.json" => ~s({"inference_prompt_mode":"no_skill","source_verified":true}),
      "serve/vllm.sh" => "#!/usr/bin/env bash\n"
    }

    service_package("models", files)
  end

  defp check_forecasting_packages do
    for {license, expected_line, expected_result} <- [
          {"Apache-2.0", :forecasting, :ok},
          {"MIT", :forecasting, :ok},
          {"BSD-3-Clause", :forecasting, :ok},
          {"MIT", :models, "does not match the ordered lane"},
          {"CC-BY-NC-4.0", :forecasting, "license"},
          {"NonCommercial", :forecasting, "license"},
          {nil, :forecasting, "license"}
        ],
        contract = if(license, do: %{"license" => license}, else: %{}),
        receipt = %{"kind" => "forecasting", "signal_contract" => contract},
        bytes =
          service_package("forecasting", %{
            "data/load.csv" => "load",
            "report.md" => "report",
            "rerun/README.md" => "rerun",
            "rerun/test.json" => Jason.encode!(receipt)
          }),
        result = Package.read(bytes, expected_line: expected_line),
        not expected_package_result?(result, expected_result),
        do: "Unexpected forecasting package result for #{inspect(license)} on #{expected_line}."
  end

  defp expected_package_result?({:ok, %{line: :forecasting}}, :ok), do: true

  defp expected_package_result?({:error, message}, substring) when is_binary(substring),
    do: String.contains?(message, substring)

  defp expected_package_result?(_, _), do: false

  defp service_package(line, files) do
    manifest = %{
      "schema" => "uplift-package/2",
      "line" => line,
      "title" => "Contract Check Specialist",
      "job_id" => "11111111-2222-3333-4444-555555555555",
      "created_at" => "2026-11-28T19:00:00Z",
      "success" => "Pass held-out",
      "verdict" => "improved",
      "files" =>
        files
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(fn {p, c} ->
          %{"path" => p, "sha256" => Package.sha256(c), "size_bytes" => byte_size(c)}
        end)
    }

    entries =
      [{"spec-4b/manifest.json", Jason.encode!(manifest)}] ++
        Enum.map(Enum.sort_by(files, &elem(&1, 0)), fn {p, c} -> {"spec-4b/" <> p, c} end)

    make_tgz(entries)
  end

  defp check_package_assertions(pkg_bytes, pkg_sha) do
    Enum.reject(
      [
        assert_valid_models_pkg(pkg_bytes, pkg_sha),
        assert_cross_lane_rejected(pkg_bytes, pkg_sha),
        assert_wrong_sha_rejected(pkg_bytes)
      ],
      &is_nil/1
    )
  end

  defp assert_valid_models_pkg(pkg_bytes, pkg_sha) do
    case Package.read(pkg_bytes, expected_sha256: pkg_sha, expected_line: :models) do
      {:ok, %Package.Verified{line: :models, sha256: ^pkg_sha}} -> nil
      other -> "Valid models+serve uplift-package/2 rejected: #{inspect(other)}"
    end
  end

  defp assert_cross_lane_rejected(pkg_bytes, pkg_sha) do
    case Package.read(pkg_bytes, expected_sha256: pkg_sha, expected_line: :evals) do
      {:error, msg} ->
        if String.contains?(msg, "does not match the ordered lane"),
          do: nil,
          else: "Cross-lane check returned unexpected error: #{msg}"

      {:ok, _} ->
        "Cross-lane invariant VIOLATED: models package accepted for :evals"
    end
  end

  defp assert_wrong_sha_rejected(pkg_bytes) do
    case Package.read(pkg_bytes, expected_sha256: String.duplicate("0", 64)) do
      {:error, _} -> nil
      {:ok, _} -> "Wrong expected_sha256 accepted"
    end
  end

  defp check_package_bit_flips(pkg_bytes) do
    size = byte_size(pkg_bytes)
    rng = :rand.seed_s(:exsss, {42, 99, 7})

    {tamper_errs, _rng} =
      Enum.reduce(1..32, {[], rng}, fn _i, {acc, r} ->
        {pos, r} = :rand.uniform_s(size, r)
        idx = pos - 1

        case Package.read(flip_byte(pkg_bytes, idx)) do
          {:error, _} -> {acc, r}
          {:ok, _} -> {["1-byte tamper at offset #{idx} was ACCEPTED!" | acc], r}
        end
      end)

    tamper_errs
  end

  defp flip_byte(bin, idx) do
    prefix = binary_part(bin, 0, idx)
    byte = Bitwise.bxor(:binary.at(bin, idx), 0x01)
    suffix = binary_part(bin, idx + 1, byte_size(bin) - idx - 1)
    <<prefix::binary, byte, suffix::binary>>
  end

  # ---------------------------------------------------------------------------
  # 6. AgentBodyReader Unauth 171 MiB DoS Guard (Historical Bug)
  # ---------------------------------------------------------------------------

  defp check_body_reader_auth_cap do
    prev = Application.get_env(:regents, :techtree_factory_operator_token)
    Application.put_env(:regents, :techtree_factory_operator_token, "expected-secret-token-xyz")

    try do
      oversized = String.duplicate("a", 12_000)

      bad_headers = [
        nil,
        "",
        "Bearer ",
        "Bearer wrong-token",
        "Basic ZGVtbzpwYXNz",
        "Bearer expected-secret-token-xy"
      ]

      bad_headers
      |> Enum.map(&check_single_bad_auth(&1, oversized))
      |> Enum.reject(&is_nil/1)
    after
      restore_operator_token(prev)
    end
  end

  defp check_single_bad_auth(header, oversized) do
    conn =
      Plug.Test.conn(
        :post,
        "/api/v1/techtree/factory/orders/11111111-2222-3333-4444-555555555555/deliver",
        oversized
      )

    conn = if header, do: Plug.Conn.put_req_header(conn, "authorization", header), else: conn

    case RegentsWeb.Account.AgentBodyReader.read_body(conn, []) do
      {:more, _chunk, _conn} ->
        nil

      {:ok, body, _conn} ->
        "AgentBodyReader allowed #{byte_size(body)} bytes on /deliver with bad auth #{inspect(header)}"
    end
  end

  defp restore_operator_token(nil),
    do: Application.delete_env(:regents, :techtree_factory_operator_token)

  defp restore_operator_token(token),
    do: Application.put_env(:regents, :techtree_factory_operator_token, token)

  # ---------------------------------------------------------------------------
  # Minimal POSIX/PAX tar builder for pure-Elixir self-contained checks
  # ---------------------------------------------------------------------------

  defp make_tgz(entries), do: entries |> make_raw_tar() |> :zlib.gzip()

  defp make_raw_tar(entries) do
    blocks =
      Enum.map(entries, fn {name, content} ->
        if byte_size(name) > 99 do
          pax = pax_record("path", name)

          make_header("PaxHeader", ?x, byte_size(pax)) <>
            pad_block(pax) <>
            make_header(String.slice(name, 0, 99), ?0, byte_size(content)) <> pad_block(content)
        else
          make_header(name, ?0, byte_size(content)) <> pad_block(content)
        end
      end)

    IO.iodata_to_binary([blocks, :binary.copy(<<0>>, 1024)])
  end

  defp make_raw_tar_with_type(name, typeflag, content) do
    IO.iodata_to_binary([
      make_header(name, typeflag, byte_size(content)),
      pad_block(content),
      :binary.copy(<<0>>, 1024)
    ])
  end

  defp pax_record(key, value) do
    body = " #{key}=#{value}\n"
    len = byte_size(body) + length(Integer.digits(byte_size(body) + 3))
    len = if byte_size("#{len}#{body}") == len, do: len, else: len + 1
    "#{len}#{body}"
  end

  defp make_header(name, typeflag, size) do
    name_bin = pad_right(String.slice(name, 0, 100), 100)
    mode = "0000644\0"
    uid = "0000000\0"
    gid = "0000000\0"
    size_oct = (size |> Integer.to_string(8) |> String.pad_leading(11, "0")) <> "\0"
    mtime = "00000000000\0"
    chksum_placeholder = "        "
    linkname = :binary.copy(<<0>>, 100)
    magic = "ustar\0"
    version = "00"
    rest = :binary.copy(<<0>>, 247)

    raw =
      <<name_bin::binary, mode::binary, uid::binary, gid::binary, size_oct::binary, mtime::binary,
        chksum_placeholder::binary, typeflag, linkname::binary, magic::binary, version::binary,
        rest::binary>>

    sum = raw |> :binary.bin_to_list() |> Enum.sum()
    chk = (sum |> Integer.to_string(8) |> String.pad_leading(6, "0")) <> "\0 "

    <<binary_part(raw, 0, 148)::binary, chk::binary, binary_part(raw, 156, 356)::binary>>
  end

  defp pad_right(bin, len) when byte_size(bin) >= len, do: binary_part(bin, 0, len)
  defp pad_right(bin, len), do: bin <> :binary.copy(<<0>>, len - byte_size(bin))

  defp pad_block(<<>>), do: <<>>

  defp pad_block(bin) do
    rem_bytes = rem(byte_size(bin), 512)
    if rem_bytes == 0, do: bin, else: bin <> :binary.copy(<<0>>, 512 - rem_bytes)
  end
end
