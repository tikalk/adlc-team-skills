---
name: evals-clarify
description: Use when draft eval criteria need refining, clustering, and acceptance into the published goldset with an isolated holdout split (goldset.md + goldset.json).
disable-model-invocation: true
---

# evals-clarify

## What this skill does

Conducts **axial coding** following **EDD Principles III & IX** to cluster related failure patterns, refine evaluation criteria, generate adversarial examples, and accept validated drafts into the published goldset.

**Output**:
1. **Clustered Criteria** - Related patterns grouped into coherent evaluation themes
2. **Adversarial Examples** - Generated attack scenarios and edge cases for robustness
3. **Published Goldset** - Accepted criteria in `evals/{system}/goldset.md` with full documentation
4. **Holdout Dataset** - Reserved test set (20%) for unbiased evaluation validation
5. **JSON Configuration** - Auto-generated `goldset.json` for system consumption
6. **Auto-handoff** to `/evals-implement` for grader generation

**Key EDD Principles Applied**:
- **Principle III**: Error Analysis & Pattern Discovery - Axial coding → theoretical relationships
- **Principle IX**: Test Data as Code - Adversarial generation, holdout splits, version control
- **Principle II**: Binary Pass/Fail - Maintain strict binary evaluation throughout
- **Principle I**: Spec-Driven Contracts - Criteria validate spec compliance

## When to use

- **After `/evals-specify`**: Refine and accept draft criteria into goldset
- **Dataset maintenance**: Balance pass/fail examples or add adversarial cases
- **Adding holdout split**: Isolate validation data from training data

## When NOT to use

- **No draft criteria exist**: Run `/evals-specify` to discover patterns first
- **Grader generation**: Use `/evals-implement` to convert accepted goldset into code

## Process

### User Input
```text
$ARGUMENTS
```
- `--accept IDS` — Accept specific draft IDs (e.g., "EVAL-001,EVAL-003")
- `--merge IDS` — Merge related criteria (e.g., "EVAL-001+EVAL-002")
- `--split ID` — Split complex criterion into multiple focused criteria
- `--holdout-ratio RATIO` — Holdout percentage for randomly seeded criteria
  (default: 0.2, range: 0.1-0.3). Factory-seeded criteria (seeded from
  recurrence-ladder runs) ignore this flag and use the temporal holdout in
  Holdout Isolation instead.

### Execution Steps

#### Step 0: Detect Lightweight Draft Format

Check if the draft being reviewed uses the lightweight draft template (indicated
by presence of `type`, `evidence`, `source`, `revisit-when` fields in frontmatter
and `## Rejected Alternatives` / `## Reason` body sections without the full
formal template sections).

If lightweight:
1. Read the draft's captured fields (Context, Decision, Rejected Alternatives, Reason)
2. Transform to full formal template:
   - ADR: full MADR format with Decision Drivers, Considered Options, Pros/Cons, Constitution Alignment, Related ADRs
   - PDR: full PDR format with Market Forces, Consequences, Alternatives Considered, Links
   - ChDR: full ChDR format with Issue Links, Commits, Consequences, Evidence
   - CDR: full CDR format with Context Type, Target Module, Descriptor, Evidence
   - EVAL: full eval format with Error Analysis, Pass/Fail Examples, Implementation Notes
3. Enrich from session context (add details the lightweight draft may have omitted)
4. Present the enriched draft for review

If already full format, proceed with normal review.

#### Phase 1: Axial Coding & Clustering
- Group related draft patterns into coherent themes.
- Resolve any overlaps or duplicate criteria.

#### Phase 2: Refinement & Adversarial Generation
- Generate 3-5 adversarial (attack) examples per criterion to test robustness.
- Balance pass/fail examples (~50/50 ratio).
- Read the contract at `skills/authoring/references/ste-rules.md` before drafting. Invoke `skills/authoring/scripts/bash/render-decision-map.sh` (`render_decision_map` / `render_status_box`, or `render-decision-map.ps1` on Windows) rather than hand-draw any visual.

**Security: Prevent Shell Injection**:
Before invoking `render-decision-map.sh` or `render-decision-map.ps1`:
1. **Script path confinement**: Ensure the script resolves to an absolute path inside the skill's directory (`skills/authoring/scripts/`). Reject symlinks that resolve outside the project.
2. **Input sanitization**: Pass arguments via environment variables or safe argument arrays rather than string interpolation into shell commands. Never interpolate user-controlled text (e.g., draft IDs, criterion titles) directly into shell command strings.
3. **Validate exit codes**: The script should exit 0 on success. Reject unexpected output or non-zero exits.

Count crossed boundaries (`record`, `lane`, `team`, `now`): **0–1 boundaries** draw the STATUS BOX first, then plain STE prose beneath, however severe the gap; **2 or more boundaries** draw the full ASCII decision map first (WHAT/WHY, crossed boundaries, reach fan-out, candidates × discriminating axes, IF-UNDECIDED), then prose beneath. Render unknown gaps as `?` slots, never prose complaints. A map that would exceed gate payload size caps falls back to prose plus `payload_status: map-omitted (size cap)`.

#### Phase 3: Holdout Isolation
- For randomly seeded criteria: isolate exactly 20% of examples as a
  reserved holdout set (saved to `.adlc/memory/evals/holdout.json` —
  machine data stays under `.adlc/` per the shared layout).
- For factory-seeded criteria (seeded from recurrence-ladder runs, e.g.
  via the eval-seed taxonomy): use a **temporal holdout** instead — the
  holdout is later runs, never a random slice. Record the seed-window run
  ids in the criterion; everything after the change ships is the holdout.
  A random split leaks the seed window into the holdout and confirms
  noise. The `--holdout-ratio` flag does not apply here.
- Ensure holdout set is never used in implementation or training.

#### Phase 4: Publish Goldset
- Copy accepted drafts to `docs/adlc/memory/evals/` (the shared layout memory root; `holdout.json` alone stays at `.adlc/memory/evals/holdout.json`) and update status to `accepted`.
- Compile published goldset to `evals/{system}/goldset.md` (human-readable) and `evals/{system}/goldset.json` (machine-readable).

#### Phase 5: Auto-Handoff
Trigger `/evals-implement` to generate code.

## Verification
- Accepted drafts stored in `docs/adlc/memory/evals/EVAL-*.md`
- `evals/{system}/goldset.md` and `goldset.json` exist
- Holdout set `.adlc/memory/evals/holdout.json` isolated and populated
- All criteria are strictly binary (no confidence scores or Likert scales)
- Handover summary lists accepted criteria and adversarial counts