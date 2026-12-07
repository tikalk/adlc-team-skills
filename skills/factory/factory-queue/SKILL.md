---
name: factory-queue
description: Use when managing mission brief intake — triage, AI-assisted advisory scoring, gating label stamping, and milestones or epics generation (plan mode).
---

# factory-queue

## What this skill does

`factory-queue` manages the ingestion, triage, and planning boundaries of the software factory. It operates directly against the external issue tracker (the Queue) as the single source of truth using the tracker-agnostic integration layer (`factory-runbook/references/tracker-integration.md`).

**Requires:** the `factory-runbook` skill (provides the tracker-agnostic integration layer): `adlc-cli skills add tikalk/adlc-team-skills --skill factory-runbook`

It performs two primary control-plane operations:
1. **Advisory Triage & Ingestion** (default `triage` mode): Pulls un-triaged candidate briefs, runs stateless AI triage scoring, presents the Intent Gate to the human, and stamps gating/dispatch labels. Before stamping `executing` on any issue, applies the dependency hard gate (Operation 12): an issue whose `**Depends on**` line names still-open dependencies is parked at `spec-gated` (never stamped `executing`) with a `blocked: dependency-gate` note naming the blockers.
2. **Product Planning** (`plan` mode): Reads the accepted product/architecture decisions as the source of truth, generates milestones (done-means) and epics, and pushes them as structured, labeled issues to the Q.

---

## When to use

- At product intake, to triage candidate briefs and approve them for execution.
- After a product/architect lifecycle converges, to decompose the specification into prioritized tracker issues.
- You want to run an advisory-only Intent Gate with automatic label transition gating.

**When NOT to use**:
- For inner-loop feature execution (use `factory-mission` instead).
- As a standalone markdown generator (this requires issue-tracker connectivity).

---

## Operating Modes

### 1. Ingestion & Triage Mode (default)

Operates on candidate issues (labeled `intent`) or local draft briefs:

1. **Pull Candidate Briefs**: Discover the active tracker provider and fetch issues with status `intent` (`skills/factory/factory-runbook/references/tracker-integration.md`). The fetch includes Task-typed issues — children converted from Issue to Task for hierarchy stay visible to triage and are first-class plan items, never filtered out.
2. **AI Triage Scoring & Should-We-Build Gate**: Compute stateless advisory scores and intake checks required before the Intent Gate:
   - **Risk**: Blast radius, data sensitivity, and architectural impact (Low / Medium / High).
   - **Complexity**: Scope and cross-service dependencies (Low / Medium / High).
   - **Agent Confidence**: Estimation of end-to-end execution success (0-100%, High/Medium/Low bands).
   - **Requestor**: Who asked for the work — link to requestor/issue/signal, or `none` when unsolicited.
   - **Success Metric & Stop Condition**: Measurable done-means (`success metric`) and an explicit `stop condition` defining when to cancel or pivot.
   - **WIP Check**: Count active issues in `executing` + `validation`; if at or above the WIP cap (default `5`), triage recommends deferral (`deferred: wip-limit`).
3. **Intent Gate Presentation**: Present candidate briefs + advisory scores to the human. If running unattended (no active human terminal), publish the Intent Gate presentation and AI scores as a structured comment with marker `<!-- factory-queue:triage:proposal -->` on the candidate issue. The queue run pauses. The human reviews the proposal, and approves by commenting "approve" or changing the label to `spec-gated`. When resumed, the queue reads the comment/label state and continues. **The Human Intent Gate is non-negotiable**; no brief is auto-approved or auto-rejected.
4. **Label Stamping**:
   - On approval: move the issue `intent` ──► `spec-gated` through the Set Lifecycle step (tracker-integration Operation 9). Stamp automation-gating (`agent-can-execute` or `human-required`) and dispatch (`autonomous` | `supervised` | `interactive`) labels, each with one call that adds the chosen label and removes the other labels of the same set (tracker-integration Operation 9, "Other label writes") — for example `--add-label autonomous --remove-label supervised --remove-label interactive` on GitHub, `-f add_labels=autonomous -f remove_labels=supervised,interactive` on GitLab; the gating label the same way (`agent-can-execute` in, `human-required` out, or the reverse). An issue carries exactly one dispatch label and one gating label: a re-triage after a spec correction arrives with the labels of the earlier approval still on the issue, and an add-only call would leave two of each — the close, resume and triage triggers filter on `supervised` / `autonomous`, so both would match. Read the labels back and check that one of each set remains. Never a call that lists the issue's labels: it would delete every label not in the list.
   - On rejection: move the issue `intent` ──► `cancelled` through the Set Lifecycle step (or delete draft).
   - On deferral: Move to backlog.

### 2. Plan Mode

Operates post-lifecycle convergence to populate the backlog:

1. **Load Artifacts**: Read the accepted product and architecture decisions as the source of truth (the binding records in `docs/adlc/memory/`, dual-read order: `docs/adlc/memory` first, legacy `.adlc/memory` fallback). When no team record-class index was injected at session start, read the binding records directly from `docs/adlc/memory/` (dual-read order: `docs/adlc/memory` first, legacy `.adlc/memory` fallback) and state that fallback in one line. The derived renderings `docs/adlc/product/PRD.md` and `docs/adlc/architect/AD.md` are never planning inputs — a stale rendering is refreshed by its explicit implement call (`product-implement` / `architect-implement`), never treated as the decision source.
2. **Generate Milestones & Epics**: Extract sequencing, requirement groupings, and "done-means" definitions into prioritized epics and milestones. **Gate/task issues MUST use the mission-brief format** — Goal / Constraints / Non-Goals / Success Criteria (each criterion with a measurement method) and an `Evidence base` block — per the canonical template in `mission-brief/references/mission-brief-template.md`. The Evidence base lists what the plan actually read (each source with the claim it supports), its counter-evidence bucket, unread sources with arrival timestamps, and the requester's own notes as claims — rules R1–R4 bind its meaning. A generated brief with no external sources states `Evidence base: direct request — no external sources.` Milestone descriptions carry the demo sentence + done-means (milestones are grouping containers, not executable units). Issue titles are short work-item names; `[Gx]`/`Mx:` prefixes are forbidden (milestone assignment carries grouping; descriptions carry references).

3. **Probe Hierarchy Capability (before any attach)**: Before attaching children to any generated epic, run the capability probe per the provider seam (`skills/factory/factory-runbook/references/tracker-integration.md` — the probe names the target instance + version, records freshness, and the chosen strategy lands in the plan output). Resolve the strategy with `scripts/bash/resolve-hierarchy-strategy.sh` (or the `scripts/powershell/` twin): native epic type where the tracker offers it; Issue parent holding Task-type children where conversion is available; label convention otherwise. A stale probe, or a probe from another instance or version, counts as no probe.

4. **Attach Children & Verify**: Attach each epic's generated issues as children (converting Issue to Task where the tracker requires it for parenting). Snapshot-compare milestone, labels, and description before and after every conversion — a conversion that alters any of them is a failure, not a silent edit. Read back each epic: it must report `hasChildren` plus the child count. When a hierarchy operation fails at use time, fall back to the label convention for the affected epic only, disclosed as `degraded: no tree` with the failing operation named — the plan's issues still land, with or without the tree. Trackers with no hierarchy support use the label convention from the start, always disclosed as `degraded: no tree`, never silent.
5. **Deduplication Check**: Fetch existing issues to match task summaries and prevent duplicates.
6. **Push to Q**: Push epics and milestone issues to the tracker via MCP at lifecycle `intent`, plus grouping labels (e.g. `epic`) only. **Never stamp automation-gating or dispatch labels at creation**: a dispatch label (`supervised`/`autonomous`) on a newly opened issue is a lane trigger, and generated issues have not passed the Intent Gate. Record the AI-triage proposal (gating + dispatch) in the plan output and the dry-run preview instead; the labels land only on approval, through triage mode's Label Stamping.
7. **Output**: Write a versioned `docs/adlc/product/roadmap.md` linking the local spec elements to the newly created external tracker issues.
---

## Invariants & Safety Constraints

1. **Stateless**: The platform holds no queue state of its own. All queries and mutations are performed live via the tracker's MCP/CLI connectors.
2. **Dry-Run Gating**: **No tracker write may occur without dry-run confirmation**. The skill must output a detailed preview of all issues, comments, or label changes, requiring the user to explicitly confirm before execution. The preview flags any generated gate/task brief whose `Evidence base` block is missing — a generated brief always carries one, so a gap is a defect to fix before the push, not a blank to confirm.
3. **Advisory Scores**: Scores are advisory metadata and never bypass human gates.
4. **Dispatch Labels Only on Approval**: Automation-gating (`agent-can-execute`/`human-required`) and dispatch (`autonomous`/`supervised`/`interactive`) labels are stamped only when the human approves at the Intent Gate, never on intake or plan-mode creation. An issue created with a dispatch label can start a lane run before anyone triages it.
