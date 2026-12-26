---
name: factory-runbook
description: Use when a factory run must post its changes — check out the run branch, commit a step's allowlisted paths, push only that branch, and open or reuse one draft MR/PR with milestone/assignee ownership. Also the shared home for factory run contracts (executor, tracker integration, lanes, brief and provider templates).
reference-only: true
disable-model-invocation: true
---

# factory-runbook


> **Scope rule**: scripts stay skill-local — never source a script from another skill. For another skill's operations, invoke that skill (e.g. `architect-clarify`, `product-clarify`, `team-boot`) via the Skill tool; for its documents, follow the `Requires` line. `scripts/` and `references/` below are relative to this skill. `{REPO_ROOT}` denotes the project root (where `.adlc/` lives).

## What this skill does

`factory-runbook` is the shared run mechanics of the software factory. It has
two halves:

1. **Publish procedure** (below) — the deterministic branch → commit → push →
   draft-MR/PR sequence every factory run ends with. Factory orchestrators
   read the procedure and run the helpers in `scripts/` directly for their
   publish step; the skill itself is never invoked.
2. **Run contracts** (`references/`) — the executor loop, tracker
   integration, lanes, brief/provider templates, and run-context rules that
   factory skills borrow by path instead of copying.

It never approves or merges. The engine's gate after the step is the approval.

**Reference-only rule:** this skill is reference-only — never
invoke it via the Skill tool. Orchestrators read the procedure below and run
the helpers in `scripts/` directly.

**Direct-invocation guard:** publishing needs a run context — `ADLC_RUN_ID`
(and usually `ADLC_ISSUE_REF` plus `ADLC_STEP_OUTPUT`) from a workflow run, the
lane's `WORKFLOW_INPUTS` in a raw lane run (reviews, `autonomous` missions:
`bash scripts/bash/run-context.sh` prints `factory_run=yes` and the `run_id` /
`issue_ref` to use, and the helpers below adopt it on their own), or explicit
orchestrator-provided args (orchestrator name, step id, output type, paths).
Never invent a branch name, a step, paths to commit, or a run id, and never
set `ADLC_RUN_ID` by hand. Without a run context and without them, state what
is missing and stop.

---

## Publish procedure — read this first

**Requires:** nothing — this skill is self-contained. (Borrowers declare the
reverse: `adlc-cli skills add tikalk/adlc-team-skills --skill factory-runbook`.)

1. **Start:** `bash scripts/bash/run-branch.sh [--kind <intent|code>]`
   — on Windows, the PowerShell twin (every helper has one under
   `scripts/powershell/`). Checks out the run branch (`factory/intent/<repo>-<iid>`
   from `ADLC_ISSUE_REF` for intent runs — the default; `factory/mission/<repo>-<iid>`
   with `--kind code` for mission code runs) in the project root, reusing it
   or continuing from `origin`. A new code branch starts from origin's default
   branch, never from the checked-out intent branch, so the intent step's
   drafts stay out of the code MR. **Target branch:** when the run was
   dispatched against another branch (`ADLC_TARGET_BRANCH`, else
   `WORKFLOW_INPUTS.target_branch`; `bash scripts/bash/target-branch.sh`
   prints it), that branch takes the default branch's place — a new run
   branch starts from `origin/<target>`, and step 3 opens the MR into it. A
   target that is invalid or missing on `origin` stops the helper (exit 2):
   it never falls back to the default branch, and neither do you
   (`references/run-context.md`). Shared by both intent lanes and with
   re-dispatches. Without a run context (`ADLC_RUN_ID`, or the lane's
   `WORKFLOW_INPUTS.run_id` adopted through `scripts/bash/run-context.sh`)
   this is a no-op.
2. Run the lifecycle steps. After **each** step that changed files:
   `bash scripts/bash/commit-step.sh --orchestrator <name> --step <id> --output-type
   <draft|decision|artifact-ref|findings> --summary "<one line, no issue text>"
   --records <IDs> -- <paths the step wrote, moved or deleted>`. Stages ONLY
   allowlisted paths; prints `sha: <sha>` or `sha: none` for the
   step's bus marker.

   **Security: Path Allowlist Enforcement**:
   - `commit-step.sh` receives user-influenced paths after `--`. The script must reject:
     - Absolute paths (must be relative to `REPO_ROOT`)
     - Paths containing `..` traversal components
     - Paths outside the hardcoded allowlist (e.g., `.adlc/drafts/`, `docs/adlc/`, `tests/`, `src/`)
     - Symlinks that resolve outside `REPO_ROOT`
     - Paths containing null bytes or shell metacharacters
   - The script must exit non-zero (fail closed) if any path is rejected, rather than staging a subset.
   - The `--` separator must be used to prevent option injection (e.g., `--paths` starting with `-`).
3. **Before returning, always:** `bash scripts/bash/open-mr.sh [--kind <intent|code>]` —
   pushes the run branch only, finds or opens one draft MR — into the run's
   target branch when it has one, else the default branch — (merge commit, no
   squash; Issue milestone applied inline, Issue assignees else the
   runner's own account, per `tracker-integration.md` Operation 11; the
   deterministic resolver `scripts/bash/resolve-mr-ownership.sh`
   itself runs at caller/completion, not inside `open-mr.sh`), and the
   `agent-authored` stamp likewise lives at completion (mission Phase 6,
   orchestrator §7 hygiene — not in this helper). It writes `mr_url` to
   `ADLC_STEP_OUTPUT`. Pass
   `--kind code` for code missions (`factory/mission/*` branch). Call it
   whatever the outcome — an empty run opens nothing and the gate shows no
   link. Also write a one-line `conclusion` into the same JSON object,
   preserving existing keys.
4. **Never ask for approval** or wait for an answer here. A helper's non-zero
   exit (refused path, missing committer identity, tracker scope) stops the
   run — report it, do not work around it.

Outside a factory run the helpers do nothing unless the user opted in
(`adlc.commit_steps: true` in `.adlc/init-options.json`, or `--commit`
forwarded to `commit-step.sh`); `run-branch.sh` and `open-mr.sh` never act
without a run context (`scripts/bash/run-context.sh` prints `factory_run=no`).

Only a factory orchestrator following this procedure commits, pushes and
opens the MR, and only through these helpers; lifecycle skills never do.

**Lifecycle labels:** `bash scripts/bash/set-lifecycle.sh --issue <ref> --to
<state>` is the Set Lifecycle step of `references/tracker-integration.md`
Operation 9 as one command: it adds the target, removes every other lifecycle
label in the same call, re-reads the labels and exits 0 only when exactly the
target remains (1: another lifecycle label is still there; 2: usage or
tracker error). `--issue` defaults to the run's issue.

**Run-end reconcile:** `bash scripts/bash/settle-run.sh --run-status
<succeeded|failed> --checks <passed|failed|none> --since <ISO time the run
started> [--issue <ref>]` is the one place that decides the label (edge 8 or
12) at the end of a run, from the agent's result, the checks' result and the
open MR together. **No runner calls it yet.** Each one (the lane workflow,
`adlc-cli run`, a CI job, a local mission) is to call it once, after the run
and its checks, never after a `--plan` phase or a gate wait and never from
inside a run; until then `factory-mission` step 3 still moves the label,
before the checks. `--checks none` means the runner has no checks step; the
flag is required. It moves the issue to `validation` only when the run
succeeded, the checks passed (or there are none), the issue's one lifecycle
label is `executing` (`executing` beside another one is exit 1, except
`validation` left by a half-done move), the newest record since `--since` does
not say blocked, failed, no-op or ended, and a code MR/PR from the mission
branch is open (a draft counts; the records branch does not). It posts one note
about the move. A failed run or failed checks take edge 12 instead (`executing`
to `spec-gated`, with a `factory-run:ended` note), only while the issue is
still on `executing`, so a move the runtime already made stays. A retry
finishes a half-done move: on a failure that is `spec-gated` left beside
`executing`, while `validation` beside `executing` is exit 1. Code on another
host than the issue is not seen. The caller must not call it while another run
holds the issue.

**Completion record:** `bash scripts/bash/post-completion.sh --outcome
<done|no-op|blocked|failed> --conclusion "<one line>" [--mr-url <url>]...
[--details-file <md>]` leaves a mission run's one completion record on its
issue (`<!-- factory-mission:step=complete … run=<run id> … outcome=… -->`;
blocked/failed records also carry the `factory-run:ended` marker). It writes
records only, never labels. The run id
comes from the run context only; a run whose newest record already says this
outcome posts nothing, and a different outcome (the run was retried or resumed
and ended differently) is posted as a record that names the one it replaces;
the record is read back over every page of the thread (exit 0 only when it is
on the issue). `--mr-url` repeats, one per MR/PR of the run; the record then
carries `<!-- factory-mission:mr_urls run=<run id> urls=<url>,<url> -->`, and
the same outcome with a changed list (the pointer bump appended) is posted
again so the newest record holds the whole list.

**Settle the lifecycle:** `bash scripts/bash/settle-mission.sh <payload.json>`
answers rows 9 and 10 of the transition table from the merge state of every
`mr_urls` entry: `done` only when all merged, `cancelled` on a close with an
entry unmerged or nothing merged, otherwise `validation` — plus whether to
close or reopen the issue and, for a workspace mission whose child MRs all
merged, the merged SHAs to open the pointer-bump MR at. Pure computation:
the caller reads the marker and the hosts; payload and output are in the
script header.

**Proof of work:** `bash scripts/bash/check-proof-of-work.sh --issue <ref>
--summary-file <md>` checks the mission's ledger
(`.adlc/workflows/runs/<run id>/proof-of-work.json`, one entry per item of
the issue's `## Definition of Done`) against the issue: exit 0 every item
done (not-applicable items disclosed with their reason), 3 some skipped and
disclosed, 1 an item unaccounted for / `done` without evidence / "pending" as
a reason, 2 usage or read error — including an issue with no
`## Definition of Done` section, where the mission skips the check and says so
in the completion record. It checks that every item is accounted for in a
ledger the mission wrote about itself, not the work: `"evidence": "done"`
passes. The summary block goes into the completion record. Policy for skipped
items (owner decision, SF-SKILL-07): accepted when
disclosed (exit 3); pass `--fail-on-skip` to make any skip fail (exit 1).

---

## Run contracts (`references/`)

| File | Borrowed by |
|--|--|
| `executor.md` | every Kind-A orchestrator (step schema, run state, lanes, gates, converge) |
| `tracker-integration.md` | tracker-integrated skills (comment bus, labels, lease, provider ops, MR ownership) |
| `lanes.md` | lane-based dispatch consumers |
| `mission-brief-template.md` | brief/milestone authors (queue, orchestrator) — canonical home `mission-brief/references/` |
| `issues-provider.yml` | provider resolution template (setup writes the repo copy) |
| `run-context.md` | run-mode vs local-session rules |
| `project-contract.md` | consumer projects — what their `REVIEW.md`, `AGENTS.md`, skills and workflow override may and may not change in a factory run |
| `mission-template.yml` | run policy defaults (execution, supervision, budgets) |
