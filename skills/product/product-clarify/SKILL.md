---
name: product-clarify
description: Use when PDRs need refinement, conflict detection, or approval to Accepted status before /product-implement.
disable-model-invocation: true
---

# product-clarify

## What this skill does

Reviews existing PDRs for quality gaps, asks targeted clarification questions, and promotes approved PDRs to **Accepted** status. This is the quality gate before PRD generation.

**Input**: Individual `PDR-*.md` files in `.adlc/drafts/pdr/` (status Proposed or Discovered)

**Output**: Updated `PDR-*.md` files (status Accepted where approved), regenerated `pdr.md` index

## When to use

- After `/product-specify` or `/product-init` to refine initial PDRs
- Before `/product-implement` to approve PDRs (required — implement skips non-Accepted)
- Periodic PDR review before milestones
- Resolving inconsistency flags from cross-feature-area analysis

## When NOT to use

- No PDRs exist (use `/product-specify` or `/product-init` first)

## Execution Steps

### Phase 1: Load PDRs

1. **Run setup script**:
```bash
sh: scripts/bash/setup-product-clarify.sh [--json]
ps: scripts/powershell/setup-product-clarify.ps1
```

2. **Read all PDR files** from `{REPO_ROOT}/.adlc/drafts/pdr/PDR-*.md`
3. **Read constitution** from `{REPO_ROOT}/docs/adlc/memory/constitution.md`, falling back to legacy `{REPO_ROOT}/.adlc/memory/constitution.md` (dual-read), if either exists
4. **Build inventory**:
```markdown
| PDR | Title | Status | Category |
|-----|-------|--------|----------|
| PDR-target-market | Target Market | Proposed | Problem |
| PDR-primary-persona | Primary Persona | Proposed | Persona |
```

### Step 0: Detect Lightweight Draft Format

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

### Phase 2: PDR Quality Analysis

Check each PDR against standards:

| Dimension | Check | Severity if Missing |
|-----------|-------|---------------------|
| Context | Problem clearly stated | MEDIUM |
| Decision | Actionable, testable | HIGH |
| Consequences | Positive AND negative | HIGH |
| Success Metrics | Defined with targets | HIGH |
| Alternatives | At least 2 with neutral trade-offs | HIGH |
| Constitution | Aligns with vision | CRITICAL |

**Quality checklist**:
- [ ] Clear context explaining the problem/opportunity
- [ ] Explicit, actionable decision statement
- [ ] Positive AND negative consequences documented
- [ ] At least 2 alternatives with neutral trade-offs (not "rejected because")
- [ ] Success metrics defined
- [ ] Risks identified with mitigation strategies
- [ ] Valid status value
- [ ] No conflicts with other PDRs
- [ ] Alignment with constitution/vision principles

### Phase 3: Cross-PDR Consistency

1. **Conflicting Decisions**: Same concept, different decisions across PDRs
2. **Missing Dependencies**: PDRs that should reference each other
3. **Terminology Drift**: Same concept named differently
4. **Priority Conflicts**: One PDR says B2B, another assumes B2C

### Phase 4: Gap Identification

Generate gap report:
```markdown
## PDR Clarification Report

| PDR | Title | Gap Type | Severity |
|-----|-------|----------|----------|
| PDR-slug | [Title] | Missing alternatives | HIGH |
| PDR-other-slug | [Title] | Incomplete consequences | MEDIUM |
```

**Severity**:
- **CRITICAL**: Constitution violations, missing decision statement, no success metrics
- **HIGH**: No alternatives, missing consequences
- **MEDIUM**: Incomplete risks, unclear context
- **LOW**: Minor phrasing

### Phase 5: Interactive Refinement

Write every clarification in Simplified Technical English (short sentences, one idea each, active voice, imperative asks, named referents, plain words). Read the contract at `skills/authoring/references/ste-rules.md` before drafting questions.

Count crossed boundaries (`record`, `lane`, `team`, `now`) for each gap. See the tier rule in the shared reference:

- **0–1 boundaries**: invoke `skills/authoring/scripts/bash/render-decision-map.sh` (`render_status_box`, or `render-decision-map.ps1` → `Render-StatusBox` on Windows) rather than hand-draw — draw the compact STATUS BOX first, then the prose below it, using this format, however severe the gap:

```markdown
## Clarification [N]: PDR-slug — [Gap Type]

**Context**: [One STE sentence quoting the PDR content]

**Gap**: [One STE sentence describing the missing element]

**Question**: [One direct imperative STE question]

**Suggested Options**:
- **A**: [Option text]
- **B**: [Option text]
- **C**: [Custom response]
```

- **2 or more boundaries**: invoke `skills/authoring/scripts/bash/render-decision-map.sh` (`render_decision_map`, or `render-decision-map.ps1` → `Render-DecisionMap` on Windows) rather than hand-draw — draw the full ASCII decision map first (WHAT/WHY, crossed boundaries, reach fan-out, candidates × discriminating axes, IF-UNDECIDED), then the prose beneath it. Render unknown gaps as `?` slots, never hand-draw brackets or prose complaints. A map that would exceed gate payload size caps falls back to prose plus `payload_status: map-omitted (size cap)`.

**Rules**:
- Present **one clarification at a time**
- **Prioritize by severity** — CRITICAL/HIGH first (severity orders questions; it never upgrades a 0–1-boundary item to a map)
- **Limit to 5 clarifications** per session
- Allow user to **skip** non-critical clarifications
- **Summarize changes** after each answer

### Phase 6: Constitution Violations (if any)

**For Duplicates**:
```markdown
## Constitution Duplication Detected

**PDR**: PDR-slug — [Title]
**Constitution Principle**: §[Section] — [Principle]

**Options**:
| Option | Action |
|--------|--------|
| A | Remove PDR |
| B | Convert to Reference |
| C | Add Context |
| D | Extend |
```

**For Violations** (⭐ RECOMMENDED: Amend Constitution):
```markdown
## Constitution Violation Detected ⭐

**⭐ RECOMMENDED: A. Amend Constitution**
Update constitution §[Section] to accommodate this decision.

**Alternatives**:
B. Override in PDR — Document justification
C. Revise PDR — Change decision to comply
D. Remove PDR — Delete and follow constitution
```

### Phase 7: Update PDR Files

1. **Apply clarifications** per-file
2. **Update status** where applicable
3. **Update "Last Updated"** timestamps
4. **Regenerate `pdr/pdr.md` index** — call `generate_pdr_index drafts` from `pdr-lib.sh` (or `Generate-PdrIndex drafts` from `pdr-lib.ps1`). This uses a frontmatter-primary + heading-fallback parser that handles both H2 and H3 metadata, preventing the blank-row bug.

### Phase 8: PDR Approval ⭐

**Critical**: `/product-implement` only processes PDRs with **Accepted** status.

```markdown
## PDR Approval ⭐

**Total PDRs**: [N]
**Status Distribution**:
- Accepted: [N]
- Proposed: [N]
- Discovered: [N]

**Options**:
| Option | Action |
|--------|--------|
| A | Accept All — Change Proposed/Discovered → Accepted |
| B | Review Specific — Select individual PDRs |
| C | Defer — Keep current status |
```

**Bulk approval** (Option A):
```markdown
## Confirm Bulk Approval

Change [N] PDRs to Accepted?

| PDR | Current | New |
|-----|---------|-----|
| PDR-target-market | Proposed | Accepted |
| PDR-user-persona | Discovered | Accepted |
```

**Post-approval**:
```markdown
## PDRs Approved

**Ready for Implementation**:
- Accepted PDRs: [N]
- Pending: [N]

Run `/product-implement` to generate PRD.md.
```

### Phase 8.5: Gate-Triggered Promotion (second clarify pass only)

Promotion is reachable ONLY from a gate answer whose gate glob lists `.adlc/drafts/pdr/` paths — the second clarify pass after the gate, never during the initial clarify run. When that gate answer arrives, run the `move_pdr` promotion for each Accepted PDR (scope `drafts memory`), which regenerates both scopes' indexes. Promotion never fires on the initial clarify pass: no gate answer, no promotion.

**Eval-evidence quality check:** when the promoted PDRs govern agent-mediated behavior (skill/hook/prompt behavior rather than deterministic code), each such record must cite its eval evidence — an eval criterion plus a grader via `/evals-specify` (split and seed admissibility: `factory-learn/references/eval-seed-taxonomy.md`). A promotion that approves agent-mediated decisions without eval evidence is incomplete: hold those records at their current status and route them back through clarification.

#### factory-clarify post-gate hook

`factory-clarify` owns this trigger (present-case): after its `gate-pdr` approves (glob `.adlc/drafts/pdr/PDR-*.md`), its `promote-pdr` step invokes this skill with `--promote <ids>`. That invocation IS the gate answer: skip clarification questions and run only the `move_pdr` promotion above for each listed record whose status is Accepted. Any other invocation never promotes.

## Key Rules

### Non-Destructive Refinement
- **Never delete** existing PDRs without explicit user approval
- **Preserve original intent** when updating wording
- **Add, don't replace** consequences and alternatives
- **Mark changes** with updated timestamps

### Focused Clarification
- Ask **one question at a time**
- Make questions **specific and answerable**
- Provide **suggested options** when possible
- Respect user's time

### Constitution Authority
- Constitution violations are **always flagged**
- PDRs cannot override MUST principles without justification
- Suggest constitution updates if conflict is systemic

## Configuration

- `REPO_ROOT` — resolved by the setup script (searches upward for `.adlc`); always use `{REPO_ROOT}`-anchored paths, never bare relative paths. When running helpers from zsh, source the `scripts/bash/` file under `bash -c` or `emulate -L sh`: the scripts rely on `BASH_SOURCE[0]` for path resolution and will not locate helpers under zsh.
- `PDR_DRAFTS_DIR` — `{REPO_ROOT}/.adlc/drafts/pdr`
- `PDR_INDEX` — `{REPO_ROOT}/.adlc/drafts/pdr/pdr.md`
- `CONSTITUTION` — `{REPO_ROOT}/docs/adlc/memory/constitution.md` (legacy `.adlc/memory/constitution.md` fallback)
- `move_pdr` accepts PDR IDs: the `PDR-` prefix is optional.

## 12-Factor Alignment

- **Factor III (Mission Definition)**: Ensures product mission is well-defined before execution
- **Factor VII (Quality Gates)**: Applies human judgment before automated generation

## Common Rationalizations

| Rationalization | Reality |
|-----------------|---------|
| "The PDRs look fine — let's skip clarify." | Implement will skip non-Accepted PDRs, silently dropping decisions from the PRD. |
| "I'll just accept all at once." | Bulk accept without review risks embedding bad decisions into the PRD. |
| "A warning on constitution is basically okay." | Constitution violations are CRITICAL because they undermine product coherence. |

## Red Flags

- **Skipping the approval step** — without Accepted status, implement ignores the PDR.
- **Accepting without reading** — defeats the purpose of the quality gate.
- **Not flagging cross-PDR conflicts** — inconsistent PDRs produce an incoherent PRD.

## Verification

- [ ] All PDR files read and inventoried
- [ ] Quality checklist applied to each PDR
- [ ] Cross-PDR consistency verified
- [ ] Constitution alignment checked
- [ ] Gaps identified and prioritized
- [ ] Clarifications applied per-file
- [ ] `pdr.md` index regenerated
- [ ] Approval phase completed (Accept/Review/Defer)
- [ ] Accepted PDRs have status "Accepted" in their files
- [ ] No duplicate or missing PDR IDs
