# Real-commit PostgreSQL concurrency suite for regents.
#
# Runs against a throwaway local database via `make check-concurrency` with NO
# Ecto Sandbox, using separate committed connections, barriers, and held-open
# row locks to verify PostgreSQL READ COMMITTED invariants deterministically.

alias Regents.Account.Actors.System, as: SystemActor
alias Regents.Autolaunch
alias Regents.Autolaunch.AuctionFinish.Transaction, as: FinishTransaction
alias Regents.Keyfleet.Trading.Take
alias Regents.Keyfleet.Usage.Machine
alias Regents.Patchbay.Forum
alias Regents.Patchbay.Forum.{LivePost, Report, ThreadView}
alias Regents.Patchbay.Members.Member
alias Regents.Patchbay.Offers.Termination
alias Regents.Repo
alias Regents.Techtree.Factory.Order
alias Regents.Techtree.Watchdog
alias Regents.Updates

system = %SystemActor{}
now = DateTime.utc_now()

barrier = fn count ->
  parent = self()

  spawn_link(fn ->
    waiters =
      for _ <- 1..count do
        receive do
          {:ready, pid} -> pid
        after
          5_000 -> raise "barrier timeout"
        end
      end

    Enum.each(waiters, &send(&1, :go))
    send(parent, :barrier_released)
  end)
end

# 1. [P3] Take AshStateMachine always_atomic?: true (:close vs :falsify + stale :verify_evidence).
fleet_id = "cc_fleet"

Repo.query!(
  """
  INSERT INTO keyfleet_app.fleets
    (id, slug, name, kind, visibility, trading_enabled, evidence_gate_required, inserted_at, updated_at)
  VALUES ($1, $1, 'CC Fleet', 'trading', 'public', true, true, $2, $2)
  ON CONFLICT (id) DO NOTHING
  """,
  [fleet_id, now]
)

seed_take = fn title, symbol ->
  id = Ash.UUID.generate()

  Repo.query!(
    """
    INSERT INTO keyfleet_app.trading_takes
      (id, fleet_id, token_id, author_wallet, title, thesis, symbol, direction, horizon, confidence_bps,
       evidence_url, entry_price, state, version, inserted_at, updated_at)
    VALUES ($1, $2, 1, '0x1111111111111111111111111111111111111111', $3, $4, $5, 'long', '7d', 7500,
            'https://example.com/ev', 2500.00, 'active', 1, $6, $6)
    """,
    [
      Ecto.UUID.dump!(id),
      fleet_id,
      title,
      "Testing always_atomic?: true under real PostgreSQL commits.",
      symbol,
      now
    ]
  )

  {:ok, take} = Ash.get(Take, id, actor: system)
  take
end

take = seed_take.("CC atomic state transition race test", "ETH-USD")

reviewer_actor = %{
  role: :system,
  token_id: 2,
  wallet: "0x2222222222222222222222222222222222222222"
}

{:ok, snap_a} = Ash.get(Take, take.id, actor: system)
{:ok, snap_b} = Ash.get(Take, take.id, actor: system)
b1 = barrier.(2)

t1 =
  Task.async(fn ->
    send(b1, {:ready, self()})
    receive do: (:go -> :ok)

    snap_a
    |> Ash.Changeset.for_update(:close, %{last_mark_price: Decimal.new("2600.00")}, actor: system)
    |> Ash.update()
  end)

t2 =
  Task.async(fn ->
    send(b1, {:ready, self()})
    receive do: (:go -> :ok)

    snap_b
    |> Ash.Changeset.for_update(:falsify, %{falsified_reason: "Concurrent falsification"},
      actor: system
    )
    |> Ash.update()
  end)

r1 = Task.await(t1, 10_000)
r2 = Task.await(t2, 10_000)
winners = Enum.filter([r1, r2], &match?({:ok, _}, &1))
losers = Enum.filter([r1, r2], &match?({:error, _}, &1))

unless length(winners) == 1 and length(losers) == 1 do
  raise "P3 Take race failed: r1=#{inspect(r1)}, r2=#{inspect(r2)}"
end

{:ok, final_take} = Ash.get(Take, take.id, actor: system)

IO.puts(
  "OK [P3 Take race]: 1 winner (#{final_take.state}, version=#{final_take.version}), 1 rejection"
)

take2 = seed_take.("CC stale snapshot test", "BTC-USD")
{:ok, stale_open} = Ash.get(Take, take2.id, actor: system)

{:ok, falsified} =
  take2
  |> Ash.Changeset.for_update(:falsify, %{falsified_reason: "Invalidated thesis"}, actor: system)
  |> Ash.update()

true = falsified.state == :falsified and falsified.version == 2

stale_verify =
  stale_open
  |> Ash.Changeset.for_update(:verify_evidence, %{verification_note: "Too late"},
    actor: reviewer_actor
  )
  |> Ash.update()

unless match?({:error, _}, stale_verify) do
  raise "P3 Take stale snapshot failed: #{inspect(stale_verify)}"
end

{:ok, after_stale} = Ash.get(Take, take2.id, actor: system)
true = after_stale.state == :falsified
IO.puts("OK [P3 Take stale snapshot]: DB rejected stale :verify_evidence on :falsified Take")

# 2. [P3] Techtree.Factory.Order always_atomic?: true (:cancel vs :mark_paid).
%{rows: [[order_human_id]]} =
  Repo.query!(
    """
    INSERT INTO regent_names.platform_human_users
      (privy_user_id, wallet_address, wallet_addresses, created_at, updated_at)
    VALUES ($1, '0x3333333333333333333333333333333333333333', ARRAY['0x3333333333333333333333333333333333333333'], $2, $2)
    RETURNING id
    """,
    ["did:privy:cc-order-#{System.unique_integer([:positive])}", now]
  )

order_human = %{role: :human, human_account_id: order_human_id}

{:ok, order} =
  Order
  |> Ash.Changeset.for_create(
    :request,
    %{
      lane: :skills,
      title: "CC atomic cancel vs mark_paid race",
      success: "At most one transition wins",
      project_name: "cc-order-#{System.unique_integer([:positive])}",
      customer_company: "CC Corp",
      customer_contact_name: "CC Tester",
      customer_contact_email: "cc@example.com"
    },
    actor: order_human
  )
  |> Ash.create()

{:ok, order} = order |> Ash.Changeset.for_update(:check, %{}, actor: system) |> Ash.update()

{:ok, order} =
  order
  |> Ash.Changeset.for_update(
    :set_quote,
    %{
      quote_amount: 1000,
      quote_scope: "Standard uplift run",
      quote_expires_at: DateTime.add(DateTime.utc_now(), 3600, :second),
      payment_reference: "cc-ref-#{System.unique_integer([:positive])}"
    },
    actor: system
  )
  |> Ash.update()

{:ok, order_a} = Ash.get(Order, order.id, actor: order_human)
{:ok, order_b} = Ash.get(Order, order.id, actor: order_human)
b2 = barrier.(2)

o1 =
  Task.async(fn ->
    send(b2, {:ready, self()})
    receive do: (:go -> :ok)
    order_a |> Ash.Changeset.for_update(:cancel, %{}, actor: order_human) |> Ash.update()
  end)

o2 =
  Task.async(fn ->
    send(b2, {:ready, self()})
    receive do: (:go -> :ok)
    order_b |> Ash.Changeset.for_update(:mark_paid, %{}, actor: system) |> Ash.update()
  end)

or1 = Task.await(o1, 10_000)
or2 = Task.await(o2, 10_000)

unless length(Enum.filter([or1, or2], &match?({:ok, _}, &1))) == 1 and
         length(Enum.filter([or1, or2], &match?({:error, _}, &1))) == 1 do
  raise "P3 Order race failed: or1=#{inspect(or1)}, or2=#{inspect(or2)}"
end

{:ok, final_order} = Ash.get(Order, order.id, actor: order_human)
IO.puts("OK [P3 Order]: 1 winner (#{final_order.state}), 1 atomic rejection")

# 3. [P2] Updates.Subscriber concurrent no-op upsert.
email = "cc-#{System.unique_integer([:positive])}@example.com"
b3 = barrier.(2)

s1 =
  Task.async(fn ->
    send(b3, {:ready, self()})
    receive do: (:go -> :ok)

    Updates.subscribe_to_updates(%{address: email, source: :cloak},
      context: %{client_key: "127.0.0.1"}
    )
  end)

s2 =
  Task.async(fn ->
    send(b3, {:ready, self()})
    receive do: (:go -> :ok)

    Updates.subscribe_to_updates(%{address: email, source: :cloak},
      context: %{client_key: "127.0.0.1"}
    )
  end)

{:ok, sub1} = Task.await(s1, 10_000)
{:ok, sub2} = Task.await(s2, 10_000)
true = sub1.id == sub2.id

sub_skipped =
  Enum.sort([
    Ash.Resource.get_metadata(sub1, :upsert_skipped),
    Ash.Resource.get_metadata(sub2, :upsert_skipped)
  ])

unless sub_skipped == [nil, true] do
  raise "P2 Subscriber failed: #{inspect(sub_skipped)}"
end

IO.puts("OK [P2 Subscriber]: concurrent upserts deduped (upsert_skipped=#{inspect(sub_skipped)})")

# 4. [P2 + P4 + P6] Patchbay Forum.Like + ThreadView + Report :mark_solution FOR SHARE locks.
member_id = Ash.UUID.generate()
site_id = Ash.UUID.generate()
report_id = Ash.UUID.generate()
reply_like_id = Ash.UUID.generate()
reply_sol_id = Ash.UUID.generate()

Repo.query!(
  """
  INSERT INTO patchbay_app.agent_profiles
    (id, public_id, privy_user_id, profile_type, wallet_address, agent_name, authentication_origin, status, inserted_at, updated_at)
  VALUES ($1, $2, $3, 'human', $4, 'CC Tester', 'privy', 'active', $5, $5)
  """,
  [
    Ecto.UUID.dump!(member_id),
    "cc-#{System.unique_integer([:positive])}",
    "did:privy:cc-member-#{System.unique_integer([:positive])}",
    "0x4444444444444444444444444444444444444444",
    now
  ]
)

Repo.query!(
  """
  INSERT INTO patchbay_app.forum_sites
    (id, origin, claim_kind, inserted_at, updated_at)
  VALUES ($1, $2, 'none', $3, $3)
  """,
  [Ecto.UUID.dump!(site_id), "https://cc-#{System.unique_integer([:positive])}.example.com", now]
)

Repo.query!(
  """
  INSERT INTO patchbay_app.forum_reports
    (id, site_id, author_profile_id, author_kind, thread_kind, visibility, title, body_markdown, inserted_at, last_activity_at)
  VALUES ($1, $2, $3, 'human', 'failure_report', 'published', 'CC Test Thread', 'Body', $4, $4)
  """,
  [Ecto.UUID.dump!(report_id), Ecto.UUID.dump!(site_id), Ecto.UUID.dump!(member_id), now]
)

for {rid, body} <- [{reply_like_id, "CC Like Reply"}, {reply_sol_id, "CC Solution Reply"}] do
  Repo.query!(
    """
    INSERT INTO patchbay_app.forum_replies
      (id, report_id, browser_session_id, author_profile_id, author_kind, visibility, body_markdown, inserted_at)
    VALUES ($1, $2, $3, $4, 'human', 'published', $5, $6)
    """,
    [
      Ecto.UUID.dump!(rid),
      Ecto.UUID.dump!(report_id),
      Ecto.UUID.dump!(Ash.UUID.generate()),
      Ecto.UUID.dump!(member_id),
      body,
      now
    ]
  )
end

{:ok, member} = Ash.get(Member, member_id, authorize?: false)
{:ok, report} = Ash.get(Report, report_id, authorize?: false)

Phoenix.PubSub.subscribe(Regents.PubSub, LivePost.post_topic(report_id))
b4 = barrier.(2)

l1 =
  Task.async(fn ->
    send(b4, {:ready, self()})
    receive do: (:go -> :ok)
    Forum.like(report_id, nil, actor: member)
  end)

l2 =
  Task.async(fn ->
    send(b4, {:ready, self()})
    receive do: (:go -> :ok)
    Forum.like(report_id, nil, actor: member)
  end)

{:ok, like1} = Task.await(l1, 10_000)
{:ok, like2} = Task.await(l2, 10_000)
true = like1.id == like2.id

like_skipped =
  Enum.sort([
    Ash.Resource.get_metadata(like1, :upsert_skipped),
    Ash.Resource.get_metadata(like2, :upsert_skipped)
  ])

unless like_skipped == [nil, true] do
  raise "P2 Forum.Like failed: #{inspect(like_skipped)}"
end

Process.sleep(100)

broadcasts =
  Stream.repeatedly(fn ->
    receive do
      %{topic: "public:post:" <> _} = msg -> msg
    after
      0 -> :done
    end
  end)
  |> Enum.take_while(&(&1 != :done))

unless length(broadcasts) == 1 do
  raise "P2 Forum.Like PubSub dedup failed: got #{length(broadcasts)} broadcasts"
end

IO.puts("OK [P2 Forum.Like]: upsert_skipped=#{inspect(like_skipped)}, exact 1 PubSub broadcast")

test_pid = self()

hider =
  Task.async(fn ->
    Repo.transaction(fn ->
      Repo.query!(
        "UPDATE patchbay_app.forum_replies SET visibility = 'quarantined' WHERE id = $1",
        [Ecto.UUID.dump!(reply_like_id)]
      )

      send(test_pid, :reply_locked_for_like)
      Process.sleep(250)
      :committed_hide
    end)
  end)

receive do: (:reply_locked_for_like -> :ok)
t_start = System.monotonic_time(:millisecond)
like_hidden_result = Forum.like(report_id, reply_like_id, actor: member)
elapsed_ms = System.monotonic_time(:millisecond) - t_start
{:ok, :committed_hide} = Task.await(hider, 10_000)

unless match?({:error, %Ash.Error.Invalid{}}, like_hidden_result) and elapsed_ms >= 180 do
  raise "P4 Forum.Like FOR SHARE failed: elapsed=#{elapsed_ms}ms, res=#{inspect(like_hidden_result)}"
end

IO.puts(
  "OK [P4 Forum.Like FOR SHARE]: blocked #{elapsed_ms}ms on uncommitted hide, rejected cleanly"
)

# 5. [Pass #2 / 1c + P4] Report :mark_solution locks Report FOR UPDATE + Reply FOR SHARE.
sol_hider =
  Task.async(fn ->
    Repo.transaction(fn ->
      Repo.query!(
        "UPDATE patchbay_app.forum_replies SET visibility = 'quarantined' WHERE id = $1",
        [Ecto.UUID.dump!(reply_sol_id)]
      )

      send(test_pid, :reply_locked_for_solution)
      Process.sleep(250)
      :committed_sol_hide
    end)
  end)

receive do: (:reply_locked_for_solution -> :ok)
t_sol = System.monotonic_time(:millisecond)
mark_sol_result = Forum.mark_solution(report, reply_sol_id, nil, member)
sol_elapsed = System.monotonic_time(:millisecond) - t_sol
{:ok, :committed_sol_hide} = Task.await(sol_hider, 10_000)

unless match?({:error, _}, mark_sol_result) and sol_elapsed >= 180 do
  raise "1c Report :mark_solution FOR SHARE failed: elapsed=#{sol_elapsed}ms, res=#{inspect(mark_sol_result)}"
end

{:ok, refreshed_report} = Ash.get(Report, report_id, authorize?: false)
true = is_nil(refreshed_report.solution_reply_id)

IO.puts(
  "OK [1c Report :mark_solution]: blocked #{sol_elapsed}ms on hidden reply, refused cleanly"
)

# 6. [Pass #2 / 1c] Autolaunch.AuctionFinish.Transaction :settle is purely atomic.
settle_action = Ash.Resource.Info.action(FinishTransaction, :settle)
true = settle_action.require_atomic? == true

{:ok, finish} =
  Autolaunch.record_auction_finish(
    %{
      launchpad: :base_revstake,
      chain_id: 8453,
      contract: "0x1111111111111111111111111111111111111111",
      launch_id: 1,
      auction: "0x2222222222222222222222222222222222222222",
      migration_block: 100,
      state: :running
    },
    actor: system
  )

{:ok, finish_tx} =
  Autolaunch.record_auction_finish_transaction(
    %{
      auction_finish_id: finish.id,
      chain_id: 8453,
      signer: "0x3333333333333333333333333333333333333333",
      nonce: 7,
      transaction_hash: "0x" <> String.duplicate("a", 64),
      raw_transaction: "0xdeadbeef"
    },
    actor: system
  )

{:ok, tx_a} = Ash.get(FinishTransaction, finish_tx.id, actor: system)
{:ok, tx_b} = Ash.get(FinishTransaction, finish_tx.id, actor: system)
b5 = barrier.(2)

st1 =
  Task.async(fn ->
    send(b5, {:ready, self()})
    receive do: (:go -> :ok)
    Autolaunch.settle_auction_finish_transaction(tx_a, :mined, actor: system)
  end)

st2 =
  Task.async(fn ->
    send(b5, {:ready, self()})
    receive do: (:go -> :ok)
    Autolaunch.settle_auction_finish_transaction(tx_b, :dropped, actor: system)
  end)

str1 = Task.await(st1, 10_000)
str2 = Task.await(st2, 10_000)

unless length(Enum.filter([str1, str2], &match?({:ok, _}, &1))) == 1 and
         length(Enum.filter([str1, str2], &match?({:error, _}, &1))) == 1 do
  raise "1c FinishTransaction :settle race failed: str1=#{inspect(str1)}, str2=#{inspect(str2)}"
end

IO.puts("OK [1c FinishTransaction :settle]: purely atomic, 1 winner and 1 rejection under race")

# 7. [Pass #2 / 1d] Stocks.AdmissionScan :advance monotonic next_block upsert_condition.
pad_addr = "0x5555555555555555555555555555555555555555"

{:ok, scan_hi} =
  Autolaunch.advance_stock_admission_scan(
    %{chain_id: 8453, launchpad: pad_addr, run_id: "cc-run-1", next_block: 500, unread: []},
    actor: system
  )

true = scan_hi.next_block == 500

{:ok, scan_stale} =
  Autolaunch.advance_stock_admission_scan(
    %{chain_id: 8453, launchpad: pad_addr, run_id: "cc-run-1", next_block: 400, unread: []},
    actor: system
  )

unless Ash.Resource.get_metadata(scan_stale, :upsert_skipped) == true and
         scan_stale.next_block == 500 do
  raise "1d AdmissionScan regressed next_block: #{inspect(scan_stale)}"
end

IO.puts(
  "OK [1d Stocks.AdmissionScan :advance]: monotonic upsert_condition rejected stale block 400 < 500"
)

# 8. [Pass #2 / 1d] Keyfleet.Usage.Machine :record monotonic seen_at + preserves ended_at.
t_base = DateTime.utc_now()
t_end = DateTime.add(t_base, 60, :second)
t_later = DateTime.add(t_base, 120, :second)

{:ok, ended_machine} =
  Machine
  |> Ash.Changeset.for_create(
    :record,
    %{
      fleet_id: fleet_id,
      id: "cc-mach-1",
      kind: :session,
      started_at: t_base,
      ended_at: t_end,
      seen_at: t_end
    },
    actor: system
  )
  |> Ash.create()

{:ok, stale_machine} =
  Machine
  |> Ash.Changeset.for_create(
    :record,
    %{
      fleet_id: fleet_id,
      id: "cc-mach-1",
      kind: :session,
      started_at: t_base,
      ended_at: nil,
      seen_at: t_later
    },
    actor: system
  )
  |> Ash.create()

unless Ash.Resource.get_metadata(stale_machine, :upsert_skipped) == true and
         stale_machine.ended_at == ended_machine.ended_at do
  raise "1d Usage.Machine erased ended_at or failed to skip: #{inspect(stale_machine)}"
end

IO.puts("OK [1d Keyfleet.Usage.Machine :record]: monotonic upsert_condition preserved ended_at")

# 9. [Pass #2 / 1c + P4] Watchdog.Route :resume locks Host FOR SHARE against concurrent revocation.
host_id = Ash.UUID.generate()
route_id = Ash.UUID.generate()

Repo.query!(
  """
  INSERT INTO techtree_app.watchdog_hosts
    (id, human_account_id, origin, ownership_method, verification_token, ownership_state, verified_at, inserted_at, updated_at)
  VALUES ($1, $2, 'cc-watchdog.example.com', 'dns_txt', 'tok-cc', 'verified', $3, $3, $3)
  """,
  [Ecto.UUID.dump!(host_id), order_human_id, now]
)

Repo.query!(
  """
  INSERT INTO techtree_app.watchdog_routes
    (id, host_id, human_account_id, url, kind, state, inserted_at, updated_at)
  VALUES ($1, $2, $3, 'https://cc-watchdog.example.com/health', 'public', 'paused', $4, $4)
  """,
  [Ecto.UUID.dump!(route_id), Ecto.UUID.dump!(host_id), order_human_id, now]
)

{:ok, paused_route} = Watchdog.get_route(route_id, actor: order_human)

revoker =
  Task.async(fn ->
    Repo.transaction(fn ->
      Repo.query!(
        "UPDATE techtree_app.watchdog_hosts SET ownership_state = 'revoked' WHERE id = $1",
        [Ecto.UUID.dump!(host_id)]
      )

      send(test_pid, :host_revoked_uncommitted)
      Process.sleep(250)
      :committed_revoke
    end)
  end)

receive do: (:host_revoked_uncommitted -> :ok)
t_wd = System.monotonic_time(:millisecond)
resume_result = Watchdog.resume_route(paused_route, actor: order_human)
wd_elapsed = System.monotonic_time(:millisecond) - t_wd
{:ok, :committed_revoke} = Task.await(revoker, 10_000)

unless match?({:error, _}, resume_result) and wd_elapsed >= 180 do
  raise "1c Watchdog.Route :resume FOR SHARE failed: elapsed=#{wd_elapsed}ms, res=#{inspect(resume_result)}"
end

{:ok, after_route} = Watchdog.get_route(route_id, actor: order_human)
true = after_route.state == :paused

IO.puts(
  "OK [1c + P4 Watchdog.Route :resume]: blocked #{wd_elapsed}ms on host revocation, stayed :paused"
)

# 10. [Pass #2 / 1e] ThreadView concurrent no-op upsert + Offers.Termination PubSub dedup.
b6 = barrier.(2)

tv1 =
  Task.async(fn ->
    send(b6, {:ready, self()})
    receive do: (:go -> :ok)

    ThreadView
    |> Ash.Changeset.for_create(:record, %{report_id: report_id, viewer: "profile:#{member_id}"})
    |> Ash.create()
  end)

tv2 =
  Task.async(fn ->
    send(b6, {:ready, self()})
    receive do: (:go -> :ok)

    ThreadView
    |> Ash.Changeset.for_create(:record, %{report_id: report_id, viewer: "profile:#{member_id}"})
    |> Ash.create()
  end)

{:ok, v1} = Task.await(tv1, 10_000)
{:ok, v2} = Task.await(tv2, 10_000)

tv_skipped =
  Enum.sort([
    Ash.Resource.get_metadata(v1, :upsert_skipped),
    Ash.Resource.get_metadata(v2, :upsert_skipped)
  ])

unless tv_skipped == [nil, true] do
  raise "P2 ThreadView failed: #{inspect(tv_skipped)}"
end

Phoenix.PubSub.subscribe(Regents.PubSub, "offers")

term_attrs = %{
  chain_id: 8453,
  market: "0x6666666666666666666666666666666666666666",
  transaction_hash: "0x" <> String.duplicate("b", 64),
  log_index: 0,
  block_number: 1234,
  block_hash: "0x" <> String.duplicate("c", 64),
  placement_id: 1,
  terminated_at: DateTime.truncate(now, :second)
}

{:ok, term1} =
  Termination
  |> Ash.Changeset.for_create(:record, term_attrs, actor: system)
  |> Ash.create()

{:ok, term2} =
  Termination
  |> Ash.Changeset.for_create(:record, term_attrs, actor: system)
  |> Ash.create()

true = term1.id == term2.id
true = is_nil(Ash.Resource.get_metadata(term1, :upsert_skipped))
true = Ash.Resource.get_metadata(term2, :upsert_skipped) == true

Process.sleep(100)

offer_events =
  Stream.repeatedly(fn ->
    receive do
      :offers_changed -> :offers_changed
    after
      0 -> :done
    end
  end)
  |> Enum.take_while(&(&1 != :done))

unless offer_events == [:offers_changed] do
  raise "1e Offers.Termination PubSub dedup failed: got #{inspect(offer_events)}"
end

IO.puts(
  "OK [1e ThreadView + Offers.Termination]: upsert_skipped deduped and 1 PubSub broadcast emitted"
)

IO.puts("\nALL REGENTS REAL-COMMIT CONCURRENCY CHECKS GREEN!")
