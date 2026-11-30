---- MODULE FactorySpendLease ----
(***************************************************************************)
(* Uplift Factory SpendJournal + Colab VM reaping + OrderBridge delivery.  *)
(*                                                                         *)
(* Models two concurrent paid GPU steps sharing one project spend cap      *)
(* (`SpendCap`), writing `spend.json` before allocating a Colab VM, and    *)
(* delivering an archive once claimed under a lease.                       *)
(*                                                                         *)
(* Toggle the three guard constants to reproduce planted failure modes:    *)
(*   LockReserve   = FALSE -> check-then-reserve race breaches SpendCap    *)
(*   ReapOnFailure = FALSE -> failed step leaves live orphan Colab VM      *)
(*   FencedDeliver = FALSE -> duplicate worker delivers twice              *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS
  SpendCap,
  StepCost,
  LockReserve,
  ReapOnFailure,
  FencedDeliver

Steps == {1, 2}
StepStates == {"idle", "checked", "reserved", "running", "settled", "failed"}

VARIABLES
  stepState,    \* [Steps -> StepStates]
  spent,        \* settled spend in cents
  reserved,     \* currently reserved spend in cents
  vmLive,       \* [Steps -> BOOLEAN]: whether a Colab VM is currently running
  deliveries    \* count of delivered packages for the job (<= 1)

vars == <<stepState, spent, reserved, vmLive, deliveries>>

TypeOK ==
  /\ stepState \in [Steps -> StepStates]
  /\ spent \in 0..(2 * StepCost)
  /\ reserved \in 0..(2 * StepCost)
  /\ vmLive \in [Steps -> BOOLEAN]
  /\ deliveries \in 0..2

Init ==
  /\ stepState = [s \in Steps |-> "idle"]
  /\ spent = 0
  /\ reserved = 0
  /\ vmLive = [s \in Steps |-> FALSE]
  /\ deliveries = 0

\* Non-atomic pre-check (only reachable when LockReserve = FALSE).
CheckCapUnchecked(s) ==
  /\ ~LockReserve
  /\ stepState[s] = "idle"
  /\ spent + reserved + StepCost <= SpendCap
  /\ stepState' = [stepState EXCEPT ![s] = "checked"]
  /\ UNCHANGED <<spent, reserved, vmLive, deliveries>>

\* Atomic row-locked reservation (or post-check unprotected commit).
Reserve(s) ==
  /\ \/ (LockReserve /\ stepState[s] = "idle" /\ spent + reserved + StepCost <= SpendCap)
     \/ (~LockReserve /\ stepState[s] = "checked")
  /\ stepState' = [stepState EXCEPT ![s] = "reserved"]
  /\ reserved' = reserved + StepCost
  /\ UNCHANGED <<spent, vmLive, deliveries>>

\* Write spend.json and allocate Colab GPU VM.
StartVm(s) ==
  /\ stepState[s] = "reserved"
  /\ ~vmLive[s]
  /\ stepState' = [stepState EXCEPT ![s] = "running"]
  /\ vmLive' = [vmLive EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<spent, reserved, deliveries>>

\* Normal finish: stop VM, settle actual spend (<= StepCost), release reservation.
CompleteStep(s) ==
  /\ stepState[s] = "running"
  /\ vmLive[s]
  /\ stepState' = [stepState EXCEPT ![s] = "settled"]
  /\ vmLive' = [vmLive EXCEPT ![s] = FALSE]
  /\ reserved' = reserved - StepCost
  /\ spent' = spent + StepCost
  /\ UNCHANGED deliveries

\* Failure/crash: SpendJournal.reap_orphan_colab/1 must stop the VM before terminal :failed.
FailStep(s) ==
  /\ stepState[s] = "running"
  /\ stepState' = [stepState EXCEPT ![s] = "failed"]
  /\ vmLive' = IF ReapOnFailure THEN [vmLive EXCEPT ![s] = FALSE] ELSE vmLive
  /\ reserved' = reserved - StepCost
  /\ spent' = spent + StepCost
  /\ UNCHANGED deliveries

\* OrderBridge delivery after a settled step.
Deliver(s) ==
  /\ stepState[s] = "settled"
  /\ deliveries < 2
  /\ (FencedDeliver => deliveries = 0)
  /\ deliveries' = deliveries + 1
  /\ UNCHANGED <<stepState, spent, reserved, vmLive>>

\* Clean terminal state: no step is mid-flight and no VM is still alive.
Done ==
  /\ \A s \in Steps : ~vmLive[s] /\ stepState[s] \notin {"reserved", "running"}
  /\ UNCHANGED vars

Next ==
  \/ \E s \in Steps :
       \/ CheckCapUnchecked(s)
       \/ Reserve(s)
       \/ StartVm(s)
       \/ CompleteStep(s)
       \/ FailStep(s)
       \/ Deliver(s)
  \/ Done

Spec == Init /\ [][Next]_vars

\* --- Safety Invariants ---

NoOverBudget ==
  spent + reserved <= SpendCap

NoOrphanLiveVmAfterTerminal ==
  \A s \in Steps :
    stepState[s] \in {"settled", "failed"} => ~vmLive[s]

NoDoubleDelivery ==
  deliveries <= 1
====
