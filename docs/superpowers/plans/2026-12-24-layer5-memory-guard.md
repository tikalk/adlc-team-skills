# Layer 5 Implementation Plan — memory-guard & Deterministic Policy Enforcement

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship Layer 5: `x-adlc-policy` clause compilation into `docs/memory/policies/memory-guard.yml`, the `memory-guard.{sh,ps1}` pre-tool policy guard, trace-replay verification, and the `pre_tool_use` enforce contract in adlc-cli.

**Architecture:** Policy clauses live as `x-adlc-policy` frontmatter on OKF records; `memory-index` compiles them into one canonical bundle (Contract 3). `memory-guard` evaluates each mutating tool call against the bundle before execution, emitting one-line JSON verdicts. A replay simulator re-runs the bundle against recorded tool-call traces to report "would have denied N calls" before any clause promotes log-only → enforce. The adlc-cli hook change (separate repo) flips the `mode` switch.

**Tech Stack:** Pure Bash + PowerShell; `jq`; pytest; adlc-cli repo (`adlc-cli/src/hooks.mjs`) for the hook contract.

**Spec:** `docs/superpowers/specs/2026-11-29-memory-system-improvement-design.md` §6.5 · **Contracts:** `docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md`

## Global Constraints

- `memory-guard.yml` is compiled only (by `memory-index`) — never hand-edited.
- Guard stdout verdict is exactly one line: `{"decision":"deny|allow|warn","reason":"...","record":"..."}`.
- Failure modes: guard crash/timeout/corrupt policy ⇒ fail-closed when unattended (`ADLC_RUN_ID` set), fail-open with loud warning + audit line when attended.
- Default rollout mode is `log-only` in `.hooks.json`; `enforce` is opt-in per project.
- Zero `.py` under `skills/`; `jq -n` for JSON emission; pytest green per task.
- Judgment-heavy guidance never becomes policy — only mechanical invariants (paths, tool sequences, secret patterns, allowlists).

## Review Focus

- Guard crash mid-policy-load in an unattended run — must deny (fail-closed), not hang or allow (test pins this).
- Path glob with braces `docs/memory/{adr,pdr}/**` — brace expansion must work in the matcher, not be treated as literal (test pins this).
- A record edited via allowed clarify promotion command (`move_adr`) in unattended mode — must be allowed despite accepted-path write (allow-overrides-deny ordering, test pins this).
- Session draft cap — the Nth draft write in one session must be denied with cap reason, N−1 allowed (test pins this).
- Two clauses matching one call (deny + allow) — precedence is allow > warn > deny documented and pinned by test, so compile-time conflict check only flags exact contradictions.

---

### Task 1: `x-adlc-policy` clause compiler in `memory-index`

**Files:**
- Modify: `skills/memory/memory-tools/scripts/bash/memory-index.sh` (+ ps1 twin)
- Test: `tests/unit/test_memory_guard_policy.py`

**Interfaces:**
- Consumes: OKF records with optional `x-adlc-policy:` frontmatter list.
- Produces: after normal index compile, writes `docs/memory/policies/memory-guard.yml` per Contract 3 (clauses sorted by id; `version: 1` header; skip non-mechanical prose with a compile note).

- [ ] **Step 1: Failing test** — fixture store: one record with 2 valid clauses + 1 judgment-heavy clause; assert 2 clauses compiled, prose skipped with note, deterministic output (sha256 equal across runs). **Step 2: FAIL.** **Step 3: Implement** in memory-index (both shells). **Step 4: PASS.** **Step 5: Commit** `feat(memory-index): compile x-adlc-policy clauses into memory-guard.yml`.

### Task 2: `memory-guard` matcher core

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-guard.sh` (+ ps1 twin)
- Test: `tests/unit/test_memory_guard.py`

**Interfaces:**
- Consumes: compiled bundle (Task 1); stdin JSON tool-call `{"tool":"write","path":"...","command":"..."}`.
- Produces: `mg_match <call.json> <bundle.yml>` → best-matching clause or empty; brace-glob matcher `mg_globmatch`; precedence allow > warn > deny.

- [ ] **Step 1: Failing tests** — brace glob match; deny+allow same call ⇒ allow wins; no match ⇒ allow with no clause. **Step 2: FAIL.** **Step 3: Implement matcher.** **Step 4: PASS + ps1 parity.** **Step 5: Commit** `feat(memory-guard): clause matcher with precedence`.

### Task 3: `memory-guard` CLI + attended/unattended isolation + audit log

**Files:**
- Modify: both guard scripts (main)
- Test: `tests/unit/test_memory_guard.py` (append)

**Interfaces:**
- Produces: `memory-guard --check` reads stdin call JSON, prints Contract 3 verdict line, appends `.adlc/policy-audit.jsonl`; `ADLC_RUN_ID` set ⇒ unattended; crash path (corrupt bundle) ⇒ deny unattended / warn attended; exit codes: 0 allow, 1 deny, 2 infra error.

- [ ] **Step 1: Failing tests** — unattended write to accepted record ⇒ deny line + exit 1; same call attended ⇒ warn; corrupt bundle unattended ⇒ deny; `move_adr` command ⇒ allow. **Step 2: FAIL.** **Step 3: Implement.** **Step 4: PASS.** **Step 5: Commit** `feat(memory-guard): CLI verdicts with attended/unattended isolation`.

### Task 4: Trace-replay simulator

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-guard-replay.sh` (+ ps1)
- Test: `tests/unit/test_memory_guard_replay.py`

**Interfaces:**
- Consumes: bundle (Task 1); trace file (JSONL of recorded calls, same schema as stdin).
- Produces: `memory-guard-replay --trace <jsonl> --bundle <yml>` → summary `{"total":N,"would_deny":n,"denied":[]}` via `jq -n`; used to report "would have denied N historical calls" before enforce promotion.

- [ ] **Step 1: Failing test** — 10-call trace with 2 policy-violating calls: assert counts and the 2 ids listed. **Step 2: FAIL.** **Step 3: Implement.** **Step 4: PASS.** **Step 5: Commit** `feat(memory-guard-replay): pre-activation trace simulation`.

### Task 5: `.hooks.json` registration + adlc-cli enforce contract (separate repo)

**Files:**
- Modify: `adlc-cli/src/hooks.mjs` + `.hooks.json` template (adlc-cli repo — second worktree/branch `feat/pre-tool-use-enforce`)
- Test: adlc-cli's own test suite

**Interfaces:**
- Consumes: `memory-guard --check` (Task 3).
- Produces: `pre_tool_use` entries accept `mode: "log-only" | "enforce"`; log-only appends audit only; enforce blocks on exit 1 with the guard's JSON as the denial reason; matcher template wiring `memory-guard` on `write|edit|bash`.

- [ ] **Step 1: Failing test in adlc-cli** — enforce-mode hook with a guard exiting 1 blocks the tool call and surfaces the JSON reason; log-only never blocks. **Step 2: FAIL.** **Step 3: Implement in adlc-cli.** **Step 4: PASS adlc-cli suite.** **Step 5: Commit + PR in adlc-cli repo** `feat(hooks): pre_tool_use enforce mode with deterministic denial`.

### Task 6: Lane integration gate

- [ ] **Step 1:** Full `pytest tests/unit/ -q` green in skills repo; adlc-cli suite green in its repo. **Step 2:** Replay simulator against a recorded session trace: report the would-deny count (expected small; investigate surprises). **Step 3:** Rebase on `main`, push, open PR citing plan + contracts. Ship `log-only` default; `enforce` promotion is a separate human decision after clean replay.
