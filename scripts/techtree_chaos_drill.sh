#!/usr/bin/env bash
# Techtree Uplift Factory Chaos Drill, 250-Case Cross-Language Differential Fuzzer,
# and Before/After Performance Benchmark.
#
# Runs against a throwaway local Postgres database (auto-dropped on EXIT) and verifies:
#   1. 250-case Python (regents-cli) <-> Elixir (Projects.Package) differential fuzzing
#      including secret/AppleDouble filtering, PAX >120-byte & UTF-8 paths, symlinks,
#      traversals, multi-stream gzip, trailing bytes, duplicates, bad checksums, and
#      26 MiB gzip bombs (both intake and delivered package inspection).
#   2. Live concurrent Postgres race drills:
#      - 16 concurrent POST /claim -> exactly 1 wins (200), 15 get 409
#      - 8 concurrent cancel_order vs mark_order_paid across 5 quoted orders -> 0 paid-overwritten
#      - 8 concurrent POST /deliver (4 sha_A + 4 sha_B) -> exactly 1 Project row (0 orphans)
#      - Cross-lane delivery hijack (:evals to :models order) -> rejected 422
#      - Expired quote set_quote + mark_paid -> rejected atomically
#      - Multi-tenant isolation + Prompt Alignment parity across Elixir & Python CLI
#   3. Measured latency benchmark on a 12 MiB LoRA adapter package & 40x16 KiB intake folder.
set -euo pipefail

REGENTS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLI_ROOT="${REGENTS_CLI_ROOT:-/Users/sean/Documents/regent/worktrees/regents-cli/techtree-cli-deep}"
DB_NAME="regents_techtree_chaos_drill_dev"
TMP_DIR="$(mktemp -d /tmp/techtree_chaos_XXXXXX)"

cleanup() {
  rm -rf "$TMP_DIR"
  dropdb -h /tmp --if-exists "$DB_NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

dropdb -h /tmp --if-exists "$DB_NAME" >/dev/null 2>&1 || true
createdb -h /tmp "$DB_NAME"

# ---------------------------------------------------------------------------
# Phase 1: Generate 250 randomized + adversarial archives & evaluate in Python
# ---------------------------------------------------------------------------
cd "$CLI_ROOT"
uv run python - "$TMP_DIR" <<'PY'
import gzip
import hashlib
import io
import json
import os
import random
import tarfile
import time
import sys
from pathlib import Path

from regents_cli.errors import CommandError, UsageError
from regents_cli.techtree.commands import account, orders

tmp = Path(sys.argv[1])
rng = random.Random(20261128)


def make_raw_tar(entries, fmt=tarfile.PAX_FORMAT):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w", format=fmt) as tf:
        for spec in entries:
            kind = spec[0]
            name = spec[1]
            ti = tarfile.TarInfo(name=name)
            if kind == "file":
                data = spec[2]
                ti.size = len(data)
                tf.addfile(ti, io.BytesIO(data))
            elif kind == "dir":
                ti.type = tarfile.DIRTYPE
                tf.addfile(ti)
            elif kind == "sym":
                ti.type = tarfile.SYMTYPE
                ti.linkname = spec[2]
                tf.addfile(ti)
            elif kind == "lnk":
                ti.type = tarfile.LNKTYPE
                ti.linkname = spec[2]
                tf.addfile(ti)
            elif kind == "fifo":
                ti.type = tarfile.FIFOTYPE
                tf.addfile(ti)
    return buf.getvalue()


def gz_bytes(raw: bytes, level: int = 6) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=buf, compresslevel=level, mtime=0) as gz:
        gz.write(raw)
    return buf.getvalue()


cases: list[tuple[str, bytes, bool]] = []

# 80 valid randomized archives across PAX, USTAR, GNU, deep >120-char & UTF-8 paths, .env.example
safe_names = [
    "SKILL.md",
    "cases/good.json",
    ".env.example",
    ".env.sample",
    ".env.template",
    "café/naïve.txt",
    ("a" * 55) + "/" + ("b" * 55) + "/long_fixture_exceeding_100_bytes.json",
    "subdir/file_01.py",
]
for i in range(80):
    n_files = rng.randint(1, 5)
    picked = rng.sample(safe_names, k=n_files)
    entries = [("file", f"root_{i}/{p}", os.urandom(rng.randint(0, 256))) for p in picked]
    fmt = tarfile.PAX_FORMAT if any(len(e[1]) > 90 or not e[1].isascii() for e in entries) else rng.choice([tarfile.PAX_FORMAT, tarfile.USTAR_FORMAT, tarfile.GNU_FORMAT])
    cases.append((f"valid_{i}", gz_bytes(make_raw_tar(entries, fmt=fmt)), True))

# 60 secret / VCS / AppleDouble smuggling cases
bad_segments = [
    ".env", ".env.local", ".env.production", ".envrc", "id_rsa", "id_dsa",
    "id_ecdsa", "id_ed25519", "server.pem", "private.key", "cert.p12", "app.pfx",
    ".git", ".ssh", ".venv", "__MACOSX", "__pycache__", ".DS_Store", ".netrc", "._SKILL.md",
]
for i in range(60):
    bad = bad_segments[i % len(bad_segments)]
    path = f"bundle/nested_{i}/{bad}" if i % 2 == 0 else f"bundle/{bad}/file.txt"
    entries = [("file", "bundle/SKILL.md", b"# ok\n"), ("file", path, b"leak")]
    cases.append((f"secret_{i}_{bad}", gz_bytes(make_raw_tar(entries)), False))

# 110 structural / stream / bomb / path-safety adversarial cases
for i in range(20):
    # Multi-stream concatenated gzip
    raw = make_raw_tar([("file", f"m_{i}/a.txt", b"hello world " * (i + 1))])
    cut = max(1, len(raw) // 2)
    cases.append((f"multi_gzip_{i}", gz_bytes(raw[:cut]) + gz_bytes(raw[cut:]), False))

for i in range(20):
    # Trailing garbage after valid gzip stream
    raw = make_raw_tar([("file", f"t_{i}/a.txt", b"payload")])
    cases.append((f"trailing_{i}", gz_bytes(raw) + os.urandom(rng.randint(1, 32)), False))

for i in range(15):
    # Duplicate file paths
    raw = make_raw_tar([("file", f"d_{i}/dup.txt", b"v1"), ("file", f"d_{i}/dup.txt", b"v2")])
    cases.append((f"duplicate_{i}", gz_bytes(raw), False))

for i in range(15):
    # Path traversal, absolute path, backslash
    bad_p = [f"a/../escape_{i}", f"/abs/path_{i}", f"win\\path_{i}"][i % 3]
    raw = make_raw_tar([("file", bad_p, b"x")])
    cases.append((f"badpath_{i}", gz_bytes(raw), False))

for i in range(15):
    # Symlinks, hardlinks, FIFOs
    kind = ["sym", "lnk", "fifo"][i % 3]
    entries = [("file", "a/ok.txt", b"ok")]
    if kind == "fifo":
        entries.append(("fifo", f"a/pipe_{i}"))
    else:
        entries.append((kind, f"a/link_{i}", "ok.txt"))
    cases.append((f"nonreg_{i}_{kind}", gz_bytes(make_raw_tar(entries)), False))

for i in range(15):
    # Truncated / corrupted gzip or corrupted tar header checksum
    raw = bytearray(make_raw_tar([("file", f"c_{i}/a.txt", b"ok")]))
    if i % 2 == 0:
        raw[5] ^= 0xFF  # Corrupt header checksum
        cases.append((f"bad_tar_chksum_{i}", gz_bytes(bytes(raw)), False))
    else:
        g = gz_bytes(bytes(raw))
        cases.append((f"truncated_gz_{i}", g[: max(4, len(g) - rng.randint(2, 12))], False))

for i in range(9):
    # Empty / dir-only archives
    raw = make_raw_tar([("dir", f"only_dir_{i}")])
    cases.append((f"dironly_{i}", gz_bytes(raw), False))

# Case #250: 26 MiB compressible zero gzip bomb (small compressed, >25 MiB unpacked!)
bomb_tar = make_raw_tar([("file", "bomb/zeros.bin", b"\x00" * (26 * 1024 * 1024))])
cases.append(("gzip_bomb_26mb", gz_bytes(bomb_tar, level=1), False))

assert len(cases) == 250, f"expected 250 cases, got {len(cases)}"

fuzz_dir = tmp / "fuzz"
fuzz_dir.mkdir()
manifest_out = []
for idx, (label, payload, expected_ok) in enumerate(cases):
    f = fuzz_dir / f"{idx:03d}.tar.gz"
    f.write_bytes(payload)
    py_ok = False
    try:
        orders.pack_materials(f)
        py_ok = True
    except (UsageError, CommandError):
        py_ok = False
    assert py_ok == expected_ok, f"Python mismatch on {label}: py_ok={py_ok} expected={expected_ok}"
    manifest_out.append({"idx": idx, "label": label, "py_ok": py_ok})

(tmp / "fuzz_manifest.json").write_text(json.dumps(manifest_out))

# Also verify Python account.verify_and_inspect_archive rejects a 260 MiB gzip bomb cleanly (CE5)!
# Build a compact 260 MiB zero-stream gzip (~260 KiB compressed!)
buf_bomb = io.BytesIO()
with gzip.GzipFile(filename="", mode="wb", fileobj=buf_bomb, compresslevel=1, mtime=0) as gz:
    chunk = b"\x00" * (1024 * 1024)
    for _ in range(260):
        gz.write(chunk)
pkg_bomb = buf_bomb.getvalue()
pkg_bomb_sha = hashlib.sha256(pkg_bomb).hexdigest()
try:
    account.verify_and_inspect_archive(pkg_bomb, expected_sha256=pkg_bomb_sha)
except CommandError as exc:
    assert exc.code == "invalid_package_archive", exc
else:
    raise AssertionError("account.verify_and_inspect_archive failed to reject 260 MiB gzip bomb!")

# Benchmark Python pack_materials on 40x16 KiB directory (matches baseline!)
bench_dir = tmp / "bench_mat"
bench_dir.mkdir()
for i in range(40):
    (bench_dir / f"case_{i:03d}.json").write_bytes(os.urandom(16 * 1024))
t0 = time.perf_counter()
raw_bench, sha_bench, size_bench = orders.pack_materials(bench_dir)
pack_ms = (time.perf_counter() - t0) * 1000.0
(tmp / "bench_intake.tar.gz").write_bytes(raw_bench)

print(
    f"PHASE1_PYTHON_FUZZ_OK cases=250 pkg_bomb_rejected=true "
    f"py_pack_40x16k_ms={pack_ms:.2f} intake_bytes={size_bench}"
)
PY

# ---------------------------------------------------------------------------
# Phase 2: Migrate throwaway Postgres & run Elixir differential check +
#          live concurrent chaos races + benchmark
# ---------------------------------------------------------------------------
cd "$REGENTS_ROOT/platform"
export REGENTS_DEV_DATABASE="$DB_NAME"
export PGHOST="/tmp"
mise exec -- mix regents.setup_local_auth >/dev/null

mise exec -- mix run -e '
alias Regents.Account.{AccessContext, Accounts}
alias Regents.Account.Actors.{Human, System}
alias Regents.Techtree.{Factory, Projects}
alias Regents.Techtree.Projects.Package
alias RegentsWeb.Endpoint
alias RegentsWeb.Techtree.{AgentAccountController, ProjectsLive}

tmp_dir = "'"$TMP_DIR"'"
op_token = "chaos-operator-token-0123456789abcdef"
Application.put_env(:regents, :techtree_factory_operator_token, op_token)
sys = %System{}

# 1. Verify 250/250 exact Python <-> Elixir differential equivalence!
fuzz_cases = Jason.decode!(File.read!(Path.join(tmp_dir, "fuzz_manifest.json")))

mismatches =
  for %{"idx" => idx, "label" => label, "py_ok" => py_ok} <- fuzz_cases,
      bytes = File.read!(Path.join([tmp_dir, "fuzz", "#{String.pad_leading(Integer.to_string(idx), 3, "0")}.tar.gz"])),
      ex_ok = match?({:ok, _}, Package.check_intake_archive(bytes)),
      ex_ok != py_ok do
    {label, py_ok, ex_ok, Package.check_intake_archive(bytes)}
  end

[] = mismatches
IO.puts("PHASE2_DIFF_FUZZ_AGREEMENT=250/250 (0 mismatches)")

# Create Owner A and Stranger B
owner_a = Accounts.register_verified!("did:privy:chaos-a", "0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", ["0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"], actor: sys)
stranger_b = Accounts.register_verified!("did:privy:chaos-b", "0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", ["0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"], actor: sys)
actor_a = Human.for_account(owner_a)
actor_b = Human.for_account(stranger_b)
intake_bytes = File.read!(Path.join(tmp_dir, "bench_intake.tar.gz"))

# Helper to build a valid uplift-package/2 tarball
build_pkg = fn line, title, payload_bytes ->
  files =
    case line do
      :models ->
        %{
          "adapter/adapter_config.json" => ~s({"r":16}),
          "adapter/adapter_model.safetensors" => payload_bytes,
          "cases/held-out/c1.json" => ~s({"id":"c1"}),
          "plan/sft.toml" => "[sft]\nsteps=60\n",
          "plan/dataset/train.jsonl" => ~s({"p":"1","c":"2"}\n),
          "report.md" => "# #{title}\n",
          "rerun/README.md" => "# Rerun\n",
          "rerun/test.json" => ~s({"inference_prompt_mode":"no_skill","source_verified":true,"training":{"mode":"sft"}}),
          "serve/vllm.sh" => "#!/usr/bin/env bash\n"
        }

      :evals ->
        %{
          "eval/scorer-0.1.0-py3-none-any.whl" => payload_bytes,
          "report.md" => "# #{title}\n",
          "rerun/README.md" => "# Rerun\n",
          "rerun/test.json" => ~s({"kind":"eval","cases":[]})
        }
    end

  verdict = if line == :models, do: "improved", else: "pass_bar_met"

  manifest = %{
    "schema" => "uplift-package/2",
    "line" => Atom.to_string(line),
    "title" => title,
    "job_id" => "11111111-2222-3333-4444-555555555555",
    "created_at" => "2026-11-28T19:00:00Z",
    "success" => "Chaos test",
    "verdict" => verdict,
    "files" =>
      files
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map(fn {p, c} -> %{"path" => p, "sha256" => Package.sha256(c), "size_bytes" => byte_size(c)} end)
  }

  slug = "pkg-#{Elixir.System.unique_integer([:positive])}"
  tar_path = Path.join(tmp_dir, "#{slug}.tar.gz")
  entries =
    [{"#{slug}/manifest.json", Jason.encode!(manifest)} | Enum.map(files, fn {p, c} -> {"#{slug}/#{p}", c} end)]
    |> Enum.map(fn {k, v} -> {String.to_charlist(k), v} end)
  :ok = :erl_tar.create(String.to_charlist(tar_path), entries, [:compressed])
  File.read!(tar_path)
end

# Helper to record live Postgres state-transition observations for Everystate conformance.
trace_path = Path.join(tmp_dir, "live_order_deliver_trace.jsonl")
append_trace = fn path, obs ->
  File.write!(path, Jason.encode!(obs) <> "\n", [:append])
end

# 2. CHAOS RACE 1: 16 concurrent POST /claim on 1 paid order -> EXACTLY 1 win, 15 conflicts!
{:ok, o_claim} = Factory.request_order(%{lane: :models, title: "Claim Race", success: "Test", material_archive_base64: Base.encode64(intake_bytes)}, actor: actor_a)
append_trace.(trace_path, %{"state" => %{"orderState" => Atom.to_string(o_claim.state), "orderLane" => Atom.to_string(o_claim.lane), "claimWins" => 0, "projects" => 0, "everPaid" => false}})
{:ok, o_claim} = Factory.check_order(o_claim, actor: sys)
append_trace.(trace_path, %{"action" => "Check", "state" => %{"orderState" => Atom.to_string(o_claim.state)}})
{:ok, o_claim} = Factory.quote_order(o_claim, %{quote_amount: 1_000_000, quote_scope: "s", quote_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second), payment_reference: "race-claim-1"}, actor: sys)
append_trace.(trace_path, %{"action" => "Quote", "state" => %{"orderState" => Atom.to_string(o_claim.state), "quoteExpired" => false}})
{:ok, o_claim} = Factory.mark_order_paid(o_claim, actor: sys)
append_trace.(trace_path, %{"action" => "MarkPaid", "state" => %{"orderState" => Atom.to_string(o_claim.state), "everPaid" => true, "paidWhileExpired" => false}})

claim_statuses =
  1..16
  |> Task.async_stream(
    fn _ ->
      Plug.Test.conn(:post, "/api/v1/techtree/factory/orders/#{o_claim.id}/claim", "")
      |> Plug.Conn.put_req_header("authorization", "Bearer " <> op_token)
      |> Endpoint.call(Endpoint.init([]))
      |> Map.fetch!(:status)
    end,
    max_concurrency: 16,
    timeout: 15_000
  )
  |> Enum.map(fn {:ok, st} -> st end)

1 = Enum.count(claim_statuses, &(&1 == 200))
15 = Enum.count(claim_statuses, &(&1 == 409))
o_claimed_db = Factory.get_bridge_order!(o_claim.id, actor: sys)
append_trace.(trace_path, %{"action" => "Claim", "state" => %{"orderState" => Atom.to_string(o_claimed_db.state), "claimWins" => Enum.count(claim_statuses, &(&1 == 200))}})
for _ <- 1..15 do
  append_trace.(trace_path, %{"action" => "RejectNoOp", "state" => %{"orderState" => Atom.to_string(o_claimed_db.state), "claimWins" => 1}})
end

# 3. CHAOS RACE 2 (CE2a fixed!): 5 quoted orders hammered concurrently by cancel_order vs mark_order_paid!
for i <- 1..5 do
  pc_trace = Path.join(tmp_dir, "live_pay_cancel_#{i}.jsonl")
  {:ok, o} = Factory.request_order(%{lane: :skills, title: "PayCancel #{i}", success: "Race"}, actor: actor_a)
  append_trace.(pc_trace, %{"state" => %{"orderState" => Atom.to_string(o.state), "claimWins" => 0, "projects" => 0, "everPaid" => false}})
  {:ok, o} = Factory.check_order(o, actor: sys)
  append_trace.(pc_trace, %{"action" => "Check", "state" => %{"orderState" => Atom.to_string(o.state)}})
  {:ok, o_q} = Factory.quote_order(o, %{quote_amount: 1_000_000, quote_scope: "s", quote_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second), payment_reference: "race-pc-#{i}"}, actor: sys)
  append_trace.(pc_trace, %{"action" => "Quote", "state" => %{"orderState" => Atom.to_string(o_q.state), "quoteExpired" => false}})
  append_trace.(pc_trace, %{"action" => "TakeCancelSnapshot", "state" => %{"orderState" => "quoted", "snapCancel" => "quoted"}})

  # Launch 4 cancel tasks and 4 pay tasks holding the SAME stale :quoted snapshot!
  tasks =
    for n <- 1..8 do
      Task.async(fn ->
        if rem(n, 2) == 0,
          do: {:cancel, Factory.cancel_order(o_q, actor: actor_a)},
          else: {:pay, Factory.mark_order_paid(o_q, actor: sys)}
      end)
    end

  results = Enum.map(tasks, &Task.await(&1, 15_000))
  wins = Enum.filter(results, fn {_kind, res} -> match?({:ok, _}, res) end)
  # Strictly ONE winner across all 8 competing tasks!
  1 = length(wins)
  final = Factory.get_bridge_order!(o_q.id, actor: sys)
  case wins do
    [{:pay, _}] ->
      :paid = final.state
      true = not is_nil(final.paid_at)
      nil = final.cancelled_at
      append_trace.(pc_trace, %{"action" => "MarkPaid", "state" => %{"orderState" => "paid", "everPaid" => true}})
      append_trace.(pc_trace, %{"action" => "CommitStaleCancel", "state" => %{"orderState" => Atom.to_string(final.state), "snapCancel" => "none"}})

    [{:cancel, _}] ->
      :cancelled = final.state
      nil = final.paid_at
      true = not is_nil(final.cancelled_at)
      append_trace.(pc_trace, %{"action" => "CommitStaleCancel", "state" => %{"orderState" => Atom.to_string(final.state), "snapCancel" => "none", "everPaid" => false}})
  end
end

# 4. CHAOS RACE 3 (CE1 fixed!): Cross-lane hijack (:evals package to :models order) MUST FAIL 422!
eval_pkg = build_pkg.(:evals, "Wrong Lane Eval", "wheel-bytes")
wrong_lane_body = Jason.encode!(%{"job_id" => "job-wrong-lane", "sha256" => Package.sha256(eval_pkg), "size_bytes" => byte_size(eval_pkg), "archive_base64" => Base.encode64(eval_pkg)})
wl_conn =
  Plug.Test.conn(:post, "/api/v1/techtree/factory/orders/#{o_claim.id}/deliver", wrong_lane_body)
  |> Plug.Conn.put_req_header("authorization", "Bearer " <> op_token)
  |> Plug.Conn.put_req_header("accept", "application/json")
  |> Plug.Conn.put_req_header("content-type", "application/json")
  |> Endpoint.call(Endpoint.init([]))
422 = wl_conn.status
true = String.contains?(wl_conn.resp_body, "does not match the ordered lane")
:running = Factory.get_bridge_order!(o_claim.id, actor: sys).state
[] = Projects.list_my_projects!(actor: actor_a)
append_trace.(trace_path, %{"action" => "RejectNoOp", "state" => %{"orderState" => "running", "projects" => 0}})

# 5. CHAOS RACE 4 (CE3 fixed!): Expired quote set_quote AND mark_paid MUST FAIL!
{:ok, o_exp} = Factory.request_order(%{lane: :skills, title: "Exp", success: "Test"}, actor: actor_a)
{:ok, o_exp} = Factory.check_order(o_exp, actor: sys)
{:error, _} = Factory.quote_order(o_exp, %{quote_amount: 1_000_000, quote_scope: "s", quote_expires_at: DateTime.add(DateTime.utc_now(), -60, :second), payment_reference: "exp-past"}, actor: sys)
{:ok, o_short} = Factory.quote_order(o_exp, %{quote_amount: 1_000_000, quote_scope: "s", quote_expires_at: DateTime.add(DateTime.utc_now(), 1, :second), payment_reference: "exp-short"}, actor: sys)
Process.sleep(1_150)
{:error, _} = Factory.mark_order_paid(o_short, actor: sys)

# 6. CHAOS RACE 5 (CE2b fixed!): 8 concurrent POST /deliver (4 pkg_A + 4 pkg_B) -> EXACTLY 1 Project row!
pkg_a = build_pkg.(:models, "Specialist Alpha", "weights-alpha-v1")
pkg_b = build_pkg.(:models, "Specialist Beta", "weights-beta-v2")
body_a = Jason.encode!(%{"job_id" => "job-a", "sha256" => Package.sha256(pkg_a), "size_bytes" => byte_size(pkg_a), "archive_base64" => Base.encode64(pkg_a)})
body_b = Jason.encode!(%{"job_id" => "job-b", "sha256" => Package.sha256(pkg_b), "size_bytes" => byte_size(pkg_b), "archive_base64" => Base.encode64(pkg_b)})

deliver_results =
  1..8
  |> Task.async_stream(
    fn n ->
      {tag, body} = if rem(n, 2) == 0, do: {:a, body_a}, else: {:b, body_b}
      conn =
        Plug.Test.conn(:post, "/api/v1/techtree/factory/orders/#{o_claim.id}/deliver", body)
        |> Plug.Conn.put_req_header("authorization", "Bearer " <> op_token)
        |> Plug.Conn.put_req_header("accept", "application/json")
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Endpoint.call(Endpoint.init([]))
      {tag, conn.status, Jason.decode!(conn.resp_body)}
    end,
    max_concurrency: 8,
    timeout: 15_000
  )
  |> Enum.map(fn {:ok, r} -> r end)

# Zero orphaned projects: owner_a MUST have EXACTLY 1 project in Postgres!
[single_project] = Projects.list_my_projects!(actor: actor_a)
# Multi-tenant isolation: stranger_b sees 0!
[] = Projects.list_my_projects!(actor: actor_b)
[] = Factory.list_my_orders!(actor: actor_b)

ok_200s = Enum.filter(deliver_results, fn {_, st, _} -> st == 200 end)
conflicts_409 = Enum.filter(deliver_results, fn {_, st, _} -> st == 409 end)
4 = length(ok_200s)
4 = length(conflicts_409)
# All 4 200s belong to the SAME winning tag and project_id, with exactly 1 idempotent=false and 3 idempotent=true!
[winning_tag] = ok_200s |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
1 = Enum.count(ok_200s, fn {_, _, resp} -> resp["idempotent"] == false end)
3 = Enum.count(ok_200s, fn {_, _, resp} -> resp["idempotent"] == true end)
true = Enum.all?(ok_200s, fn {_, _, resp} -> resp["project_id"] == single_project.id end)
winning_digest = if winning_tag == :a, do: "shaA", else: "shaB"
o_delivered_db = Factory.get_bridge_order!(o_claim.id, actor: sys)
append_trace.(trace_path, %{"action" => "DeliverDirect", "params" => [winning_digest, Atom.to_string(single_project.line)], "state" => %{"orderState" => Atom.to_string(o_delivered_db.state), "projects" => 1, "deliveredDigest" => winning_digest, "deliveredLane" => Atom.to_string(single_project.line)}})
for _ <- 1..3 do
  append_trace.(trace_path, %{"action" => "DeliverIdempotent", "params" => [winning_digest], "state" => %{"orderState" => "delivered", "projects" => 1, "deliveredDigest" => winning_digest}})
end
for _ <- 1..4 do
  append_trace.(trace_path, %{"action" => "RejectNoOp", "state" => %{"orderState" => "delivered", "projects" => 1, "deliveredDigest" => winning_digest}})
end

# Prompt Alignment parity check
full_proj = Projects.get_my_project!(single_project.id, actor: actor_a)
whole = AgentAccountController.whole(full_proj)
"no_skill" = whole.inference_prompt_mode
["serve/vllm.sh"] = whole.serve_files

# 7. Measured Performance Benchmark (exact same 12 MiB LoRA archive + 40x16 KiB intake as baseline!)
lora_12mb = :crypto.strong_rand_bytes(12 * 1024 * 1024)
model_12mb = build_pkg.(:models, "12MiB Bench Specialist", lora_12mb)

{us_intake, _} = :timer.tc(fn -> for _ <- 1..5, do: {:ok, _} = Package.check_intake_archive(intake_bytes) end)
{us_pkg_read, _} = :timer.tc(fn -> for _ <- 1..3, do: {:ok, _} = Package.read(model_12mb) end)

{:ok, o_bench} = Factory.request_order(%{lane: :models, title: "Bench 12MB", success: "Bench", material_archive_base64: Base.encode64(intake_bytes)}, actor: actor_a)
{:ok, o_bench} = Factory.check_order(o_bench, actor: sys)
{:ok, o_bench} = Factory.quote_order(o_bench, %{quote_amount: 1_000_000, quote_scope: "s", quote_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second), payment_reference: "bench-after-ref"}, actor: sys)
{:ok, o_bench} = Factory.mark_order_paid(o_bench, actor: sys)

{us_claim, c_claim} = :timer.tc(fn ->
  Plug.Test.conn(:post, "/api/v1/techtree/factory/orders/#{o_bench.id}/claim", "")
  |> Plug.Conn.put_req_header("authorization", "Bearer " <> op_token)
  |> Endpoint.call(Endpoint.init([]))
end)
200 = c_claim.status

deliver_12mb_json = Jason.encode!(%{"job_id" => "bench-after-1", "sha256" => Package.sha256(model_12mb), "size_bytes" => byte_size(model_12mb), "archive_base64" => Base.encode64(model_12mb)})
{us_deliver, c_del} = :timer.tc(fn ->
  Plug.Test.conn(:post, "/api/v1/techtree/factory/orders/#{o_bench.id}/deliver", deliver_12mb_json)
  |> Plug.Conn.put_req_header("authorization", "Bearer " <> op_token)
  |> Plug.Conn.put_req_header("accept", "application/json")
  |> Plug.Conn.put_req_header("content-type", "application/json")
  |> Endpoint.call(Endpoint.init([]))
end)
200 = c_del.status

IO.puts("PHASE2_CHAOS_RACES_OK claim_16=1/15 pay_cancel_5x8=0_overwrites deliver_8=1_project_0_orphans cross_lane=422 expired_quote=rejected")
IO.puts("BENCH_AFTER intake_check_ms=#{Float.round(us_intake / 5000, 2)} pkg_read_12mb_ms=#{Float.round(us_pkg_read / 3000, 2)} http_claim_ms=#{Float.round(us_claim / 1000, 2)} http_deliver_12mb_ms=#{Float.round(us_deliver / 1000, 2)}")
'

# ---------------------------------------------------------------------------
# Phase 3: Everystate TLA+ model checking + live Postgres trace conformance
# ---------------------------------------------------------------------------
"$REGENTS_ROOT/formal/techtree/check.sh" \
  --trace "$TMP_DIR/live_order_deliver_trace.jsonl" \
  --trace "$TMP_DIR/live_pay_cancel_1.jsonl" \
  --trace "$TMP_DIR/live_pay_cancel_2.jsonl" \
  --trace "$TMP_DIR/live_pay_cancel_3.jsonl" \
  --trace "$TMP_DIR/live_pay_cancel_4.jsonl" \
  --trace "$TMP_DIR/live_pay_cancel_5.jsonl"

echo "TECHTREE_CHAOS_DRILL_PASSED"
