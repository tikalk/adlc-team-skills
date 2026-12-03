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
   file mtime). A draft is pending while its `status:` is `proposed` or
   absent; drafts already ruled on wait for promotion, not clarify. Index
   files (`adr.md`, `cdr.md`, `chdr.md`, `pdr.md`) are never drafts. The
   workflow passes `record_ids` to the inventory, which writes per-class
   counts and ids to the step output: explicit record IDs drain exactly
   those records, no IDs drains everything. A class with nothing pending
   opens no clarify step and no gate, so empty drafts open no gate at all.
   `scripts/bash/select-records.sh` lists the same selection for a plain
   session.
2. **Clarify** — one `type: command` step per class delegating to the owning
   leaf skill (`architect-clarify`, `product-clarify`, `change-clarify`,
   `team-levelup` for CDRs, `evals-clarify`), each followed by a scope-pinned
   `context.records` gate on that class's drafts glob (`records`/`since` only).
   Each gate has its own verdict input (`adr_verdict`, `pdr_verdict`,
   `chdr_verdict`, `cdr_verdict`, `evals_verdict`), so approving one class
   never approves another. ChDR is the one two-step class: `change-publish`
   runs after its gate approves. `team-levelup` takes no record ids, so CDR
   selection is class-wide. Workflow scripts resolve from
   `$ADLC_WORKFLOW_DIR`, so the workflow runs wherever the skill is installed.
   All five leaves declare `disable-model-invocation: true`, so delegation
   goes through `workflow.yml` `type: command` steps (the
   `factory-intent/workflow-architecture.yml` precedent) — never through the
   Skill tool, never by reimplementing a validator.
3. **Alignment report** — `scripts/bash/alignment-report.sh` diffs accepted
   records under `docs/adlc/memory/` (legacy `.adlc/memory` fallback)
   against `docs/adlc/architect/AD.md` / `docs/adlc/product/PRD.md` mtimes and names the follow-up: a newer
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
