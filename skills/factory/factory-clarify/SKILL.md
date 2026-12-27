---
name: factory-clarify
description: Use when pending decision drafts piled up across classes and need one human-supervised reconcile — inventory, per-class clarify, alignment report.
disable-model-invocation: true
---

# factory-clarify

Cross-class decision-ledger reconciler: inventories pending drafts across
all five record classes, routes each class to its owning clarify skill in
one human-supervised session, and reports which compiled documents (`AD.md`,
`PRD.md`) newly accepted records make stale.

## In a factory run — read this first

Never invoked from `autonomous` runs (no human to rule). The engine runs
each `type: command` step unattended; the `type: gate` after it is the
human approval. **Before you return, always:** write a one-line
`conclusion` into `ADLC_STEP_OUTPUT` (plus `mr_url` when the run opened or
reused one), whatever the outcome.

## What this skill does

A **Kind-A orchestrator** per `factory-runbook/references/executor.md`,
sibling of `factory-mission` / `factory-intent` — not a sixth validator.
Three steps:

1. **Inventory** — `scripts/bash/inventory.sh` (PowerShell twin alongside)
   scans `.adlc/drafts/{adr,pdr,cdr,chdr,evals}/`, emitting one pending-by-class
   table with the oldest pending age per class (frontmatter `date:`, else
   file mtime). Run it from the workspace root: it reconciles the
   workspace store only, and exits 1 naming the root when started in a
   child repo (no `.adlc/drafts`, `.gitmodules` or `.adlc/workspace.yml`
   above). One vocabulary, in `scripts/bash/ledger-lib.sh` (PowerShell
   twin alongside), governs every script: records are the files the leaf
   skills write (`ADR-`, `PDR-`, `CDR-`, `ChDR-`, `EVAL-*.md`), so indexes
   and stray files are never drafts; a record's decision status is OKF v0.3
   frontmatter `x-adlc-status` when present (a retired lifecycle `status:`
   such as `deprecated`/`superseded` still hides a legacy accepted value),
   else its `### Status: **X**` heading when it has one (the form
   `change-init` writes) for ChDR, else its frontmatter `status:`. An ADR,
   PDR, ChDR or eval is pending while that status is `proposed`, `draft` or
   `discovered` (the set the leaf clarify skills count; no status is not
   pending); a CDR is pending when its status is empty or one of the open
   statuses (`proposed`, `draft`, `raw`, `captured`, `clarified`,
   `discovered`, `pending`, `handed off`), matching team-boot and
   memory-stats; accepted, rejected and retired statuses never count.
   Drafts already ruled on wait for promotion, not clarify. The
   workflow passes `record_ids` to the inventory, which writes per-class
   counts and ids to the step output: explicit record IDs drain exactly
   those records, no IDs drains everything. A class with nothing pending
   opens no clarify step and no gate, so empty drafts open no gate at all.
   `scripts/bash/select-records.sh` lists the same selection for a plain
   session.
2. **Clarify** — one `type: command` step per class delegating to the owning
   leaf skill (`architect-clarify`, `product-clarify`, `change-clarify`,
   `team-levelup` for CDRs, `evals-clarify`), then `commit-drafts.sh <class>`,
   then, as a separate top-level step, a scope-pinned `context.records` gate
   on that class's record glob (`.adlc/drafts/adr/ADR-*.md`, …;
   `records`/`since` only). The leaves do not commit and a context gate halts
   on uncommitted records, so the commit step commits exactly the gate's
   glob, leaves every other path alone, and is a no-op when nothing changed.
   The commit lands on the branch that is checked out (the default branch
   too, in a plain local session), runs the repo's commit hooks, needs a git
   identity, and is never pushed: run on a work branch and push it yourself.
   The gate is its own `if` step because the engine re-runs a paused step's
   whole parent body on resume; inside the lane, a resume would re-run the
   clarify agent, move the head, and refuse the approval. A reject aborts
   the run (`on_reject: abort`), but the class's clarify commit stays on the
   branch: its records already carry their new status, so a plain re-run
   finds nothing pending for that class. To re-clarify, revert that commit
   (`git revert <commit-<class> sha>`) and run the workflow again. The workflow calls the bash scripts; the PowerShell
   twins are for plain Windows sessions and are kept in parity by tests.
   Each gate has its own verdict input (`adr_verdict`, `pdr_verdict`,
   `chdr_verdict`, `cdr_verdict`, `evals_verdict`), so approving one class
   never approves another. Three classes are two-step: after the ADR gate
   approves, `promote-adr` re-invokes `architect-clarify --promote <ids>`,
   the gate-triggered second pass that runs `move_adr` (drafts → memory) on
   the selected ADRs now Accepted; after the PDR gate, `promote-pdr` does the
   same through `product-clarify --promote <ids>` and `move_pdr`. Both gates'
   globs list `.adlc/drafts/` paths, which is what makes that answer a
   promotion trigger. `change-publish` runs after the ChDR gate approves, on
   the selected ChDR ids only. A reject aborts before any of these. `team-levelup` takes no record ids, so CDR
   selection is class-wide. Workflow scripts resolve from
   `$ADLC_WORKFLOW_DIR`, so the workflow runs wherever the skill is installed.
   All five leaves declare `disable-model-invocation: true`, so delegation
   goes through `workflow.yml` `type: command` steps (the
   `factory-intent/workflow-architecture.yml` precedent) — never through the
   Skill tool, never by reimplementing a validator.
3. **Alignment report** — `scripts/bash/alignment-report.sh` reads accepted
   records from both places they live: `.adlc/drafts/{adr,pdr}/` (accepted in
   place by the gates, until the post-gate promote step moves them) and the
   promoted memory root — canonical `docs/adlc/memory/` (nested
   `<class>/<sub-system>/` folders), falling back to `docs/adlc/memory/` and
   legacy `.adlc/memory/`. Only record files with decision status `accepted`
   (or legacy `completed`) count; superseded, deprecated and pending records
   never do. Times are last-commit times for tracked,
   unmodified files (stable across clones), else mtimes. It compares the
   newest against `docs/adlc/architect/AD.md` / `docs/adlc/product/PRD.md` and names the follow-up: a newer
   accepted ADR → `AD.md` stale → `factory-intent` architecture-lane refresh
   (`workflow-architecture.yml`); a newer accepted PDR → `PRD.md` stale →
   product-lane refresh (`workflow-product.yml`), else `factory-init`
   `--refresh`. Reports only — never writes `AD.md` or `PRD.md`.

## When to use

- Operator-invoked ledger drain between lanes: `factory-clarify` with no
  arguments reconciles every pending draft in every class.
- Scoped reconcile: `factory-clarify ADR-x CDR-y` routes exactly those records.
- From `factory-mission` at the `spec-gated` gate under `interactive` or
  `supervised` dispatch (never `autonomous`): pass the drafts the session
  captured, or drain everything. Gate mechanics use `adlc-cli workflow state`
  `pause` / `advance` / `verdict`, compatible with the executor contract.

**When NOT to use**:

- For generating decisions from one intent (use `factory-intent`).
- From `autonomous` runs — no human to rule on the records.
- As a stage precondition: zero pending drafts is NOT required for
  `spec-gated → executing`. Drafts are backlog, not blockers.

## Interface

`factory-clarify [record-ids…]` — no arguments means all pending drafts in
all classes; a record list means exactly those records. No modes. The human
rules on every record at its class gate (`hybrid` supervision); this skill
has no approval authority of its own.

## Human hand-off (plain session)

The leaf skills require direct human invocation, so in a plain session hand
the operator the record list instead of invoking anything:

```text
factory-clarify inventory: N pending (A ADR · P PDR · C ChDR · D CDR · E evals).
Run /architect-clarify on <adr records>, /product-clarify on <pdr records>,
/change-clarify on <chdr records>, /team-levelup on <cdr records>,
/evals-clarify on <evals records>; then recompile via factory-intent if the
alignment report names AD.md or PRD.md stale.
```
