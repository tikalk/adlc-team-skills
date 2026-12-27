---
name: team-levelup
description: Use when a session ends to extract CDRs, score confidence, batch review, promote accepted CDRs to project memory (Stage 1), or upstream org-candidate CDRs to team-ai-directives via /team-levelup --upstream (Stage 2). Auto-triggers on session_end event. Also invoked from team-boot's Class Boots catalog for CDR descriptor matches.
disable-model-invocation: true
scripts:
  sh: scripts/bash/team-levelup.sh
  ps: scripts/powershell/team-levelup.ps1
---

# team-levelup

## What this skill does

Two-stage OKF v0.3 CDR lifecycle — extracts reusable patterns from the completed
session as slug-only local drafts, scores confidence, presents for batch review
with scope selection (`project` or `org-candidate`), promotes accepted CDRs into
project memory (Stage 1), and upstreams approved `org-candidate` records as a
draft PR to `team-ai-directives` via `/team-levelup --upstream` (Stage 2).

Replaces the former `levelup-specify`, `levelup-clarify`, and `levelup-publish`
skills with a single streamlined workflow.

_Searched N CDRs, K matched._ 0 rows matched → emit the section heading +
the searched line only — no table, never a table header.

When no local context-module or project CDR records exist in the current working
directory and the directory sits inside a workspace (detected via a `.gitmodules`
marker in an ancestor), read the workspace root's `docs/adlc/memory/` (or
`docs/adlc/memory/` transition / `.adlc/memory/` legacy) records instead.

## When to use

Invoke at the START of a matching task — before planning the todo list and
before implementation — so the CDR context informs planning.
Never defer to session end.

- **Session end (automatic)**: `.events.json` maps `session_end` → this skill
- **Manual invocation**: `/team-levelup` after completing work (Stage 1 local capture & promotion)
- **Upstream sync**: `/team-levelup --upstream` to promote `org-candidate` project CDRs to `team-ai-directives` (Stage 2)
- **Before closing a branch**: Extract project and team-wide learnings

### When NOT to use

- **Brownfield discovery**: Use `/team-init` to scan existing code
- **ADR/PDR/ChDR capture**: Use the respective clarify skills (architect-clarify, product-clarify, change-clarify)

## Storage

CDR promotion follows a two-stage OKF v0.3 storage model:

1. **Local pending drafts** live in the working repository under `.adlc/drafts/cdr/` using slug-only filenames (`CDR-<slug>.md`, max 60 characters; numeric IDs are rejected):
   ```
   <repo>/
   ├── .adlc/drafts/cdr/
   │   └── CDR-prefer-pure-shell-twins.md     # Pending slug-only draft
   └── <memory_root>/cdr/                     # docs/adlc/memory/ (canonical) -> docs/adlc/memory/ -> .adlc/memory/
       ├── cdr.md                             # Compiled family index (memory-index)
       └── <sub-system>/
           ├── index.md                       # Compiled sub-system index (no frontmatter)
           └── CDR-prefer-pure-shell-twins.md # Stage 1 accepted project CDR (OKF v0.3)
   ```
2. **Org-wide directives (Stage 2)** live in `team-ai-directives`:
   ```
   team-ai-directives
   ├── main branch:
   │   ├── CDR.md                             # Org CDR index
   │   └── context_modules/                   # Accepted org CDRs (via draft PR)
   └── adlc branch (orphan):
       └── reports/
           ├── sessions/<user>/<YYYY-MM>.md
           ├── projects/<project>.json
           └── confidence-scores.json
   ```

Main branch of `team-ai-directives` has NO drafts directory — only accepted org CDRs in `context_modules/`.

## Process

### Phase 0: Environment Setup

Run the setup script (Bash or PowerShell twin):

```bash
scripts/bash/team-levelup.sh --setup
# PowerShell:
# scripts/powershell/team-levelup.ps1 --setup
```

Parse JSON for:
- `REPO_ROOT` — current repository root
- `TEAM_AI_DIRECTIVES` — configured org directives path
- `BRANCH` — active branch
- `LOCAL_CDR_DRAFTS_DIR` — `<repo>/.adlc/drafts/cdr`
- `PROJECT_CDR_DIR` — `<memory_root>/cdr` (resolved via `docs/adlc/memory/` → `docs/adlc/memory/` → `.adlc/memory/`)
- `UPSTREAM_CANDIDATES` — count of `x-adlc-scope: org-candidate` records in `PROJECT_CDR_DIR` lacking `x-adlc-upstreamed:`

Stage 1 (local draft capture and project-memory promotion) works even when `TEAM_AI_DIRECTIVES` is not configured. Stage 2 (`/team-levelup --upstream`) requires `TEAM_AI_DIRECTIVES` — if absent, stop and ask the user to run `/team-setup`.

**Security: Path Validation**:
1. Ensure `REPO_ROOT` resolves to an absolute directory and exists.
2. Verify `TEAM_AI_DIRECTIVES` resolves strictly inside `REPO_ROOT` or is an allowed external path (if configured as absolute). Reject if it contains `..` traversal, null bytes, or shell metacharacters.
3. When writing to `reports/sessions/<user>/<YYYY-MM>.md`, validate `<user>` is a safe plain filename (no path separators, no `..`).
4. Ensure all report paths resolve inside `TEAM_AI_DIRECTIVES` and do not escape via symlinks.

### Phase 1: Extract CDRs from Session

Review the current session to identify reusable patterns:

1. What did the user ask for?
2. What did the agent do? (file changes, key decisions, approach)
3. What reusable patterns emerged?
4. What files were created/modified? (`git diff --stat`, `git log --oneline -10`)

For each pattern:

1. Mint a collision-free slug-only ID (`CDR-<slug>`, `<= 60` chars; numeric IDs rejected):
   ```bash
   scripts/bash/helpers.sh --mint-cdr "<Short descriptive title>"
   # PowerShell:
   # scripts/powershell/helpers.ps1 --mint-cdr "<Short descriptive title>"
   ```
   Collision checks cover `.adlc/drafts/cdr/`, `<memory_root>/cdr/`, and `team-ai-directives/context_modules/`.
2. Create a local CDR draft file at `.adlc/drafts/cdr/CDR-<slug>.md` with OKF v0.3 frontmatter:
   ```yaml
   ---
   type: CDR
   title: "Prefer pure shell twins"
   status: proposed
   x-adlc-use-when: "Use when adding skill scripts"
   generated: { by: "agent:team-levelup", at: "2026-12-21T00:00:00Z" }
   revisit-when: ""
   ---
   ```
   Include Context, Decision, Rejected Alternatives, Reason, and Evidence sections (template: `skills/team/templates/cdr-draft-template.md`).

If `TEAM_AI_DIRECTIVES` is configured, record the privacy-scrubbed session trace on the `adlc` orphan branch at `reports/sessions/<user>/<YYYY-MM>.md`.

### Phase 1b: Classify Corrections (elimination ladder — before scoring)

For each extracted candidate that is a *recurring correction* (same mistake
seen before — same review pass + check item, revert/fix-chain evidence, or
repeated eval failure), classify it through the ordered ladder BEFORE Phase 2
scoring. Scoring never overrides this classification:

- **Tier 1 — Structural elimination:** the mistake is eliminable by
  architecture, types, schemas, or data structures → route to
  `/architect-specify` and an ADR. No CDR is created.
- **Tier 2 — Mechanical enforcement:** the mistake is checkable by a
  concrete vehicle (REVIEW.md pass, lint rule, unit test, pre-commit hook,
  CI job, binary eval grader) → route to action **P — Promote to check**
  (Phase 3, preferred; deterministic checks first and ladder routing) or
  `/evals-specify` where a new eval criterion is the vehicle. A CDR carries
  at most a thin pointer to the check.
- **Tier 3 — Judgment:** the issue genuinely requires human judgment and is
  coverable by neither structure nor a check → proceed as a prose CDR
  through Phase 2 scoring and Phase 3 review.

A mechanically checkable mistake must never default to a prose CDR.

### Phase 2: Score Confidence

For each extracted CDR, calculate confidence:

**Base scores by type:**
- Rule: 0.60
- Persona: 0.50
- Example: 0.50
- Constitution: 0.70

**Bonuses:**
- +0.20 if paired eval exists
- +0.10 if evidence includes file paths/commits
- +0.10 if multiple projects reference same pattern

**Usage multiplier** (from `reports/confidence-scores.json`):
- success_rate > 0.8: ×1.2
- success_rate 0.5-0.8: ×1.0
- success_rate < 0.5: ×0.8

**Thresholds:**
- ≥ 0.8: HIGH — batch review, auto-accept after review
- 0.5-0.79: MEDIUM — batch review required
- < 0.5: LOW — keep as draft

### Phase 2b: Promote to Check (mechanical rules only)

Classify every Rule-type CDR by enforceability BEFORE review:

- **Mechanical** (fixed syntactic pattern, banned API, import shape, file-location rule, head-SHA binding, regex anchoring, assertion ordering) → candidate **P — Promote to check**.
- **Judgment call** (cross-file consistency, style matching, intent) → normal A/B/C/D path.

For a P candidate, the reviewer must produce in the same PR:

1. The check itself (unit test, binary grader, pre-commit hook, lint rule, CI job, or `scripts/bash/*.sh` + CI wiring). Pay once for the check instead of re-injecting a fuzzy rule into every session.
2. A thin pointer CDR beside the check (one-liner + path to the check) — acceptable. A CDR-only fix for a mechanical rule is not.
3. Proof the check fails without the fix and passes with it (Prove It Works — constitution 15).

Once the check exists and runs in CI, deprecate the full-text CDR or reduce it to a pointer. The `factory-learn` Maintenance route (`verify` → build-to-delete + promote-to-check) re-verifies: if the model passes without the rule, flag it redundant; if a check can enforce it, flag it for promotion here.

Examples already in force: the verdict-head check script, the factory-intent matrix grader plus the team-context table grader, executable-line-anchored drift guards, deterministic-first end-to-end ordering.

### Phase 3: Batch Review

Present local CDR drafts from `.adlc/drafts/cdr/` one at a time:

```markdown
## {ID}: {Title}

**Context Type**: {type}
**Confidence**: {score} ({HIGH/MEDIUM/LOW})
**Current Status**: {status}
**Suggested Sub-System**: {sub-system from subsystems.yml}
**Suggested Scope**: {project | org-candidate}

### Current Content
...

### Choose Action

| Option | Action |
|---|---|
| A | Accept — Promote to project memory (choose `sub-system` and `scope: project | org-candidate`) |
| B | Reject — Decline with reason |
| C | Defer — Skip for now, keep pending in `.adlc/drafts/cdr/` |
| D | Accept all remaining — Promote this and all pending CDRs |
| P | Promote to check (mechanical rules only — preferred vehicle for Tier 2 corrections) |

Reply with your choice (A/B/C/D/P) plus `scope` (`project` or `org-candidate`) and `sub-system` for accepted items.
```

Wait for user input before proceeding:
- **`scope: project`** — project-specific convention; lives in `<memory_root>/cdr/<sub-system>/CDR-<slug>.md` only.
- **`scope: org-candidate`** — cross-project reusable rule; promoted into `<memory_root>/cdr/<sub-system>/CDR-<slug>.md` now and queued for Stage 2 upstreaming via `/team-levelup --upstream`.

## Absent Context

If `team-boot` injected no team context this session (no Team Context & Decisions section in the first user message — unconfigured project or hook failure): say so in one line, maintain rows in Team Context & Decisions with a `0 CDRs matched (no team context injected — run /team-setup)` source line, and continue the task on directly-read CDR modules. Never treat a missing injection as an empty record set. Recovery: run `/team-diagnose`.

### Phase 4: Two-Stage Promotion & Publish

#### Stage 1: Promote Accepted Drafts to Project Memory (default)

For each accepted draft, run the local promotion command:

```bash
scripts/bash/team-levelup.sh --promote-local .adlc/drafts/cdr/CDR-<slug>.md \
  --sub-system <sub-system> \
  --scope <project|org-candidate> \
  --verifier human:<id>
# PowerShell:
# scripts/powershell/team-levelup.ps1 --promote-local .adlc/drafts/cdr/CDR-<slug>.md \
#   --sub-system <sub-system> --scope <project|org-candidate> --verifier human:<id>
```

The script atomically:
1. Validates the slug-only `CDR-<slug>.md` filename, `--scope` (`project` | `org-candidate`), and `--sub-system` against `<memory_root>/subsystems.yml` (if present).
2. Normalizes OKF v0.3 frontmatter:
   ```yaml
   ---
   type: CDR
   title: "Prefer pure shell twins"
   status: stable
   x-adlc-use-when: "Use when adding skill scripts"
   x-adlc-sub-system: knowledge-plane
   x-adlc-scope: org-candidate
   verified:
     - { by: "human:lior", at: "2026-12-21T12:00:00Z" }
   ---
   ```
3. Moves the file from `.adlc/drafts/cdr/CDR-<slug>.md` to `<memory_root>/cdr/<sub-system>/CDR-<slug>.md`.
4. Invokes installed `memory-index` (discovered via `$ADLC_MEMORY_INDEX`, `<repo>/.agents/skills/memory-tools/scripts/`, or `$HOME/.agents/skills/memory-tools/scripts/`; gracefully skipped if absent) to recompile `<memory_root>/cdr/cdr.md` and `<memory_root>/cdr/<sub-system>/index.md`.

#### Stage 2: Upstream `org-candidate` CDRs to `team-ai-directives` (`/team-levelup --upstream`)

Run when the user invokes `/team-levelup --upstream` (or when `UPSTREAM_CANDIDATES > 0` and the user opts to upstream):

1. List pending upstream candidates:
   ```bash
   scripts/bash/team-levelup.sh --list-upstream
   # PowerShell:
   # scripts/powershell/team-levelup.ps1 --list-upstream
   ```
   Returns a JSON array of active `x-adlc-scope: org-candidate` project CDRs lacking `x-adlc-upstreamed:`.
2. Run the signal gate (`scripts/bash/helpers.sh --signal-gate <file>`) on each candidate and confirm with the user which candidates to upstream.
3. For each approved candidate:
   - Map into OKF v0.3 org module layout under `team-ai-directives/context_modules/<category>/<slug>.md` (stripping project-only details while preserving `type`, `title`, `description`, `x-adlc-use-when` / `use_when`, `status: stable`, `verified`, `stale_after`).
   - Create a branch in `team-ai-directives`, commit, push, and open a draft PR against `main`.
   - Record `x-adlc-upstreamed: "<pr-url-or-date>"` in the local project CDR's frontmatter so it no longer appears in `--list-upstream`.
   - Recompile org indexes (`CDR.md` and `context_modules/**/index.md`) via installed `memory-index --directives <dir> --family org` when available.

### Phase 5: Write Usage Data

When `TEAM_AI_DIRECTIVES` is configured, update the `adlc` orphan branch:

- `reports/sessions/<user>/<YYYY-MM>.md` — privacy-scrubbed session summary
- `reports/projects/<project>.json` — CDR match/apply counts
- `reports/confidence-scores.json` — updated usage multipliers

### Phase 6: Notify

Write report to `.adlc/team-levelup-report.md` (local, not committed):

```markdown
## Team-Levelup Report

**Date**: {date}
**CDRs Extracted**: N
**Promoted Locally (Stage 1)**: N (`project`: X, `org-candidate`: Y)
**CDRs Rejected**: N
**CDRs Deferred**: N
**Upstream Candidates Pending**: N
**Upstream PR (Stage 2)**: {URL or "none — run /team-levelup --upstream when ready"}

### Next Steps
1. Commit promoted records under `<memory_root>/cdr/`
2. Run `/team-levelup --upstream` when ready to propose `org-candidate` CDRs to `team-ai-directives`
3. Run `/team-repair --update-confidence` after an upstream PR merges
```

## Conflict Resolution

When two projects or sessions propose the same pattern:
1. Check existing records across `.adlc/drafts/cdr/`, `<memory_root>/cdr/`, and `team-ai-directives/context_modules/`.
2. If an existing CDR covers the same trigger, merge evidence and multi-project validation into the existing record rather than duplicating it.
3. If the scopes genuinely diverge, `mint_cdr_slug` allocates a distinct suffixed slug (`CDR-<slug>-2`).

## Team Context & Decisions

team-levelup integrates with Team Context & Decisions maintained by team-boot.
CDR-class decisions detected during the session are surfaced as capture
suggestions (run `/team-levelup` to create the draft — the boot never writes
it) and tracked as table rows in the same section. Mirror each CDR-class decision as a task-list todo
(suggest capture → `/team-levelup` at session end); after code-modifying tasks, add a
trailing todo to sweep Team Context & Decisions until _Unrecorded: 0 pending · Unclarified: 0 drafts_ (a draft leaves Unclarified only via its clarify skill or an explicit user handoff to a named clarify or execute skill). At session end, deliver the clarify prompt naming each uncaptured decision (ID + capture skill) and each captured draft (ID + clarify skill); if the user defers clarify, mark those rows handed off. Do not fabricate
table rows — only record decisions that actually emerged from the session.

## Verification

- [ ] Local drafts use slug-only `CDR-<slug>.md` (`<= 60` chars; no numeric IDs) under `.adlc/drafts/cdr/`
- [ ] Accepted Stage 1 CDRs promoted to `<memory_root>/cdr/<sub-system>/CDR-<slug>.md` with normalized OKF v0.3 frontmatter (`type: CDR`, `status: stable`, `x-adlc-sub-system`, `x-adlc-scope`, `verified`)
- [ ] Project CDR indexes (`cdr.md` + `<sub-system>/index.md`) recompiled when `memory-index` is installed
- [ ] Stage 2 upstreamed `org-candidate` CDRs opened as draft PR to `team-ai-directives` `main` branch and stamped with `x-adlc-upstreamed:`
- [ ] `team-levelup-report.md` written locally
- [ ] No drafts in `team-ai-directives` `main` branch
