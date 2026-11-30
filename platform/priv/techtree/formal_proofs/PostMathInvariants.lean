/-
  Regents Labs — Post-Math Core Security Invariants (Lean 4 Formal Verification)

  Machine-checked proofs (zero `sorry`, zero custom axioms) of the two core
  fail-closed migration invariants shipped across SIWA v3 (`Siwa.AlgorithmPolicy`,
  `Siwa.HybridRequestAuth`) and Regents Cloak (`guest/near/src/chat.rs`):

    1. SIWA v3 policy monotonicity & no-silent-downgrade:
       - `effectivePolicy` is always at least as strong as both `agentPolicy`
         and `siteMinPolicy`.
       - A classical `eccOnly` presentation can never pass downgrade validation
         once an identity or site has reached `hybridBoth` or `pqOnly`.
       - Any algorithm at or past its `retiredAfter` timestamp is refused
         fail-closed regardless of signature validity.

    2. Cloak strict `require_pq` pre-send gate:
       - When `requirePQ = true` and the gateway negotiates a classical key
         exchange (e.g. `X25519`), `cloak-near` always refuses before writing
         any bytes (`bytesSent = 0`).
-/

namespace Regents.PostMath

/-- SIWA v3 cryptographic policy tiers ordered monotonically from classical to PQ-only. -/
inductive Policy where
  | eccOnly
  | hybridBoth
  | pqOnly
  deriving DecidableEq, Repr

/-- Monotonic numeric rank matching `Siwa.AlgorithmPolicy.policy_rank/1`. -/
def Policy.rank : Policy → Nat
  | .eccOnly => 0
  | .hybridBoth => 1
  | .pqOnly => 2

/-- Effective policy is the stricter (higher-ranked) of agent and site policies. -/
def effectivePolicy (agent siteMin : Policy) : Policy :=
  if Policy.rank agent ≥ Policy.rank siteMin then agent else siteMin

/-- Monotonic downgrade check matching `Siwa.AlgorithmPolicy.check_policy_downgrade/2`. -/
def allowPolicyTransition (presented highWater : Policy) : Bool :=
  decide (Policy.rank presented ≥ Policy.rank highWater)

/-- Lifecycle state of a signature algorithm at timestamp `now`. -/
inductive AlgStatus where
  | active
  | deprecated
  | retired
  deriving DecidableEq, Repr

/-- Algorithm lifecycle schedule (`deprecatedAfter`, `retiredAfter`). -/
structure AlgSchedule where
  deprecatedAfter : Option Nat
  retiredAfter : Option Nat

/-- Evaluate algorithm status at Unix timestamp `now` (`retiredAfter` wins fail-closed). -/
def evalAlgStatus (sched : AlgSchedule) (now : Nat) : AlgStatus :=
  match sched.retiredAfter with
  | some t =>
    if now ≥ t then .retired
    else
      match sched.deprecatedAfter with
      | some d => if now ≥ d then .deprecated else .active
      | none => .active
  | none =>
    match sched.deprecatedAfter with
    | some d => if now ≥ d then .deprecated else .active
    | none => .active

/-- Request admission gate combining policy floor and algorithm lifecycle. -/
def admitSiwaRequest
    (presented agentPolicy siteMin highWater : Policy)
    (sched : AlgSchedule)
    (now : Nat) : Bool :=
  let eff := effectivePolicy agentPolicy siteMin
  allowPolicyTransition presented highWater &&
  decide (Policy.rank presented ≥ Policy.rank eff) &&
  (evalAlgStatus sched now != .retired)

-- Theorem 1: Effective policy never weakens either the agent or site minimum tier.
theorem effectivePolicy_ge_agent (agent siteMin : Policy) :
    Policy.rank (effectivePolicy agent siteMin) ≥ Policy.rank agent := by
  unfold effectivePolicy
  split
  · exact Nat.le_refl _
  · rename_i h
    exact Nat.le_of_not_ge h

theorem effectivePolicy_ge_site (agent siteMin : Policy) :
    Policy.rank (effectivePolicy agent siteMin) ≥ Policy.rank siteMin := by
  unfold effectivePolicy
  split
  · rename_i h
    exact h
  · exact Nat.le_refl _

-- Theorem 2: No silent downgrade from `hybridBoth` or `pqOnly` back to `eccOnly`.
theorem no_silent_downgrade_from_hybrid :
    allowPolicyTransition .eccOnly .hybridBoth = false := by
  decide

theorem no_silent_downgrade_from_pq_only :
    allowPolicyTransition .eccOnly .pqOnly = false := by
  decide

theorem no_downgrade_hybrid_on_pq_only :
    allowPolicyTransition .hybridBoth .pqOnly = false := by
  decide

-- Theorem 3: General soundness — any accepted transition preserves monotonic rank.
theorem transition_preserves_rank (presented highWater : Policy)
    (h : allowPolicyTransition presented highWater = true) :
    Policy.rank presented ≥ Policy.rank highWater := by
  unfold allowPolicyTransition at h
  exact of_decide_eq_true h

-- Theorem 4: Any algorithm at or past `retiredAfter` is refused unconditionally.
theorem retired_algorithm_always_refused
    (presented agentPolicy siteMin highWater : Policy)
    (dep : Option Nat) (ret now : Nat)
    (h_past : now ≥ ret) :
    admitSiwaRequest presented agentPolicy siteMin highWater
      { deprecatedAfter := dep, retiredAfter := some ret } now = false := by
  unfold admitSiwaRequest evalAlgStatus
  simp [h_past]

-- =========================================================================
-- Cloak `cloak-near` strict `require_pq` pre-send zero-byte leak invariant
-- =========================================================================

/-- Negotiated TLS 1.3 key exchange classification on `rustls::ClientConnection`. -/
inductive TlsKex where
  | hybridX25519MLKEM768
  | hybridSecp256r1MLKEM768
  | classicalX25519
  | classicalP256
  | unknown
  deriving DecidableEq, Repr

/-- Mirrors `TlsSession::is_hybrid_pqc(&self)` in `guest/near/src/fetch.rs`. -/
def TlsKex.isHybridPQ : TlsKex → Bool
  | .hybridX25519MLKEM768 => true
  | .hybridSecp256r1MLKEM768 => true
  | .classicalX25519 => false
  | .classicalP256 => false
  | .unknown => false

/-- Outcome of `send_with_policy` before writing request bytes to the TLS stream. -/
inductive SendOutcome where
  | send (bytes : Nat)
  | refuseBeforeWrite
  deriving DecidableEq, Repr

def SendOutcome.bytesWritten : SendOutcome → Nat
  | .send n => n
  | .refuseBeforeWrite => 0

/-- Mirrors the pre-send guard in `guest/near/src/chat.rs::send_with_policy`. -/
def cloakSendGate (requirePQ : Bool) (kex : TlsKex) (pinMatches : Bool) (payloadLen : Nat) :
    SendOutcome :=
  if requirePQ && !kex.isHybridPQ then
    .refuseBeforeWrite
  else if !pinMatches then
    .refuseBeforeWrite
  else
    .send payloadLen

-- Theorem 5: Under `requirePQ = true`, any non-hybrid key exchange writes 0 bytes,
-- even if the attacker presents a matching pinned certificate SPKI!
theorem cloak_require_pq_zero_bytes_on_classical
    (kex : TlsKex) (pinMatches : Bool) (payloadLen : Nat)
    (h_not_pq : kex.isHybridPQ = false) :
    (cloakSendGate true kex pinMatches payloadLen).bytesWritten = 0 := by
  unfold cloakSendGate
  simp [h_not_pq, SendOutcome.bytesWritten]

-- Theorem 6: A mismatched SPKI pin always writes 0 bytes regardless of PQ negotiation.
theorem cloak_bad_pin_writes_zero_bytes
    (requirePQ : Bool) (kex : TlsKex) (payloadLen : Nat) :
    (cloakSendGate requirePQ kex false payloadLen).bytesWritten = 0 := by
  unfold cloakSendGate
  cases h : (requirePQ && !kex.isHybridPQ) <;> simp [SendOutcome.bytesWritten]

-- Machine-checked axiom audit emitted directly by Lean's kernel.
#print axioms effectivePolicy_ge_agent
#print axioms effectivePolicy_ge_site
#print axioms transition_preserves_rank
#print axioms retired_algorithm_always_refused
#print axioms cloak_require_pq_zero_bytes_on_classical
#print axioms cloak_bad_pin_writes_zero_bytes

end Regents.PostMath
