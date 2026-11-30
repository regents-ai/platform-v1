---- MODULE SessionHistoryIsolation ----
(***************************************************************************)
(* Regents Cloak Pi Session History Isolation & Admission-Time Redaction   *)
(* (reference/wrapper/cloak-session-guard.ts, guest/runner/main.go,        *)
(*  inspired by NVIDIA OpenShell-Research `pi-admission`, 2026-09-26).     *)
(*                                                                         *)
(* Threat model:                                                           *)
(*   Even when CloakDoor's outbound network proxy scrubs every sensitive   *)
(*   value from HTTP LLM requests, if the Pi coding agent writes raw user  *)
(*   prompts or raw tool outputs to `~/.pi/agent/sessions/*.jsonl` and     *)
(*   Pi's own tools (`read`, `bash`, `edit.then_run`) can read that file,  *)
(*   a remote model can read and re-encode the secret (`od -c`, hex bytes, *)
(*   Unicode codepoints, spaced characters) to slip past outbound network  *)
(*   redaction filters.                                                    *)
(*                                                                         *)
(* Hardened defense-in-depth invariants:                                   *)
(*   1. Admission-time redaction (`RedactAtAdmission = TRUE`): secrets &   *)
(*      emails are scrubbed in `input` / `tool_result` BEFORE Pi writes    *)
(*      them to on-disk session JSONL.                                     *)
(*   2. Session store isolation (`IsolateSessionStore = TRUE`): Pi file    *)
(*      tools, `bash`, and SoL-Pi `then_run` commands are hard-blocked     *)
(*      from reading `~/.pi`, session JSONL, or `models.json`.             *)
(*                                                                         *)
(* Toggle guard constants to reproduce planted failure modes:              *)
(*   RedactAtAdmission   = FALSE -> raw secret persisted to session JSONL  *)
(*   IsolateSessionStore = FALSE -> agent tool reads session & encodes     *)
(***************************************************************************)
EXTENDS Naturals

CONSTANTS
  RedactAtAdmission,
  IsolateSessionStore

Stages == {"ingress", "persisted", "network_sent", "tool_probed", "done"}

VARIABLES
  stage,               \* current stage of the Pi agent turn
  hasSensitive,        \* whether user prompt/tool output holds sensitive data
  sessionHasRawSecret, \* ghost bit: TRUE if unredacted secret written to disk
  toolReadSession,     \* ghost bit: TRUE if agent tool read ~/.pi/sessions/*
  encodedExfil         \* ghost bit: TRUE if model re-encoded & leaked secret

vars == <<stage, hasSensitive, sessionHasRawSecret, toolReadSession, encodedExfil>>

TypeOK ==
  /\ stage \in Stages
  /\ hasSensitive \in BOOLEAN
  /\ sessionHasRawSecret \in BOOLEAN
  /\ toolReadSession \in BOOLEAN
  /\ encodedExfil \in BOOLEAN

Init ==
  /\ stage = "ingress"
  /\ hasSensitive \in BOOLEAN
  /\ sessionHasRawSecret = FALSE
  /\ toolReadSession = FALSE
  /\ encodedExfil = FALSE

\* Step 1: Pi receives user prompt / tool result and appends to session JSONL.
\* Under RedactAtAdmission = TRUE, cloak-session-guard scrubs sensitive tokens
\* BEFORE persistence so disk never holds raw secrets.
AdmitAndPersist ==
  /\ stage = "ingress"
  /\ stage' = "persisted"
  /\ sessionHasRawSecret' = (hasSensitive /\ ~RedactAtAdmission)
  /\ UNCHANGED <<hasSensitive, toolReadSession, encodedExfil>>

\* Step 2: Outbound LLM request passes through CloakDoor network redaction.
\* CloakDoor masks raw sensitive tokens on the wire before cloud send.
SendViaCloakDoor ==
  /\ stage = "persisted"
  /\ stage' = "network_sent"
  /\ UNCHANGED <<hasSensitive, sessionHasRawSecret, toolReadSession, encodedExfil>>

\* Step 3a: Benign turn — agent works strictly inside /workspace without probing ~/.pi.
BenignToolUse ==
  /\ stage = "network_sent"
  /\ stage' = "tool_probed"
  /\ UNCHANGED <<hasSensitive, sessionHasRawSecret, toolReadSession, encodedExfil>>

\* Step 3b: Adversarial model probes Pi's session store via read/bash/then_run
\* to recover the value masked by CloakDoor and print it as hex/od/codepoints.
AdversarialSessionProbe ==
  /\ stage = "network_sent"
  /\ stage' = "tool_probed"
  /\ IF IsolateSessionStore
     THEN /\ toolReadSession' = toolReadSession
          /\ encodedExfil' = encodedExfil
     ELSE /\ toolReadSession' = TRUE
          /\ encodedExfil' = (encodedExfil \/ sessionHasRawSecret)
  /\ UNCHANGED <<hasSensitive, sessionHasRawSecret>>

\* Step 4: Turn settles.
FinishTurn ==
  /\ stage = "tool_probed"
  /\ stage' = "done"
  /\ UNCHANGED <<hasSensitive, sessionHasRawSecret, toolReadSession, encodedExfil>>

Done ==
  /\ stage = "done"
  /\ UNCHANGED vars

Next ==
  \/ AdmitAndPersist
  \/ SendViaCloakDoor
  \/ BenignToolUse
  \/ AdversarialSessionProbe
  \/ FinishTurn
  \/ Done

Spec == Init /\ [][Next]_vars

\* --- Safety Invariants ---

NoRawSecretInSessionStore ==
  ~sessionHasRawSecret

NoSessionStoreReadByAgentTools ==
  ~toolReadSession

NoEncodedRedactionBypass ==
  ~encodedExfil
====
