# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **One decision-record walk-up for the factory and team readers** (adlc-workspace#108). factory-init, factory-mission,
  factory-review, factory-learn, team-repair and team-discover locate ADR/PDR/ChDR records with a read-only
  `scripts/bash/memory-root.sh` (+ `.ps1` twin; the factory skills run the `factory-runbook` copy): the nearest record
  store, else the workspace root, else the repo top. It creates nothing and prints `0 records — no store found` when
  there is none. A child repo that has its own `.adlc/` but no records now reads the workspace's. factory-init
  skips history mining only on the project's own `chdr.md`, never on a workspace's above it.
- **factory-orchestrator session-start notice** (adlc-workspace#305, record #303). The skill owns a
  `session_start` handler (`scripts/bash/notice.sh` + `.ps1` twin, declared in `.hooks.json`) that tells the
  agent the factory front door exists. It prints only in a factory-wired repo
  (`.adlc/issues-provider.yml` in the repo or its workspace root) and never when `ADLC_RUN_ID` is set.
  `ADLC_ORCHESTRATOR_MODE`: unset/`auto` (default) invokes the skill only for tracked or
  mid-lifecycle factory work (issue/PR/MR refs, CI failures, review findings, merges, factory
  replies, worklist/release/cleanup), handles untracked build/change/fix requests directly
  (offering it once when substantial), and never invokes or suggests it for plain questions;
  `suggest` suggests it once; `off` is silent. Script test
  `tests/unit/test_factory_orchestrator_notice.py`; eval criterion EVAL-FACTORY-024
  (tracked/mid-lifecycle work invokes the skill; untracked coding works directly without
  auto-invoking it; plain questions do neither).

- **The two-sided report posts its advisory comment** (adlc-workspace#393). `two-sided-report.yml`
  only printed to the job log. It now creates one comment per PR, marked
  `factory-review:two-sided-report`, and updates it on later runs. The job's only write scope is
  `pull-requests: write`. Fork PRs and read-only tokens are skipped with a line in the log, and
  runs started by a comment never post, because they check out the default branch.

- **Layered review policy for workspace code repos** (adlc-workspace#345). New
  `factory-review/scripts/bash/resolve-review-policy.sh` (+ `.ps1` twin, one embedded node script)
  writes `effective-REVIEW.md` and `policy-loosening.json`: a PR of a workspace code repo (a
  `workspace.git` entry of `.adlc/workspace.yml`, never `.gitmodules`) gets the workspace
  `REVIEW.md` with the child's on top. A child adds passes and checks and raises severity; an
  explicit `- remove:` or a lower `Severity:` is ignored and reported (Important when the PR adds
  it, Nit when it is on the base branch); a `sensitive-paths` drop needs a `reason:`. A review of
  the workspace's own change uses the base branch's policy. `verdict-schema.sh marker --policy <sha>`
  adds `policy=<workspace sha>` after `head=`. SKILL.md §1 step 1 runs the script;
  `review-policy.md` limits narrowing to `sensitive-paths` only.

- **Two-sided check-validation harness, first retrofitted set** (adlc-workspace#44). Every check in the set —
  `check-verdict-head.sh`, `merge-risk.sh` (+ pwsh twin), `verdict-schema.sh` (+ twin),
  the `**Merge risk:**` band line — carries a witness scenario (`evals/promptfoo/goldset.json`
  EVAL-020/021/022 + `goldset.md` criteria) and a breakage record
  (`skills/factory/factory-review/mutants/records.md`: path, line, old → new, triggering input).
  New binary graders `check_one_way_door.py` (rollback, AC4) and `check_sensitive_path.py`
  (Impact gaps, AC5) with unit pins. New meta-check `two-sided-report.sh` (+ `.ps1` twin)
  reports zero-unverified for the set, names seeded vacuous / witness-less drills,
  and names the non-retrofitted rest as unverified; new advisory-only
  `.github/workflows/two-sided-report.yml` posts one consolidated comment per policy PR
  (one-comment rule).

### Changed

- **The hook manifest is `.hooks.json`** (adlc-cli#112 canonical name). The repo's
  `.events.json` (top-level `events`) is renamed to `.hooks.json` (top-level `hooks`) — the
  same file and entries, including the new `factory-orchestrator` session-start handler.
  adlc-cli reads both and `.hooks.json` wins; a legacy `.events.json` keeps working as a
  deprecated alias until v3, so installed projects are unaffected. Docs naming the manifest
  (`README`, `CONTRIBUTING`, `docs/event-hook-contract.md`, `docs/spec-kit-integration.md`,
  the team SKILL.mds) and the workspace gitignore-list scripts now say `.hooks.json`;
  the manifest tests pin the new path.

### Fixed

- **factory-init change-layer skip** (adlc-workspace#527). The skip row checks `docs/adlc/memory/chdr/chdr.md`,
  where change-publish writes the index, so published change records stop history from being mined again. The older
  `docs/adlc/memory/chdr.md` and the legacy `.adlc/memory/chdr.md` and `.adlc/memory/chdr/chdr.md` also count:
  mining again would publish a new index that hides the older one.

- **The workspace skill's overview matches the memory layout** (docs only). `skills/team/workspace/SKILL.md`
  said accepted decisions live under the parent's `.adlc/` and that workspaces have "no
  `workspace.yml`". Accepted records live under `docs/adlc/memory/`, a child repo may keep
  its own decision-record store, and `.adlc/workspace.yml` is the `adlc-cli workspace setup`
  profile, which the skill's own `.gitignore` allowlist already keeps tracked. The overview,
  the Discovery Rules row, the Shared Team Context intro, two Common Rationalizations rows and two Red
  Flags now say so; the skill's behavior and scripts are unchanged (it still reads no config file).

- **The PDR index generator writes the `File` column** (adlc-workspace#464). `generate_pdr_index`
  (`pdr-lib.sh`) and `Generate-PdrIndex` (`pdr-lib.ps1`) wrote 7 columns while the published
  `pdr.md` has 8, so every planning run that regenerated the indexes rewrote the whole list and
  dropped the link from each row. Each row now ends with `[<file>.md](<file>.md)`, as in the ADR
  index. Regenerating an unchanged tree gives no difference, and adding one record changes only its
  row. Tests: `tests/unit/test_pdr_index_file_column.py` (the PowerShell twin is pinned by text only).

- **`workspace.sh --link` no longer refuses a child checked out at another commit**
  (adlc-workspace#351). The review of a workspace child's MR/PR runs `adlc-cli workspace sync-mr`,
  which moves the child to the MR head; the clean-tree check then counted that unstaged gitlink as a
  parent change and every child review failed before it started. Unstaged changes under a child
  path are now skipped with or without `--force` (bash and PowerShell); staged changes and parent
  files still stop `--link`.

- **`team-setup` no longer commits a machine-local path** (adlc-workspace#262, mirror of #76). `team_ai_directives` is always a path relative to the project root in `.adlc/init-options.json`, so the committed file works on every clone. `--wire` (bash and PowerShell) rejects a directives folder outside the project; use `--scaffold` or clone into the project. Readers (bash and PowerShell) resolve `TEAM_AI_DIRECTIVES` > the file's value > `<root>/team-ai-directives` (team-boot has no default). The injected `AGENTS.md` section names no machine path. Existing absolute values keep working.

- **A run-end reconcile for the `executing` to `validation` edge** (adlc-workspace#254, with #248; reviews of PR 231). New `factory-runbook/scripts/bash/settle-run.sh` (+ PowerShell twin) decides edge 8 once, at the end of a run, from the agent's result, the checks' result (`--checks passed|failed|none`, required) and the open code MR/PR; it decides the label and posts one note about it. A failed run or failed checks take edge 12 (`executing` to `spec-gated`, with a `factory-run:ended` note), only while the issue is still `executing`. `post-completion.sh` is unchanged and still writes records only. `set-lifecycle.sh` gains `--from <state>` (move only from that state). **Nothing calls `settle-run.sh` yet:** each runner (lane workflow, `adlc-cli run`, CI, local mission) must call it after the run and its checks, and until then the existing step 3 in `factory-mission` still moves the label, before the checks, so the `--checks failed` guard only holds an issue back once that step is removed. It does not see code on another host than the issue.

- **`commit-step.ps1` enforces its path allowlist case-sensitively** (adlc-team-skills#157, X2). The PowerShell twin used `-like`/`-eq`, which are case-insensitive, so `.adlc/Drafts/PDR/x.md` or `Docs/ADLC/Product/PRD.md` was staged and committed where the bash twin's `case` refuses it. The allowlist and run-state guard now use `-clike`/`-ceq`, matching the bash twin on every platform. Pinned by `test_commit_step_allowlist_is_case_sensitive` in `tests/unit/test_intent_run_helpers_pwsh.py`.

- **A code MR in the issue's own project now closes the issue** (adlc-argo-wf !116 review; adlc-workspace#36 shape). `factory-runbook/scripts/bash/open-mr.sh --kind code` (+ PowerShell twin) wrote only the run line (and `Issue: <url>` cross-host), never a close keyword, so a single-repo mission's merge left the issue open in `validation` until someone closed it by hand. The created MR/PR description now ends with `Closes #<iid>` when the MR is in the issue's project on the same tracker. Child-repo MRs (the workspace pointer bump closes the issue), cross-host PRs (cannot close an issue on the other tracker) and intent MRs get none. An MR reused from an earlier run keeps its description. The host acts on the keyword only on a merge into its default branch, so a run against another target branch still needs a manual close. Documented in `tracker-integration.md`; pinned in `tests/unit/test_intent_run_helpers.py` and `_pwsh.py`.

## [0.37.0] - 2026-11-30

### Changed

- **A multi-PR mission is `done` only when every `mr_urls` entry merges** (ADR in adlc-workspace !191; evidence adlc-workspace#36: four MRs on two hosts, no close keyword fired, two days in `validation` with everything merged, then a manual close labeled it `cancelled`). Lifecycle rows 9 and 10 now settle on merge state, not close keywords or merge order.
  - **`factory-runbook/scripts/bash/settle-mission.sh`** (+ PowerShell twin, same decision text run by node): takes the completion record's MR list and each entry's state; answers the label, close/reopen, and the merged SHAs to open the workspace pointer-bump MR at once every child-repo MR merged (`done` waits for the bump).
  - **Close rules:** all merged → `done`; some merged and the rest open → reopen, stay `validation` (a close keyword on the first MR no longer ends the mission); an entry closed unmerged, nothing merged, or no completion record → `cancelled`; an unknown merge state decides nothing.
  - **`post-completion.sh` / `.ps1`:** `--mr-url` repeats; the record carries `<!-- factory-mission:mr_urls run=<id> urls=<url>,… -->` (and `**Code MRs:**` for more than one); the same outcome with a changed list posts a new record. A pre-marker record's `**Code MR:**` line counts as its list, so in-flight runs are not re-posted.
  - **Docs:** factory-orchestrator completion, factory-review babysit and `tracker-integration.md` name the function. The lane close Sensor (adlc-argo-wf) follows separately.
  - **Tests:** `tests/unit/test_settle_mission.py` (the ADR's five cases) and `test_post_completion.py`, both twins run with pwsh 7.7. (PR #209)

### Fixed

- **factory-intent gate questions no longer claim decisions were drafted** (adlc-workspace#22). On the cloud lane, Slack shows a gate's first message line as its title, next to the manifest count. Since factory-intent replaced the `factory` workflow (b5366e9), all three entry workflows read "PDR/ADR decisions drafted and clarified. Approve …?", so a rerun with nothing new posted "drafted and clarified … · no new or changed decisions". That is the stale-draft contradiction from agentic-container#19 that #22 set out to remove. The gates now just ask: "Approve PDRs before PRD generation?" / "Approve ADRs before AD generation?" (the `.md` forms in the lane entry files), and the both-lanes file moves "Cross-lane acceptance is a contract violation." to a second line, so the Slack title is only the question. The MR packet note still carries the full text. Pinned by `test_context_gate_messages_are_neutral` in `tests/unit/test_factory_intent_merged_dag.py`. (PR #210)

- **factory-mission rule 8 forbids agent-posted `type=question` markers; only the runtime writes them from `$ADLC_STEP_QUESTION`**. The forbid check is anchored on the agent as subject and rejects permissive wording (may/can/should … post), and splits sentences only on a period followed by whitespace so `e.g.`/`i.e.` and dotted paths don't break a sentence. (PR #206, addresses its factory-review nits; pinned by `tests/unit/test_factory_mission_questions.py`.)

- **Team Context emission forbids literal placeholders.** `ses_df367c69` emitted real counts everywhere except the literal `J` in `_Scope: … — J rows shown` three times; the contract template's substitution literals (`J`, `N/A/P/C/E/M`, `CDR-YYYY-NNN`, `<name>`) must never be emitted verbatim. Named a violation on all 5 emission surfaces (boot.sh/ps1, SKILL.md, helpers.sh/ps1). Pinned by `test_contract_forbids_literal_placeholders_in_emission`. (PR #211)

## [0.36.0] - 2026-11-28

### Changed

- **team-boot's session injection is lean: counts and pointers, CDR rows on demand** (adlc-workspace#36). The always-on block measured 22,088 chars (≈ 5.5K tokens) at the workspace root, paid again after every compaction. CDR rows are no longer injected on any path: `_Total: N CDRs available._` plus a topic map — every CDR's module path grouped by directory (`- rules/devops: helm_wrapper_charts (CDR-2026-016), argocd_applications, …`; a real `CDR-YYYY-NNN` ID is kept as a citation handle, slug IDs that only restate the path are dropped), so a task still matches a CDR by meaning rather than by a guessed grep keyword, and the match names the file to read — and a plain-text fetch pointer (descriptors in `CDR.md` or `/team-discover`; no path inside a shell command, since the path comes from project config) replace them, and a missing index prints `CDR index unavailable — run /team-diagnose` with `? CDRs` in the scope line instead of a silent `0`. The static contract — Class Boots catalog, Team Context & Decisions template, Decision Capture rules, Proportionality Gate, Trust Model — now has one home, the `AGENTS.md` TEAM_AI_DIRECTIVES section `team-setup` writes, which gains the Proportionality Gate, the Trust Model and the "Never treat a missing injection as an empty record set" rule word for word, plus a `<!-- team-boot-contract: lean-v1 -->` sentinel; its Decision Capture list also gains the three triggers that were only in the fallback table (workaround adopted, operational constraint, change abandoned), and the Class Boots row for team-levelup now reads "CDR topic match". When the section carries the sentinel and still has its Proportionality Gate and Trust Model headings, boot.sh / boot.ps1 print a one-line pointer instead of those blocks and a one-line pending-decisions summary instead of the table; without it (no `AGENTS.md`, no section, a section from an older `team-setup`, or a section whose rails were deleted) they print the full text as before, so a stale section never drops a rail — re-run `team-setup` to upgrade; `/team-repair` Check 7 now warns about such a section. Result on the reference workspace: lean 9,064 chars (≈ 2.27K tokens, over the ~1.6K target on purpose; the topic map with its 26 CDR IDs is ≈ 0.6K of it), fallback ≈ 16.5K chars (varies with pending drafts); `session_compact` output is byte-identical to `session_start`; all 40 skills keep their triggers. The section template now reads its heredoc with `read -d ''` (bash 3.2 mis-parsed apostrophes inside `$( )`). Moving the Session Friction block too is #187. `boot.ps1` matches boot.sh on every degraded input: an unreadable, directory or empty `AGENTS.md`, a sentinel on the START line, a registry missing `default`/`external`, a malformed `.skills.json` / `.mcp.json`, mixed-case IDs and paths, tab-padded `CDR.md` cells — each falls back or counts 0 instead of losing the injection (the skill count also stopped crashing on a non-empty `external`). Pinned by `tests/unit/test_team_boot_lean_injection.py` for both twins.

### Added

- **Each CDR gets a "Use when" trigger in the injected index** (adlc-workspace#36, kanfil's review of #203: a names-only map gives a model no words to match a vaguely named rule by). When `CDR.md` has a `Use When` column, boot.sh / boot.ps1 list each record of a directory on its own line — `  - helm_wrapper_charts (CDR-2026-016): customising a third-party Helm chart without forking it` — instead of one line of names. The leading "Use when " is stripped at render (it stays in source as team-repair's lint) and stated once in the header line ('Lines "name (ID): text" say when to use that record.', shown whenever any record has a trigger) — 71 × 9 chars of repetition saved per session (kanfil's token nit). The column is found by header name, each trigger is capped at 120 chars after the strip, and boot never reads the Description column (a `Use When` cell team-repair filled from a description is injected like any trigger); a `CDR.md` without the column (or a directory with no triggers) keeps the one-line names form. `team-repair` writes the column from each module's new `use_when:` frontmatter (one line, starts with "Use when", ≤ 90 chars, no `|`; Check 6 warns on a missing or invalid one and the row falls back to the description), always as the last column so positional readers keep working; `team-setup`'s `CDR.md` scaffold carries it. The triggers themselves land in tikal-team-ai-directives (71 modules). Lean injection on the reference workspace: 13,998 chars (≈ 3.5K tokens) with triggers (14,594 before the strip), against 9,450 for the names-only map on the same 71 records and 22,088 before #36. Both twins pinned in `tests/unit/test_team_boot_lean_injection.py` (pwsh 7.4 run in a container).
- **CDR routing recall is a CI criterion (EVAL-018)** (adlc-workspace#36). `evals/promptfoo/cdr-recall/` gives a model 34 tasks phrased the way users ask, plus only the injected index, and scores which records it would open. The index under test is the one boot.sh really emits: `render_index.sh` runs boot.sh against a fixture copy of the directives `CDR.md`; the pre-#36 full table and the names-only topic map are rendered from the same fixture by the boot.sh of their commits, so every shape sees the same 71 records. Every PR (`test.yml`) runs the shipped shape against a floor when the repo has `OPENAI_API_KEY` (until then the step is skipped) (`CDR_RECALL_MIN_RECALL` 0.90, `CDR_RECALL_MAX_FALSE_POS` 3). Nightly runs all three and `--gate --gate-margin 0.06` fails if the shipped index recalls more than two cases below the full table — a margin, because one run's model noise is about one case per shape. Local Haiku baseline, 3 runs: shipped (triggers) 97.1% mean recall (94.1–100%) with 0 false positives in every run; full table 97.1% with 0–3; topic map 97.1% with 0–3. Recall is level; what the triggers buy is no wrong picks. Re-run after stripping the "Use when " prefix at render (1 run): shipped 97.06%, 0 false positives — unchanged. The floor is provisional because the repo has no `OPENAI_API_KEY` yet: re-baseline on the CI model once it is configured. A run skipped for a missing key is not a pass. Grader, gate and render are pinned by `evals/promptfoo/tests/test_check_cdr_recall.py`.

### Fixed

- **A review verdict can no longer call an unfinished or red CI job green** (SF-RT-05). On octopus-next!1352 (2026-11-23) the verdict posted at 23:18:29 said "`unit-tests` green"; in pipeline 37624 for that head the job ran 23:07:50 → 23:20:50 and failed. The pipeline line was the agent's prose, and neither `post-verdict` nor the verdict lint read the pipeline (the lane's `review-pipeline-status` step runs after the verdict is posted and, with self-heal off, does not poll). `post-verdict` (both twins) now reads the head's CI when it posts — GitLab: the latest pipeline for `--head` and its jobs; GitHub: the head's check runs — and appends one generated line, `**Pipeline at posting (generated):** #<id> <status> — <job> <status> · …`. It refuses the body (exit 2, nothing posted) when the verdict's own words call a job green/passed/success that is not `success`, or when `outcome=merge-ready` while a job that is not allowed to fail is unfinished or failed; jobs named like "verdict" are ignored, and an unreadable CI is stated in the line without blocking. `--pipeline-wait <seconds>` re-reads the CI while the only reason to refuse is an unfinished job. The evaluation is one JavaScript text shared by the twins. `factory-review` §2 step 5 says so. Pinned in `tests/unit/test_factory_review_posts_verdict.py` (the !1352 replay, merge-ready gating, the wait, an unreadable CI, GitHub check runs).
- **A workspace mission whose change belongs to a child repository publishes in that repository** (adlc-workspace#168). #151 run `1b997ae3` targeted this repository: the lane checked out the mission branch only in the workspace root, the agent edited the submodule at the workspace's stale pin (241 commits behind `main`) and pushed that, and the only MR was a workspace pointer bump to a commit not on `main` — no PR here, so no CI. `factory-mission` now says: in a workspace, a change under a submodule path (or in a repository the issue names) is published from inside the child checkout — the runbook's Start step before any edit (the branch comes from the child's origin default branch, never the pin), the code commits, then the open-MR/PR step, so the PR opens in the child repository and is the run's `mr_url`. No workspace pointer MR; a helper that stops in the child blocks the run (step 4). The runbook helpers already act on the repository they run in; `tests/unit/test_child_repo_publish.py` pins that with a stale-pin fixture workspace (0 behind, PR in the child, no workspace MR for a pointer change).
- **The completion record names only the step that really comes next** (adlc-workspace#168). `post-completion` said "Next: the completion gate" in every workflow run, but the Argo lane and `factory-supervised` have no gate after `execute`. It now says so only when `ADLC_UPCOMING_GATES` names `gate-completion` (the `factory` workflow); otherwise a run with an MR says a person reviews the code MR/PR. Both twins; pinned in `tests/unit/test_post_completion.py`.

## [0.35.0] - 2026-11-22

### Added

- **A factory mission can work against a branch other than the default branch** (SF-FIX-23). `run-branch` asked origin for its default branch and `open-mr` asked the tracker for `default_branch`, so a mission always cut its work from the default branch and opened its MR/PR into it. Every end-to-end test of the factory therefore put a real MR against `main` of a real project, a past failure could not be replayed from its commit, and a skills fix could not be tried before it reached `main`. The Argo lane can now dispatch a mission against a test branch (issue label `target-branch::<branch>`): the pod clones that branch and carries `ADLC_TARGET_BRANCH` (and `WORKFLOW_INPUTS.target_branch`). New `scripts/bash/target-branch.sh` + `scripts/powershell/target-branch.ps1` resolve it in one place (`ADLC_TARGET_BRANCH`, else `WORKFLOW_INPUTS.target_branch`) and validate it (plain branch name, no `..`, `git check-ref-format`). With a target, `run-branch` starts a new run branch from `origin/<target>` and catches an existing intent branch up with `origin/<target>`; `open-mr` opens the MR/PR into `<target>` on GitLab and GitHub, measures an empty run against `origin/<target>`, and refuses to reuse an open MR/PR that targets another branch. A target that is invalid, that the two sources disagree on, that cannot be read (a `WORKFLOW_INPUTS` that is not valid JSON while its text names `"target_branch"`; one that does not name the key stays "no target"), or that is missing on origin stops the helper with exit 2 before anything is pushed — it never falls back to the default branch. Without a target (the variable unset or empty) the helpers behave as before. `factory-runbook`, `references/run-context.md`, `references/tracker-integration.md`, `references/executor.md`, `factory-mission`, `factory-intent` and `factory-review` say so. Pinned by `tests/unit/test_target_branch.py` (bash, plus the PowerShell twins where pwsh exists).
- **`factory-mission --plan` writes the spec gate's payload** (adlc-workspace#164; the agent-composed gate payload decision). In a factory run, whenever `ADLC_UPCOMING_GATES` names `gate-spec`, supervised Phase 1 writes `$ADLC_GATE_PAYLOADS/gate-spec.json`: a one-line `summary`, the outcome, acceptance criteria and files as `sections`, and the draft MR as an artifact only when one was opened. The approver then sees the plan at `gate-spec` even with no commits and no MR (adlc-cli renders it, tikalk/adlc-cli#113). Pinned by `tests/unit/test_factory_mission_gate_payload.py`.

### Changed

- **`factory-mission` asks through the question payload, never in prose** (adlc-workspace#151; the run-questions decision). Step 8 of "In a factory run" replaces "Never ask a question": both phases read `ADLC_STEP_ANSWERS` first (`answer_plan`, `answer_execute`); when a person is needed, the work so far is published first (a `wip(<run_id>): paused at <step> for a question` commit, then the runbook publish procedure with `--kind code`, reusing the run's one draft MR/PR), then `$ADLC_STEP_QUESTION` is written (`summary`, 1–3 questions with `id` and `text`, `mr_url` when open) and the step returns 0. No diff means no MR and "no MR yet"; a failed publish writes no payload and blocks with `blocked: pause publish failed (<reason>)`; a raw lane run without the payload path blocks with the question. Only the orchestrator writes the payload. The shared executor's question handling and the supervision override say the same.

## [0.34.0] - 2026-11-21

### Added

- **End-of-`plan` decision-record check, proposal records, and early draft MR across lanes**. `mission-brief` now runs a record check at the end of `plan` (keeping the 7-step lifecycle table intact) against `docs/adlc/memory/adr/adr.md` and `docs/adlc/memory/pdr/pdr.md` (with legacy `.adlc/memory` fallback), emitting `PASS` or `DECISION_RECORDS_CAPTURE_NEEDED` and writing flat `status: proposed` drafts under `.adlc/drafts/{adr,pdr}/<ID>-<slug>.md` with `approvers`, `proposed-by`, and `source` frontmatter plus `# <ADR|PDR>-<NNN>: <title>`, `## Context and Problem Statement`, and `## Decision Outcome` headings (advisory outside `ADLC_RUN_ID`, packaging proposal paths for human `/architect-clarify` + `/architect-implement` or `/product-clarify` + `/product-implement` promotion into `docs/adlc/memory/`). `factory-mission` delegates after `plan` to `factory-runbook` (`--kind code`, `--output-type draft --step plan`) in branch-first order (check out/reuse mission branch → stage/commit allowlisted proposals → push and open/reuse early draft MR when commits exist ahead of base; 0-commit `PASS` omits `mr_url`), supports `--plan` Phase 1 return (`plan-ready` / `plan-ready: decision-records-proposed`, keeping `executing`, where listed `status: proposed` drafts at `gate-spec` use `reject` / `on_reject: abort` → promote via clarify + implement → re-run `factory-supervised`), tracks `record_captures` durably via prior `reason=decision-records` issue comments and mission-owned `.adlc/workflows/runs/<run_id>/mission-state.json` (never engine-owned `runs/<run_id>/state.json`) bounded by `max_record_captures: 2` in `mission-template.yml`, and halts unattended `DECISION_RECORDS_CAPTURE_NEEDED` runs non-zero before `validation` after posting `factory-run:ended` (`reason=decision-records`), bouncing `executing` back to `spec-gated`, releasing the lease, and writing `blocked: decision-records`. Pinned by `tests/unit/test_record_capture_contract.py`.

### Changed

- **factory-runbook resolves the run context in raw lane runs** (SF-SKILL-03). Review runs and `autonomous` missions are raw agent runs: the Argo lane starts the agent directly, adlc-cli never runs, so `ADLC_RUN_ID` was unset, `run-branch.sh` / `open-mr.sh` / `commit-step.sh` (and their PowerShell twins) no-opped with "no run context — skipped", and agents improvised: octopus-next!1322 was opened by hand under `run mission-1517-manual`, and review verdicts carried invented run ids (`run=local`, `run=mr-1335`, `run=factory-review-1332`). New `scripts/bash/run-context.sh` + `scripts/powershell/run-context.ps1` resolve the run id from `ADLC_RUN_ID`, else from the lane's `WORKFLOW_INPUTS.run_id` (the GitLab event UUID; the chart placeholder `pending` and unsafe ids are ignored), and the issue ref from `ADLC_ISSUE_REF`, else `WORKFLOW_INPUTS.issue_ref` when it is an issue ref (a review's MR ref is not). The three helpers adopt it before their no-op check. `factory-mission`'s "In a factory run" section, `mission-brief`'s local-session rule, the runbook's direct-invocation guard and `references/run-context.md` now name both run kinds, use the resolved id for every `<run_id>`, and forbid setting `ADLC_RUN_ID` by hand; `ADLC_STEP_OUTPUT` is written only when set. The helper test harnesses strip `WORKFLOW_INPUTS` so a test run inside a runner pod does not inherit the pod's context. Pinned by `tests/unit/test_run_context.py` (bash, plus PowerShell twin parity where pwsh exists).
- **Specify→clarify handoff contract pinned** — `.skills-deps.json` gains the missing `change-specify → change-clarify` and `evals-specify → evals-clarify` install-closure edges (installing either specify skill alone previously left a dangling handoff), and `evals-specify` no longer says "auto-handoff": clarify skills are `disable-model-invocation: true`, so outside a workflow step the specify skill packages context and names the command — the user runs the gate; auto-invocation exists only as an explicit factory workflow step (`factory-intent` / `factory-init` chains). Pinned by `tests/unit/test_specify_clarify_closure.py`.
- **Mission Briefs carry an `Evidence base` with a mandatory counter-evidence bucket** (intake evidence contract, adlc-workspace). The 2026-11-18 inbox audit found three intake defects the brief format could not express: requester self-notes were counted as sources but never read, same-day arrivals fell outside the synthesis cutoff without a trace, and no bucket existed for a source that contradicts the brief. The canonical template now carries an `Evidence base (as of <ISO timestamp>)` block with `Read` / `Counter` / `Unread` / `Self-notes` buckets and rules R1–R4; `factory-queue` plan mode generates it and flags a generated brief whose block is missing in the dry-run preview; `factory-mission` intake validates it and discloses legacy briefs as `not declared` instead of hard-blocking; `factory-orchestrator` attaches it to research that feeds a future brief. A brief with no external sources states `direct request — no external sources`. Pinned by `tests/unit/test_intake_evidence_contract.py`.
- **`open-mr` takes its provider from the code host, not the issue tracker** (adlc-workspace#111). `open-mr` (bash + PowerShell) chose the provider from `ISSUE_PROVIDER` and refused any origin on another host, so a GitLab issue could never open a PR on a GitHub repo such as this one. Now the origin host decides: `github.com` → `gh`, `GITLAB_HOST` → `glab`, any other host is refused before any API call. On a cross-host run (issue and code on different hosts) the issue is not read through the code host, no milestone is set, the runner's own account is assigned (the initiator is ignored), and the description links the issue by its full URL. Same-host runs are unchanged. Pinned by `test_open_mr_cross_host_opens_a_github_pr_for_a_gitlab_issue`, `test_open_mr_same_host_github_still_propagates_the_issue_milestone` and `test_open_mr_refuses_an_unknown_origin_host_before_any_api_call`, with pwsh mirrors.
- **factory-review pre-PR verdict preview executes the six passes read-only** (GitLab work item 45, owner decision) — `factory-review --preview` runs the six owner-confirmed passes (bugs, security, spec-compliance, test-integrity, ci-integrity, quality) via the single reviewer procedure in `skills/factory/factory-review/SKILL.md` section 6, reusing the normal-review checklists read-only (Auditor/Adversary/Pragmatist lenses, deterministic `synthesize-findings` tagging, no fix/converge, no head binding). The bash + PowerShell twins are the deterministic envelope only: they discover changed files, run provenance intake, sanitize, and render reviewer-supplied evidence verbatim, generating no findings; invoked without reviewer evidence they report `unverified: reviewer procedure not invoked in this shell-only run`. Output stays draft-labeled with no head-SHA marker, no outcome/importance fields, no tracker writes, never posted. Missing provenance ("which files came from where" + AI-contribution-policy compliance) is requested at intake; no verdict is produced until provenance is provided. Formal REVIEW.md policy fields and owner questionnaire values are captured through the owner sign-off path (a separate PR), not here. Machine checks verify envelope, structure, and auditability — not execution. Pinned by `tests/unit/test_factory_review_preview.py`, `tests/unit/test_factory_review_provenance.py`, and PromptFoo graders `check_factory_review_preview_draft`, `check_factory_review_preview_readonly`, `check_factory_review_provenance_intake` plus six `preview-execution-<pass>` scenarios.
- **factory-queue plan mode no longer stamps gating or dispatch labels at creation** (adlc-workspace#100–#103). Plan mode's "Push to Q" step told the agent to stamp automation-gating and dispatch labels on each generated issue. A dispatch label on a newly opened issue triggers the Argo lane, so the four M17 issues started missions while still at `intent`. Generated issues are now created at `intent` plus grouping labels only; the AI-triage proposal lives in the plan output, and the labels land on Intent Gate approval. New invariant 4, "Dispatch Labels Only on Approval". Pinned by `tests/unit/test_factory_queue_dispatch_labels.py`.
- **factory-mission moves the issue to `validation` in factory runs** (adlc-workspace#92). Under `ADLC_RUN_ID` the agent follows only the "In a factory run — do exactly this" section, which had no lifecycle step. A workflow-path run could therefore leave its issue `executing` after opening the code MR, as #88 did, while the raw path set `validation` from Phase 6. The section now has a step 3: once the code MR/PR is open, move `executing` → `validation` through the Set Lifecycle step; with no MR, leave the label and say so in the `conclusion`. Pinned by `test_factory_run_section_moves_the_issue_to_validation`.
- **`factory-deploy` renamed to `factory-release`** (`skills/factory/factory-release/`,
  was `skills/factory/factory-deploy/`): the release orchestrator now carries the
  name of the lifecycle phase it owns end-to-end. Alias-free rename per the
  factory-intent precedent — source-tree `git mv`, full reference sweep
  (SKILL.md, `workflow.yml` id, orchestrator routing, README, grader and its
  tests renamed `check_factory_release_gates`), consumers regenerate shims via
  `adlc-cli skills add`. History (past changelog entries, PRD/AD delta sections)
  keeps the `factory-deploy` name verbatim.

### Added

- **Recurrence-evidence validation (adlc-workspace#94 / branch #90, Piece 3, recurrence rerun-idempotency decision)** — `skills/factory/factory-learn/scripts/bash/verify-recurrence.sh` and its PowerShell twin `skills/factory/factory-learn/scripts/powershell/verify-recurrence.ps1` validate factory-review verdict evidence and append only live-head-at-verification observations (`verified-how=live-head`, `standing=live-head-at-verification`) to append-only `references/recurrence-ledger.tsv`. Strict v1 rules: marker-region-only 40-char SHA, equality with independently fetched live PR head, newest qualifying OWNER/MEMBER/COLLABORATOR verdict, run-home corroboration via new `brief.md` fields (`review-target-repo`, `review-target-pr`, `reviewed-head`), exact Layer F finding-lines with fail-closed `run-unresolvable`/`run-mismatch`/`finding-unparseable`/`finding-diverged`, and Layer P prose divergence scoped strictly to the winning collaborator verdict body. Recurrence requires same `(pass, check-item)` on two distinct PRs. Observation-identity idempotence (recurrence rerun-idempotency decision): same recurrence key + same provenance is a DUPLICATE rerun (exit 0, ledger unchanged, no restamp) even when `verified-at` differs; any other provenance difference aborts as a conflict. Local `flock` / exclusive lockfile + atomic replace; single-active-writer PR + strict-freshness merge enforcement + CI (branch freshness, header/duplicates/provenance, writer count across `.tsv`/`.sh`/`.ps1`). Pinned by `tests/unit/test_recurrence_evidence.py`, `tests/unit/test_recurrence_commands.py`, and `tests/unit/test_recurrence_twin_parity.py`.

- **Correction-elimination ladder for recurring corrections (adlc-workspace#94 / branch #90, recurrence rerun-idempotency decision)** — every recurring correction signal is routed through an ordered ladder: **Tier 1 structural elimination** (architecture/types/schemas via `/architect-specify` + ADR), **Tier 2 mechanical enforcement** (REVIEW.md pass, lint, unit test, pre-commit, CI job, or binary grader — team-levelup action P preferred, `/evals-specify` for new criteria, cross-referenced with EVAL-010 and EVAL-016), **Tier 3 judgment** (prose CDR only for genuine judgment calls). Classification precedes scoring; scoring never overrides it; a mechanically checkable mistake never defaults to a prose CDR. Wired into factory-review §5 (+ `review-policy.md` Twice-Mistake section), team-levelup Phase 1b, and factory-learn's retrospective route (Git signals reuse `change-init` Phase 6 grep shapes verbatim; recurrence identity is same pass + same check item; evidence stays in `adlc-team-skills`; `memory.jsonl` contract unchanged). New **EVAL-016** criterion (goldset + binary grader `check_correction_ladder.py` + unit tests + `config.js` scenario) tests routing to a named elimination vehicle vs prose-first/vague/negated failures. Pinned by `tests/unit/test_correction_ladder.py`.

- **factory-release `close-milestone` and `update-roadmap` steps**: the release
  workflow gains two terminal steps after `publish` (10 → 12 steps).
  `close-milestone` resolves the shipped milestone from the MR/issue milestone
  inheritance, records a no-op when none is linked, halts listing open issues,
  and writes only through the issues-provider milestone API. `update-roadmap`
  flips the milestone row in `docs/adlc/product/roadmap.md` (active → closed
  with release version and date) through the run's normal publish path; monitor
  handoff and the conditional change record come last. Contract tests extended
  in `tests/unit/test_factory_release_skill.py` (12-step shape, terminal
  ordering, step semantics, no-alias guard).

- **factory-review `pass: issue-conformance`** (`skills/factory/factory-review/`):
  the review pipeline now judges a PR/MR against its governing issue's Mission
  Brief (per the factory-review issue-conformance product record and its
  architecture mechanism in the adlc-workspace) — per-criterion `met` / `not-met` /
  `unverified` accounting with evidence, Non-Goal overreach and Constraint
  violations as Important findings, disclosed `unverified: no governing issue
  brief` degradation, reviewer-directed issue text treated as data via the
  security pass. New binary grader `check_issue_conformance` (EVAL-FACTORY-023)
  with 5 scenarios, contract test `test_factory_review_issue_conformance.py`.
  Refs tikalk/engineering/agentic-sdlc/adlc-workspace#35.

### Fixed

- **Proof of work is accounted for against the issue's Definition of Done** (SF-SKILL-07; octopus-next#1508). A mission skipped a DoD item the issue explained how to do (a verified screenshot from a named staging script) and wrote "not run (no staging env in this pod)"; the only proof-of-work check was "`mr_url` is not empty". The mission now writes `.adlc/workflows/runs/<run id>/proof-of-work.json` (one entry per DoD item: done with evidence, or skipped / not-applicable with a reason) and runs new `factory-runbook/scripts/bash/check-proof-of-work.sh` (and PowerShell twin, same embedded checker), which reads the DoD list from the issue, fails (exit 1) on an unaccounted item, a `done` without evidence or a "pending"/"todo"/"tbd" reason, exits 3 when items were skipped (or 1 with `--fail-on-skip`), and prints a "Proof of work" block — listing every skipped and not-applicable item with its reason — that the completion record carries. Skipped-item policy (accept when disclosed) awaits owner confirmation. Pinned by `tests/unit/test_check_proof_of_work.py`. The command checks the ledger the mission wrote about itself — that every item is accounted for — not the work (`"evidence": "done"` passes); wording corrected by SF-FIX-11.
- **Factory skill text no longer contradicts itself or calls an advisory check enforcement** (SF-FIX-11; found by a second review of the merged SF-SKILL fixes). Text only, no script changes. `factory-review` §2 step 5 gave two posting instructions ("submit … `create_pull_request_review` or `gh pr review`", then "post with `post-verdict.sh`") — an agent doing both posts two verdicts; the first paragraph now says what the verdict contains, posting is the "Post, then confirm" paragraph only, and the hand-made forms are the fallback for an install without the script. It told the agent to "end the run as failed", which a raw agent run cannot do (it exits 0): it now says the lane, not the agent, fails the run, through `post-verdict.sh --check-only`. It called the head rule "enforced mechanically" by `check-verdict-head.sh`: that script reads GitHub only and its CI job is advisory (the eight fix PRs merged with it red), so the text says "checked, not enforced" and names `post-verdict.sh --check-only` for GitLab. One definition of "factory run": `factory-review` no longer accepts the arguments alone when a person types them in a local session, and `factory-intent` (which knew only `ADLC_RUN_ID`) points to `factory-runbook/references/run-context.md` in its three places. `factory-mission` says where another skill's scripts live (running is not sourcing; `<skills dir>/factory-runbook/scripts/bash/<name>.sh`), gives the missing instruction for `check-proof-of-work` exit 2 ("no Definition of Done section": skip the check and say so in the completion record), says the command checks that items are accounted for, not the work, and says `post-completion` never posts the same outcome twice. A finding's own sub-headings use `#### `. `tracker-integration.md` Operation 5 reads GitLab notes with `--paginate`. Pinned by `tests/unit/test_factory_skill_text_consistency.py` (11 tests, all failing before).
- **factory-review verdicts follow one schema with a generated marker** (SF-SKILL-02). Review verdicts typed the marker by hand and drifted: invented run ids although the lane passes the real one in `WORKFLOW_INPUTS` (`run=factory-review-1332`, `run=mr-1335`, `run=local`, `run=mission-1517-manual`), `findings=0` with `nits=1` (octopus-next!1321), the marker on line 5/23/62, headings changing per run, and interactive wording ("not yet posted (needs your confirm)") in posted verdicts. New `factory-review/scripts/bash/verdict-schema.sh` + PowerShell twin `verdict-schema.ps1` (one node script embedded in both): `marker` prints the one canonical marker (run id from `ADLC_RUN_ID`, else `WORKFLOW_INPUTS.run_id`, else `interactive` in a local session; `outcome=` and `findings=` derived from the counts, never merge-ready when `status=failed`); `lint` enforces the marker on the first line, token order, the run id, count arithmetic, `## Verdict` / `## Important findings` / `## Nits` with one `###` per finding and `None.` for an empty section (project sections may sit around them), and no interactive hand-off wording; `run-id` prints the resolved id. `post-verdict.sh`/`.ps1` lint every body before posting and refuse one that fails. `factory-review` step 5 says to generate the marker and never type it. Pinned by `tests/unit/test_factory_review_verdict_schema.py`.
- **The verdict lint no longer refuses a verdict that quotes hand-off wording** (SF-FIX-11; follow-up to SF-SKILL-02). `verdict-schema lint` scanned the whole body, code blocks included, for interactive hand-off text ("proposed comments", "not yet posted", …), so a review that *cited* such a line was refused — reproduced: any MR touching octopus-next's `octopus-mr-review/SKILL.md`, whose step 6 item is literally "**Proposed comments**", failed with `phrasing: interactive hand-off text "Proposed comments"`, and `post-verdict` then posted nothing. The wording check now reads only what the reviewer wrote: text inside a fenced code block (` ``` ` / `~~~`), a block quote (`>`) or a code span is a quotation and passes; the same words as a heading or in plain prose still fail, and the refusal says how to cite a line. The count error for a `### ` sub-heading inside a finding now says to use `#### ` there. Same embedded script in the bash and PowerShell twins. Pinned by `test_quoted_hand_off_text_passes_the_lint`, `test_hand_off_text_in_the_reviewers_own_words_still_fails` and `test_a_sub_heading_inside_a_finding_names_the_fix` in `tests/unit/test_factory_review_verdict_schema.py`.
- **Every mission leaves exactly one completion record on its issue** (SF-SKILL-05; adlc-workspace#66–#68, #76). octopus-next missions ended with no completion note (#1507, #1510, #1512, #1516: Argo "Succeeded", only a start marker), or with records in three marker spellings, one with an invented run id (#1523 `run=test-1523`), or wrote "completed" for a run its completion gate then parked (#1530). New `factory-runbook/scripts/bash/post-completion.sh --outcome <done|no-op|blocked|failed> --conclusion <line>` (and PowerShell twin) posts one record per run (`<!-- factory-mission:step=complete status=… run=… type=decision outcome=… -->`; blocked/failed records also carry the `factory-run:ended` marker, so a failed run still gets one note), takes the run id from the run context only, posts nothing when the run already has a record (any of the three markers), says when a completion gate still follows, and reads the record back. `factory-mission` factory-run step 5 requires it on every outcome (step 4's no-MR note is that record); Phase 6 uses it and retires the `factory-mission:status=completed:run=` spelling. Pinned by `tests/unit/test_post_completion.py`.
- **`post-completion` records a retry that ended differently, and reads every page** (SF-FIX-11; follow-up to SF-SKILL-05). Two defects of the merged script, both reproduced with the fake tracker before the fix. (1) Any earlier record of the same run id counted as final, so when the lane retried a pod (same `WORKFLOW_INPUTS.run_id`) or `workflow resume` continued a run (same `ADLC_RUN_ID`) and the retry opened the MR, `--outcome done` printed "already on …", exited 0 and posted nothing: "Mission failed" (or a plan-phase `factory-run:ended reason=decision-records` note) stayed the last word on the issue. The run's **newest** record now decides: the same outcome posts nothing; a different outcome is posted as a new record with a `**Replaces:** this run's earlier record (…)` line. (2) Reads were one page of 100; GitHub lists comments oldest first, so on an issue with 100 or more comments the read-back never saw the record it had just posted — three duplicate records, then exit 1. Every read now passes `--paginate` (both providers) and accepts back-to-back JSON arrays. Also: error lines end with the tracker CLI's own last stderr line (the HTTP status; token-shaped strings removed), where 401, 403 and 404 all read "cannot read the notes"; and after a read-back that fails the command re-reads instead of posting again (exit 2 if it stays unreadable). Bash + PowerShell twin, same embedded record search. The fake tracker gains a `gh` mode, `FAKE_PAGE_SIZE` and `FAKE_READ_FAIL_AFTER_POST`. Pinned by `tests/unit/test_post_completion.py`.
- **The Set Lifecycle step is a command that checks itself** (SF-SKILL-04; octopus-next#1507 stayed `executing` after its code MR !1302 opened, with the move to `validation` already in the skill). New `factory-runbook/scripts/bash/set-lifecycle.sh --to <state> [--issue <ref>]` (and PowerShell twin) adds the target, removes every other lifecycle label in the same call, re-reads the labels and exits 1 unless exactly the target remains; it never touches `resume`, defaults `--issue` to the run's issue (run-context), and refuses (exit 2) when a repo maps custom label names. `factory-mission`'s factory-run steps 3 (`validation`) and 4 (edge 12, `spec-gated`) and tracker-integration Operation 9 now name it; workflow overrides can call it as a `shell` step. Pinned by `tests/unit/test_set_lifecycle_script.py` (both twins against the fake tracker `tests/fixtures/fake-tracker/glab`).
- **Skills forbid label writes that replace the whole label set** (SF-FIX-04; adlc-workspace#101, agentic-container!55). In runner pods agents hand-wrote label calls such as `--data "labels=Backlog,Fullstack,autonomous,validation"`; on GitLab `labels=` in a PUT is the complete set, so every label not listed is deleted. GitLab's label history shows it: adlc-workspace#101 (2026-11-16) lost `InProgress`, `agent-can-execute`, `epic` and `supervised` in the write that added `validation`; agentic-container!55 (2026-10-31) lost `supervised`. Without the dispatch label the close, resume and triage triggers no longer match the issue. The guidance never forbade a full-list write, showed only the `glab issue update` CLI form, and for GitHub MCP told the agent to send "the full `labels` array". `tracker-integration.md` gains Safety Constraint 11 ("Labels are added and removed by name — never replaced", with the reason and the evidence), the `glab api … -f add_labels=… -f remove_labels=…` form in Set Lifecycle step 3, and an "Other label writes (stamping)" block with add-only forms for MR and issue labels; the GitHub MCP line now says not to use `update_issue` with a `labels` array. The stamping lines of `factory-mission`, `factory-queue` and `tracker-integration` §3 and `factory-review` Safety 7 point to the add-only form; `review-loop.md`'s hand-made "stamp `lifecycle=intent`" goes through `set-lifecycle.sh`. A label that is one of a set (the dispatch label, the automation-gating label) is written with one call that adds the chosen label and removes the others of its set (`add_labels` + `remove_labels`; `--add-label` + `--remove-label`), so a re-triage after a spec correction cannot leave two dispatch or two gating labels on an issue; `factory-queue`'s Label Stamping and Operation 9 say so. Text only, no script changes. Pinned by `tests/unit/test_no_full_label_replace.py`, a lint over every file under `skills/` (fails on the pre-fix tree).
- **factory-review posts the verdict and confirms it landed** (SF-SKILL-01; octopus-next!1298, !1302, adlc-argo-wf!84, agentic-container!55). Reviews composed a full verdict, ended with it as the agent's final message (or a "verdict preview — not yet posted"), posted nothing, and still reported `Succeeded`; the Slack status line only quoted the message. New `factory-review/scripts/bash/post-verdict.sh` + PowerShell twin `post-verdict.ps1`: it validates the body (exactly one review marker, on the first non-blank line, `head=` equal to the reviewed head, a valid `run=`), posts it (GitLab threaded discussion through `glab api`, GitHub COMMENT review bound to the head through `gh api`, never an approval; the provider follows the `--mr` ref form), reads the thread back, retries a lost post, is idempotent per `run=`/`iter=`/`head=`, exits 1 when the verdict never lands and 2 on bad input or an unreadable thread; `--check-only` answers the same question for a lane step after the agent exits. Both twins run the same node scripts. `factory-review` §2 step 5 now requires it ("Post, then confirm") and states that a project review skill named by `REVIEW.md` never turns the verdict into a draft. `tracker-integration.md` gains `glab api` rows for Operations 4, 5 and 7, the read-back rule, and a tool-selection rule that tests GitLab with a real `glab api` call instead of `glab auth status`, which reports no login in runner pods while `glab api` works from `GITLAB_TOKEN` (S38). Pinned by `tests/unit/test_factory_review_posts_verdict.py`.
- **`post-verdict` and `set-lifecycle` say why the tracker refused, and `post-verdict` reads every page on GitLab** (SF-FIX-11; follow-up to SF-SKILL-01 and SF-SKILL-04). Both scripts discarded the tracker CLI's stderr, so a 401, a 403 and a 404 all printed "cannot read the notes" / "the tracker refused the post" / "cannot read the labels" — and the skill forbids falling back to another tool, so the agent stopped with no reason to report. Every such line now ends with the CLI's own error line (the one carrying `HTTP <status>`, else its last line; at most 200 characters, token-shaped strings removed), e.g. `cannot read the notes of g/p!7 — glab: 403 Forbidden (HTTP 403)`. `post-verdict` read only the newest 100 GitLab notes (system notes and inline diff notes count toward the 100) while its GitHub branch paginated: on a busy MR `--check-only` answered MISSING for a verdict that was there and the already-posted lookup posted it a second time — reproduced with the fake tracker; the GitLab read now passes `--paginate` too. Bash + PowerShell twins. Pinned by `test_a_gitlab_verdict_older_than_one_page_is_found` and `test_the_trackers_own_error_is_in_the_error_line` in `tests/unit/test_factory_review_posts_verdict.py`, and `test_the_trackers_own_error_is_in_the_error_line` in `tests/unit/test_set_lifecycle_script.py`.
- **In a factory run the factory skills' must-do steps beat interactive wording** (SF-SKILL-06; octopus-next !1298, adlc-argo-wf !84). `factory-review` gains an "In a factory run — these rules win" section: `REVIEW.md` and project skills supply checks and severities only, never output or interaction rules; nobody is asked anything; it recognises review lane pods without `ADLC_RUN_ID`. tracker-integration Safety Constraint 1 (dry-run + explicit confirm), Operation 9 Dry-Run Gating and factory-review Safety 3 are scoped to local sessions — in a factory run the writes a step owns execute at once and are confirmed by read-back. tracker-integration Safety Constraint 6 and factory-review Safety 7 no longer forbid the label edits that Set Lifecycle and factory-review §2 step 6 require. `factory-mission` states that project instructions say *what* to build, not *how to interact*, and that an item it cannot do is reported, never "pending". New `factory-runbook/references/project-contract.md` lists what a consumer's `REVIEW.md`, `AGENTS.md`, issue Definition of Done, provider file, workspace file and workflow override may and may not change. Pinned by `tests/unit/test_factory_run_precedence.py`.
- **A new code run branch starts from origin's default branch, not from HEAD** (SF-SKILL-08; octopus-next !1308 review finding C1, hand commits on !1312 and !1315). `run-branch.sh --kind code` (and its PowerShell twin) created `factory/mission/<repo>-<iid>` from whatever was checked out — after the intent step, the intent run branch — so the run's planning drafts (`.adlc/drafts/**`, `docs/adlc/**`) landed in every supervised code MR. A new code branch now starts from origin's default branch (asked with `git ls-remote --symref` and fetched, else the clone's `origin/HEAD`, `origin/main`, `origin/master`; HEAD only when none exists, with a warning). Files the mission wrote but has not committed yet (its proposal records) move along. Existing code branches and all intent branches are unchanged. Pinned by the `test_a_new_code_branch_*` tests in `tests/unit/test_intent_run_helpers.py` and its PowerShell twin module.
- **The publish helpers stay no-ops in a review run** (SF-FIX-11; follow-up to SF-SKILL-03). SF-SKILL-03 made `run-branch`, `commit-step` and `open-mr` adopt the lane's run id from `WORKFLOW_INPUTS`, so that autonomous missions can publish. A review pod has the same lane run id — with a merge-request ref where a mission has its issue — so the three helpers became live there too: reproduced, `run-branch.sh` in a review-pod environment switched the review checkout to `factory/intent/run-<uuid>` and exited 0 (before: "skipped"). Nothing in `factory-review` calls them, so the risk was a confused or self-healing agent. `run-context.sh` / `.ps1`, when sourced, now also set `ADLC_RUN_CONTEXT_SOURCE` / `$AdlcRunContextSource` (`adlc`, `lane` or `none`; a plain variable, not exported), and a helper that got its run id from the lane without an issue prints "review run … skipped" and changes nothing (`commit-step` prints `sha: none`; `--commit` and the `commit_steps` opt-in still commit, under the real run id). Missions are unchanged: every mission lane passes an issue ref. `references/run-context.md` says so. Pinned by `test_bash_helpers_stay_out_of_a_review_run`, its PowerShell twin and `test_sourcing_tells_the_helper_where_the_run_id_came_from` in `tests/unit/test_run_context.py`.
- **factory-mission / mission-brief functionality restoration** (`skills/factory/factory-mission/`, `skills/mission/mission-brief/`):
  converge-loop control (counters, circuit breaker, score regression,
  `max_spec_corrections` bound) restored to `factory-mission` as a new
  `### Phase 5: Converge Loop Control` — the harness owns the counters, the
  verdicts stay in `mission-brief`; four step guardrails lost in the
  mission-* fold restored to `mission-brief` (specify never selects
  technologies or plans files; plan treats acceptance criteria as the
  definition of done; code never weakens the tests to pass; converge judges
  from `brief.md` and non-goals, never from the verifier's own findings);
  single `brief.md` owner (mission-brief constructs, the executor phase only
  persists); continuous phase numbering with the line-16 checklist matching
  the DAG; framework-lane resolution deduplicated to a pointer at
  mission-brief's detection section; scan-based skill routing demoted to
  harness Skill-tool resolution (step prompts name skills by exact name, the
  subagent resolves them via its Skill tool), with
  `references/agent-integrations.md` shrunk to a commands-dir fallback and
  the `tests/e2e/test_universal_skill_orchestration.py` simulation suite
  removed. `skills/factory/factory-review/references/review-loop.md`'s
  factory-mission Phase-5 mirror line re-pointed at the clarify-gate routing
  (was "→ Phase 6"). EVAL-005 rewritten to grade the new contract
  (`evals/promptfoo/goldset.md`, `goldset.json`, `config.js`,
  `graders/check_universal_skill_routing.py`): the criterion now requires
  delegation prompts to name skills by exact name with Skill-tool resolution
  and the commands-dir fallback, and treats the removed scanned-inventory
  prompt ("Available Skills in This Workspace") as a **fail** case
  (EVAL-005-CASE-2); README's "Universal orchestration" section states the
  harness-native mechanism (was "scans installed skills directories").
  Pinned by `tests/unit/test_mission_brief_fold.py`,
  `tests/unit/test_factory_mission_loop_contract.py`,
  `tests/unit/test_factory_mission_skill_routing.py`, and
  `tests/unit/test_eval005_skill_routing_contract.py`.

- **team-boot ChDR counting + submodule CDR discovery** (`skills/team/team-boot/scripts/`):
  ChDR scope count is now file-preferred with index-only fallback — record
  files are the inventory when they exist, index rows only when they don't —
  so a 13-line `chdr.md` holding one row plus its matching record file reports
  exactly `1 ChDRs` instead of `14` (BRE `^\| ChDR` matched every line plus
  index+file double-count). Fixed `^\| ChDR` → `^| ChDR` in both Bash and
  PowerShell. Pending-CDR discovery now detects `TEAM_AI_DIRECTIVES/.git` with
  existence (`-e`/`Test-Path`) instead of directory-only (`-d`), so submodule
  and worktree checkouts (gitfile `.git`) contribute their `adlc` branch drafts
  to the pending total instead of being silently skipped. Pinned by
  `tests/unit/test_team_boot_counts.py`.

## [0.33.0] - 2026-11-05

## [0.32.0] - 2026-10-29

### Changed
- **`open-mr` twins delegate ownership to `resolve-mr-ownership`** (adlc-workspace#20) — `open-mr.sh`/`open-mr.ps1` invoke the deterministic resolver twins for the milestone/assignee decision (payload `{provider,issue,mr,initiator,runner,denied_scope}`), sending only resolver-returned fields in the create body; reuse path returns the open MR untouched with no issue read and no resolver call; denied scope blocks before push naming the scope; GitHub path gains parity (bare create, then patch-only-returned). Pinned by delegation tests in `tests/unit/test_intent_run_helpers{,_pwsh}.py`.

- **Lifecycle lint and confirm-gated backfill** (adlc-workspace#83). `factory-tickets` gains a read-only `lifecycle-lint` (bash and PowerShell, GitLab and GitHub). It checks that every non-interactive issue carries exactly one lifecycle label and that closed issues are `done` or `cancelled`. It proposes one label per violation, using merged MR/PR evidence for closed issues; an open issue with only a terminal label gets `-` for a human decision. `interactive` issues are reported but never counted. `factory-setup` Mode 3 gains `lifecycle-backfill`, which reads the lint's JSON plan. It prints the dry-run table and makes no tracker call unless run with `--apply`, which is allowed only after the human confirms the table. Each applied row gets one Set Lifecycle call and a re-read check. Pinned by `tests/unit/test_lifecycle_lint_backfill.py`.
- **A closed issue ends with one terminal lifecycle label** (adlc-workspace#82). `factory-review` babysit and the `factory-orchestrator` wrap-up move the issue to `done` on merge and to `cancelled` when it is closed without a merge, through the Set Lifecycle step. The §2 table names the lane close Sensor (adlc-argo-wf) as the owner for closes outside the factory. `factory-setup` Mode 3 now also checks that every lifecycle label has a description, from a table of expected descriptions. It fills empty descriptions in the same confirm-gated provisioning step, and it removes a label with the retired `factory-stage` prefix only on explicit confirmation, never headless. Pinned by `tests/unit/test_terminal_lifecycle_contract.py`.
- **Bash setup scripts standardized on `jq`** — all bash setup scripts build JSON output with `jq -n` (no `python3` execution remains in `.sh` files). Requires `jq` on PATH: scripts fail loudly with `ERROR: jq is required...` instead of silently resolving defaults. Inject/uninstall write back through the existing path (keeps file mode and symlinks); uninstall handles a managed section starting on line 1 (BSD `head` compatible). JSON validation uses `jq empty` (parsing only — a valid `null` passes). Pinned by inject/uninstall/mode/symlink regression tests in `tests/unit/test_team_setup_deterministic_flags.py`.

- **Atomic lifecycle transitions through one Set Lifecycle step** (adlc-workspace#81) — `tracker-integration.md` Operation 9 defines the shared **Set Lifecycle** step. It resolves the seven states through the `labels:` mapping, adds the target and removes **any** other lifecycle label in the same call (`glab issue update --label --unlabel` / `gh issue edit --add-label --remove-label`), re-reads the labels to verify exactly one remains, and never touches the `resume` trigger. Operation 9 no longer moves lifecycle labels on PRs/MRs. `factory-queue` (Intent Gate edges), `factory-mission` (`executing`, the dependency-gate revert, `validation`), `factory-review` (keeps `validation`) and `factory-orchestrator` (`done`) call the step, and so does the lease ACQUIRE. New goldset criterion `lifecycle-single-label` (`EVAL-FACTORY-022`) with grader `check_lifecycle_single_label`: it fails when two lifecycle labels coexist after a transition, or when a label is added without removing the others. Pinned by `tests/unit/test_set_lifecycle_contract.py` and grader unit tests.
- **One lifecycle state machine in `tracker-integration.md` §2** (adlc-workspace#80) — the lifecycle dimension gains `parked` (seven exclusive states; `done`/`cancelled` terminal), `resume` is documented as a transient trigger label on `parked` → `executing` that the runtime removes, and a ten-edge transition table names each edge's trigger, owner and dispatch difference (`parked` edges are supervised only). Lifecycle labels are bare names: Operation 9's commands, the `issues-provider.yml` vocabulary and its `labels:` mapping example drop the `factory-stage:` prefix (mapping keys are now `executing`, not `factory-stage:executing`). `factory-orchestrator` points at the table. Pinned by `tests/unit/test_lifecycle_state_machine_contract.py`.

### Added

- **`tech-radar-boot` reads the adlc-radar OKF knowledge repository** — the radar opinion now comes from `knowledge/technologies/` (the system of record) in `gitlab.tikalk.dev/tikalk/engineering/agentic-sdlc/adlc-radar` instead of the generated `radar.json`: one Markdown document per technology with OKF frontmatter (`title/quadrant/ring/include`) and `## Why` / `## Description`, navigated index → quadrant → document. `radar-search.sh` / `radar-search.ps1` keep a shallow clone in `${XDG_CACHE_HOME:-$HOME/.cache}/adlc/radar`, refresh it after `ADLC_RADAR_TTL` (default 3 days, `--refresh` forces), parse frontmatter + `## Why` (no HTML parsing, still bash+jq / native PowerShell, no Python), and keep the alias map, the markdown/JSON output contract, duplicate-placement conflict flags, and new `--quadrant` / `--ring` / `--limit` / `--include-excluded` filters. `ADLC_RADAR_REPO` points the helper at an existing local clone. Degradation is explicit and ordered: fresh OKF tree → **stale clone with a visible warning** → **public `https://tikalk.com/radar.json` with a visible notice** → `radar unavailable`. `radar.json` is never read from the repository. Pinned by a fixture knowledge tree (`tests/fixtures/radar-okf/`) so the suite never touches the network; stale, fallback, and total-unavailability paths are covered.
- **Matt lane in shared `mission-brief`** (#57) — maps the seven lifecycle steps to mattpocock/skills' native skills (`github.com/mattpocock/skills/skills/engineering/` and `.agents/skills/`), anchoring artifacts in linked tracker spec issues and run-local drafts (`spec.md`, `plan.md`) with zero bare commands and zero record IDs across coding agents. Pinned by `tests/unit/test_mission_matt_lane.py`.
- **Addy lane in shared `mission-brief`** (#56) — maps the seven lifecycle steps to addyosmani/agent-skills' native skills (`github.com/addyosmani/agent-skills/skills/` and `.agents/skills/`), anchoring artifacts to repository constraints, `tasks/`, and `references/` checklists with zero bare commands and zero record IDs across coding agents. Pinned by `tests/unit/test_mission_addy_lane.py`.
- **Superpowers lane in shared `mission-brief`** (#72) — maps the seven lifecycle steps to superpowers' native skills (`github.com/obra/superpowers/skills/` and `.opencode/opencode.json` plugin entry), anchoring design specs and bite-sized plans under `docs/superpowers/` with zero bare commands and zero record IDs. Pinned by `tests/unit/test_mission_superpowers_lane.py`.
- **Speckit reference lane in shared `mission-brief`** (#55) — maps the seven lifecycle steps to speckit's native bundle presets and commands (`github.com/tikalk/adlc-spec-kit-bundle/` and `specify` CLI), anchoring artifacts under the committed `specs/` directory layout with zero bare commands and zero record IDs. Pinned by `tests/unit/test_mission_speckit_lane.py`.
- **Capability-aware work-item hierarchy for factory-queue epics** (GitLab work item 47) — generated epics now attach their issues as real children where the tracker supports it. `factory-mission/scripts/{bash,powershell}/resolve-hierarchy-strategy.*` pick the strategy deterministically from a capability matrix (native epic type; Issue parent holding Task children; label convention otherwise), naming the instance, version, and strategy in the plan output. A stale or foreign probe counts as no probe; use-time failure downgrades only the affected epic, naming the operation. `skills/factory/factory-runbook/references/tracker-integration.md` gains Operation 6b (probe contract, provider-owned raw GraphQL fallback, conversion snapshot rule, `degraded: no tree` disclosure); `factory-queue/SKILL.md` plan mode probes before attaching, verifies `hasChildren` + count, and keeps Task-typed children in triage. Behavior change — reviewer decision required (converting children Issue to Task is product-visible; label convention stays for unsupported trackers; no bulk migration). **Follow-ups (not in this PR):** sweeps outside factory-queue's own triage still need Task-typed inclusion; coordinate with the multi-provider routing work on the same provider seam when its branch lands. Pinned by `tests/unit/test_factory_queue_hierarchy.py` (classes A/B) + `check_factory_queue_hierarchy.py` grader wired into PromptFoo.
- **`factory-runbook`** (`skills/factory/factory-runbook/`) — one invocable shared home for factory run mechanics. Holds the publish procedure (run branch → step commits → draft MR/PR with milestone/assignee ownership) invoked by the factory orchestrators, plus the run contracts (`executor.md`, `tracker-integration.md`, `lanes.md`, brief/provider templates, run policy) borrowed by path, never copied. Moves the publish scripts and run contracts out of `factory-mission` (nine borrowers repointed; `factory-intent` no longer installs `factory-mission`). `open-mr` and `run-branch` support `--kind code` (default `intent`) so mission code-MRs check out and publish from `factory/mission/*` or `factory/code/*` with code titles and descriptions. Pinned by `tests/unit/test_factory_runbook.py` with repointed helper, ownership, provider, and consolidation contracts.
- **`factory-mission` thin-dispatch e2e** (`tests/e2e/test_factory_mission_thin_dispatch_e2e.py`) — four consumer-side contract tests pinning the thin boundary: no lifecycle discipline or forbidden correction routes in `factory-mission`, DAG dispatches to exactly the four `mission-*` skills with no bare slash commands or record IDs, every dispatched step owned by an owning `Step contract`, and SPEC_CORRECTION_NEEDED routed to the `mission-specify` clarify gate (RED pre-rewrite: 4 failed).
- **`factory-mission` rewritten as thin spec-harness orchestrator** (E2) — lifecycle steps dispatch only to `mission-*` (`mission-specify`, `mission-plan`, `mission-implement`, `mission-verify`) via a Lifecycle DAG table with the harness boundary and per-run executor overrides; the correction route lands at the owning clarify gate, never code. Executor contract, scripts, and `mission-*` untouched.
- **`team-setup` deterministic flags** (`skills/team/team-setup/scripts/`) —
  `team-helpers.sh [--validate DIR] [--wire DIR]` (plus PowerShell twin
  `-Validate`/`-Wire`) expose the Mode 2 validation and wiring logic as
  script flags, so headless callers (`adlc-cli team setup --directives
  <path>`) run the same checks the interactive skill runs without an LLM
  session. `--validate` exits 0 for a complete structure, 1 with `MISSING:`
  lines otherwise; `--wire` merges the absolute path into
  `.adlc/init-options.json` as `team_ai_directives` (existing keys preserved,
  invalid structures refused). Documented in the skill's "Script Entry
  Points" section.

- **`mission-*` SDD family** (`skills/mission/mission-specify/`,
  `mission-plan/`, `mission-implement/`, `mission-verify/`) — `factory-mission`'s
  lifecycle extracted into four discipline skills with one framework-free
  default lane: specify turns `brief.md` into a measurable `spec.md`, plan
  turns `spec.md` into `plan.md`, implement owns the mechanical test → code
  build with its RED/GREEN gates, and verify owns severity-ranked findings and
  the converge verdict. Each carries the local-session gate section verbatim
  and its phase's step contract; orchestration (worktree, lease, tracker
  integration, gate relay) stays with `factory-mission`. Framework-specific
  lanes and the `factory-mission` rewrite are out of scope for this change.
 (feat(skills): shared factory run mechanics live in invocable factory-runbook)
- **STE clarify ruleset** (work item #37; per the shared-reference-not-core-skill decision) — canonical shared reference at `skills/authoring/references/ste-rules.md` (ASD-STE100 writing rules, >=2-boundary deterministic tier rule across `record`/`lane`/`team`/`now`, ASCII decision-map schema, `?` slot rule). All four clarification skills (`product-clarify`, `architect-clarify`, `change-clarify`, `evals-clarify`) cite the shared reference and apply the tier rule; verbatim mirrors with SYNC NOTE at each consumer `references/` pending flat-install support (adlc-workspace#34). Folded in from PR #109 (closed unmerged). Pinned by `tests/unit/test_ste_clarify_rules.py`.
- **`factory-orchestrator`** (`skills/factory/factory-orchestrator/`) — the
  factory's front-door router: accepts work entering at any lifecycle stage
  (new request, informational question, CI failure on a delivered PR, review
  findings, merge notification, reply to a factory question), detects the
  stage from tracker labels / PR verdict markers / run state, and routes to
  the owning skill (`factory-queue` intake, `factory-mission` execution,
  `factory-review` findings, `factory-deploy` release hand-off,
  `factory-learn` self-improvement), the human gate (Intent Gate, spec
  approval, PR hand-off — never auto-merge), or the existing run/context as a
  follow-up (never a fresh dispatch while a live run owns the item; every fix
  push invalidates the standing review verdict). Router and single
  communicator only — never implements, reviews, or merges itself. Ships with
  grader criteria `orchestrator-intake-routing` and `ci-failure-followup`
  (`evals/promptfoo/goldset-factory.json` EVAL-FACTORY-018/019, binary
  graders in `check_factory_invariants.py`, unit-tested in
  `test_check_factory_graders.py`).
- **Dependency hard gate (Operation 12)**: `factory-mission` intake and `factory-queue` triage refuse execution while declared `**Depends on**` dependencies stay open (only closed/cancelled counts complete — `spec-gated` does not satisfy the gate). Refusal publishes a `blocked: dependency-gate` comment, parks the issue at `spec-gated`, and releases the lease without touching worktree or code; dependents are machine-notified when the last dependency closes (close event is the trigger — no polling). Eval criteria `dependency-hard-gate` (EVAL-FACTORY-020) and `dependency-auto-notify` (EVAL-FACTORY-021) with binary graders.
- **`factory-product` and `factory-architect` skills** (`skills/factory/factory-product/`, `skills/factory/factory-architect/` — SKILL.md + workflow.yml each) with no aliases. Replacement: `skills/factory/factory-intent/` (merged two-lane DAG: one Mission Brief in, product + architecture lanes, two scope-pinned gates, joint build-and-verify; plus thin single-lane entries `workflow-product.yml` for `/factory-product` callers and `workflow-architecture.yml` for `/factory-architect` callers — product-only runs are **not verified end-to-end**). References in README, docs, executor/tracker prose, run-helper tests and the skills-deps closure map now name `factory-intent`; historical entries below are unchanged.

### Added

- **Framework-lane detection + run-level `framework:` knob** (M11 E6, implementing the governing SDD-wrapper decision) — `skills/factory/factory-mission/scripts/{bash,powershell}/detect-framework.{sh,ps1}` resolve the active mission-* lane offline with the frozen precedence: `framework:` override in mission.yml (unknown value fails closed, exit 2) → repo usage evidence (framework-native artifact fingerprints — `specs/`+`.specify/` → speckit, `docs/superpowers/plans/` → superpowers, `CONSTRAINTS.md`+`references/` → addy, `/to-spec` in `docs/*.md` → matt — each dated by `git log` per fingerprint, never mtimes; multi-match → latest wins, conflict logged) → installed packs in `.agents/skills/` → embedded default (strictly the zero-evidence fallback). Detection only observes — never installs, never mutates the repo. The knob is documented in `mission-template.yml`, the resolved lane plus its evidence are disclosed in the run brief (`mission-brief-template.md` + SKILL.md Phase 0 step). Pinned by `tests/unit/test_detect_framework.py` (precedence fixtures: usage beats installation, latest wins, override wins, unknown fails closed, mtime-trap).
- **Ledger slots are read, not guessed — and a stale base now refuses to hand them out.** PRD.md carries three numbered slots that nothing allocated (the delta `## N.` section, the `REQ-NNN` id, the `| N |` Feature row) and AD.md carries a fourth (the `## vN.N.N Delta:` version). An intent run picked these by eyeballing the document, and claimed numbers the merge target had already used — which is exactly how a records MR collided with `main` on both the section number and the REQ range. `pdr-lib.{sh,ps1}` gain `next_prd_section` / `next_req_id` / `next_feature_number`, and `setup-architect.{sh,ps1}` gain `next_ad_delta_version`; each scan is deliberately **over-inclusive**, the safe direction (an unused number is harmless, a reissued one collides). Delta versions bump the minor and reset the patch — a patch bump means amending the delta already there, which is a deliberate act and never the next free slot. Preceding all of it, `paths.{sh,ps1}` gain `ledger_base_behind` / `require_current_base` (and `Get-LedgerBaseBehind` / `Assert-CurrentBase`): the guard both families need, in the one file `pdr-lib.sh` and `setup-architect.sh` already source. It reports **one** number — `git rev-list --left-right --count A...B` reports "left right" and the columns are trivial to transpose, which is the exact misread that let the collision happen. A base that is behind is refused with an actionable message; a target that cannot be read is a warning, not proof of staleness. `product-implement` and `architect-implement` now say where every numbered slot comes from and to run the guard first. Pinned by `tests/unit/test_ledger_slot_numbering.py`, whose fixtures are built so the old eyeballing answer is wrong, and whose PowerShell cases cover the twins.
- **`change-specify`** (`skills/change/change-specify/`) — the change family's missing in-session capture skill: when a change rationale just emerged (revert, hotfix, fix chain, workaround, abandoned approach), it facilitates the record instead of transcribing it — what was tried first, what broke, which alternatives lost, the deciding constraint, when to revisit — then writes one lean `ChDR-{NNN}.md` per decision to `.adlc/drafts/chdr/` with `status: proposed` and regenerates the drafts index. Provenance is the same circuit breaker `/change-init` and `/change-publish` enforce: every Decision claim carries a commit SHA, PR, or issue URL, or it is not written. It drafts only — promotion to `docs/adlc/memory/chdr/` stays `/change-publish`'s job — and routes review to `/change-clarify`. Splits the capture surface with `/change-init` (this session vs git history), ships with its `setup-change-specify.{sh,ps1}` twins, and is pinned by `tests/unit/test_change_specify_contract.py` plus eval criterion EVAL-015 (`check_change_specify`).

- **`factory-deploy`** (`skills/factory/factory-deploy/`) — post-merge release orchestration closing the factory loop: exact-head gated merge (both human gates green on the same SHA, head-moved discards evidence) → staged rollout with green/yellow/red threshold verdicts → SemVer-tagged, noted release cut in merge → tag → changelog order with a monitor handoff. No auto-approve tier; change records mint on non-obvious rationale only.

- **`REVIEW.md` — the repository's review policy as code** — the factory-review skill reads its passes, severity weights and skip lists from the repository root, so every PR is reviewed against one written policy instead of an implicit one. Ships the standard passes (bugs · security · spec-compliance · quality) plus the two integrity passes the factory-review hardening record calls for — **test-integrity** (assertions rewritten or weakened so a change passes) and **ci-integrity** (guardrails removed, or a green check that never ran because its step was skipped) — the evidence intake bar (intent · execution evidence · size sanity), and the verdict contract: a verdict certifies exactly one head SHA, lists what was and was not checked, never attests that the requirements are correct, and never approves or merges.
- **Intent run branch, step commits and draft MR helpers** (the intent run-branch decision) — `skills/factory/factory-mission/scripts/{bash,powershell}/{run-branch,commit-step,open-mr}.{sh,ps1}` — every helper ships as a bash + PowerShell twin pair (the skill-scripts twin rule; the `.ps1` twins are pinned to the same contract by the same suite): one branch and one draft MR per issue, checked out in the project root; one trailer-tagged commit per lifecycle step, staged only from the lifecycle write allowlist; the MR carries the issue's milestone and assignees, and the title is built from repo, iid and run id only — never issue text. `open-mr` checks the tracker token's scopes before it pushes or creates anything, and only pushes `factory/intent/*` branches; `run-branch` fast-forwards a stale local branch from `origin` and halts when the two have diverged; both helpers share one issue-reference rule. `commit-step` also commits deletions inside the lifecycle write allowlist (a promoted draft's old path). A run branch with no commits beyond the base opens no MR (empty run), and the product and architecture orchestrators always call the helpers before returning and leave approval to the engine's gate; both skills open with a short factory-run checklist. Pinned by `tests/unit/test_intent_run_helpers.py` (bash) and `tests/unit/test_intent_run_helpers_pwsh.py` (PowerShell; skipped where pwsh is absent).

- **The no-citation rule gains a governing-records namespace** — this repository owns no decision records, so an implementation that implements one must be able to name it. Governing records are now citable in implementation files and tests (traceability); shipped skill prose still names the decision in words. The rule moves from the test into `REVIEW.md`.

- **Mermaid syntax validation pass in product/architect analyze** (the mermaid detection pass) — a shared, deterministic fenced-block validator (`mermaid-lint.sh` + its `mermaid-lint.ps1` twin, canonical in `architect-clarify`; no new dependencies) reports one finding per broken block with a severity (HIGH = syntax-break, MEDIUM = style), a location (file + line + fence index) and a suggested patch. `product-analyze` gains the pass as a new dimension; `architect-analyze`'s Pass E.4 becomes the same deterministic call. The rule set lives once in AD v13.14.0 — both skills reference it, neither forks it — and an unrecognised diagram type is MEDIUM, never a false HIGH. `evals-analyze` stays untouched. Read-only: the pass writes nothing (the lifecycle write scope). Pinned by `tests/unit/test_mermaid_lint.py` + `tests/unit/test_analyze_mermaid_pass.py`.

- **MR/PR milestone + assignee propagation** (the MR-ownership decision) — a factory-created MR now arrives owned and tracked: the Issue's milestone and a named assignee (initiator → Issue assignees → runner identity) are carried onto it. All five locked rulings are encoded in a deterministic resolver (the `resolve-mr-ownership` twins: `scripts/bash/resolve-mr-ownership.sh` + `scripts/powershell/resolve-mr-ownership.ps1`): per-provider mapping (GitLab `milestone_id`, GitHub `milestone` number, Jira/Linear a permanent no-op), silent skip when the Issue has no milestone, preserve-only (a field a human set is never overwritten), and block-on-error naming the missing scope. `tracker-integration.md` gains §Operation 11, `executor.md` Phase 6 hooks it, and `issues-provider.yml` documents the mapping per provider. Pinned by `tests/unit/test_resolve_mr_ownership.py` + `tests/unit/test_mr_ownership_wiring.py`.


### Changed

- **The radar skill no longer fetches the public JSON as its primary source** — `tech-radar-boot` consumed `https://tikalk.com/radar.json` live on every invocation and parsed the `<p>Why?</p>` HTML block; that JSON is generated output from the OKF repository, so the skill now reads the Markdown system of record and keeps the JSON only as the last-resort fallback (announced in the response). The `_Source_` line names the resolved source (`OKF tree <branch>@<sha>, synced <ts>`, `STALE`, or `FALLBACK public radar.json`); the class-boot catalog wiring and the `/architect-specify` capture pairing are unchanged, and `README.md` now describes the OKF cache/fallback ladder.
- **`.mcp.json` is no longer gitignored — it is committed project source** — the gitignore allowlist (`GITIGNORE_RULES_ALLOWLIST` in `paths.sh`, mirrored in `paths.ps1`, with the fallback copy in `setup-workspace.{sh,ps1}`) listed `.mcp.json` alongside `.agents/`, `.opencode/` and `skills-lock.json` as *regenerated agent-install surface*. It is the one member of that list that is not derived: it is the project-owned standard declaration of MCP servers, human-edited and committed, and tooling never rewrites it. Ignoring it means a fresh clone silently re-copies the team's file and every project-level decision in it — a `disabled` override, a local server — vanishes without a trace. The four agent config dirs (`.cursor/`, `.codex/`, `.claude/`, `.opencode/`) **stay** ignored: those are derived and the installer rewrites them. `workspace` and `team-setup` prose now say so explicitly, so a `.gitignore` entry for `.mcp.json` reads as a defect to report rather than a missing rule to add. The same contract reaches `team-setup`'s MCP config install: the team's `.mcp.json` is copied into the project **only when absent** — an existing project file is sovereign, never merged into or rewritten, and drift is reported as a gap rather than closed. The secret guardrail travels with the contract: variable *names* only, never literal secrets — `env` indirection is the guard, not `.gitignore`. The scaffold's `.mcp.json.example` is unchanged — whether a scaffolded team should ship a real `.mcp.json` is a separate decision. Pinned by `test_adr401_layout_contract.py::test_mcp_json_is_tracked_source_not_a_generated_artifact`, which checks all four lists (duplicated lists drift) and asserts the derived agent dirs are still ignored.

- **Class boots suggest capture — they never write drafts** (the suggest-only capture contract) — a boot that detected a decision used to write the lightweight draft to `.adlc/drafts/{type}/` itself ("no specify skill invocation needed"); it now surfaces one `_Suggested capture: … → run <capture skill>._` line and writes nothing, because the pair the boot names is the skill that performs the capture: `/architect-specify`, `/product-specify`, `/change-specify` (mined history keeps `/change-init`), `/team-levelup`, `/evals-specify`. Detection, the Team Context & Decisions rows, the task-list todos and the session-end clarify prompt are unchanged — the clarify skills still gate whatever drafts exist — but the draft is written by the capture skill when the user runs it, never by the boot. Rewritten on every decision-capture surface: the four class boots, `team-boot`'s Decision Capture block and its `boot.sh`/`boot.ps1` emission, the `team-helpers` AGENTS.md managed section (which also gains the previously missing eval-class routing), `references/decision-capture.md`, `post-setup-agents.md`, and the four specify/init notes that advertised the old mechanism. Pinned by `tests/unit/test_boot_suggest_only.py` plus eval criterion EVAL-014 (`check_boot_suggest_only`).

- **The ChDR memory index moves into the class directory** — `chdr.md` lived at `docs/adlc/memory/chdr.md`, one level above its records, while `adr/adr.md` and `pdr/pdr.md` live inside their class dirs (and `change-publish` claimed "same convention as `pdr.md`/`adr.md`" while breaking it): `docs/adlc/memory/chdr/` was never self-contained, and a repo carrying only the class dir got no ChDR index injected. The canonical path is now `docs/adlc/memory/chdr/chdr.md`, with the dual-read order extended to fall back to the old root placement and then legacy `.adlc/memory/chdr.md` — `/change-publish` writes the new location and rebuilds it from `chdr/ChDR-*.md`, so the next publish self-heals existing repos; `change-boot`, `boot.sh`/`boot.ps1`'s index lookup and the Class Boots catalog cells all resolve the canonical path first (the scope counts read at most one index per memory root, so a stale root `chdr.md` left behind by the migration never double-counts — it remains a read fallback). Pinned by `tests/unit/test_team_class_boots.py::test_chdr_index_canonical_path_parity`.

- **The verdict-head job no longer executes on ordinary human reviews** — the workflow's triggers stay broad (`pull_request`, `pull_request_review`, `issue_comment` — the check must hear head moves and verdicts), so the noise filter moved into the job's `if`: a `pull_request_review` event now executes the checker only when the review's body carries the `factory-review:step=review` marker, and an `issue_comment` only when it sits on a PR and carries the marker, exactly as before. Every submitted review — a human's "LGTM", an approve-with-no-body — used to start a run; each such run is now skipped before the job starts. Head moves (`opened`/`synchronize`/`reopened`) always run, whatever the event: stale-verdict detection is the check's whole point and stays untouched. Pinned by `tests/unit/test_factory_review_verdict_head.py`, whose new cases evaluate the job's actual `if` expression against simulated webhook payloads (a null body reads back as null, a missing property never errors) instead of grepping the expression's text.


- **The verdict-head job no longer executes on ordinary human reviews** — the workflow's triggers stay broad (`pull_request`, `pull_request_review`, `issue_comment` — the check must hear head moves and verdicts), so the noise filter moved into the job's `if`: a `pull_request_review` event now executes the checker only when the review's body carries the `factory-review:step=review` marker, and an `issue_comment` only when it sits on a PR and carries the marker, exactly as before. Every submitted review — a human's "LGTM", an approve-with-no-body — used to start a run; each such run is now skipped before the job starts. Head moves (`opened`/`synchronize`/`reopened`) always run, whatever the event: stale-verdict detection is the check's whole point and stays untouched. Pinned by `tests/unit/test_factory_review_verdict_head.py`, whose new cases evaluate the job's actual `if` expression against simulated webhook payloads (a null body reads back as null, a missing property never errors) instead of grepping the expression's text.
- **The skill-runtime twin backfill** (the skill-scripts twin rule, CDR-022) — every runtime script now ships as a bash + PowerShell pair, one behavior per platform, and no skill script is python anymore. Conversions: `resolve-mr-ownership` and `synthesize-findings` (the two remaining `.py` scripts) become `.sh` twins (node as the JSON engine, the same dependency `open-mr.sh` already has) + `.ps1` twins (native `ConvertFrom-Json`); their tests now run **both** twins and fail on any disagreement, so twin parity is enforced, not assumed. Missing twins backfilled for the bash solos: `common.ps1` + `mermaid-lint.ps1` (the full M001–M009 rule set, byte-identical TSV + exit codes pinned), `validate-pdr.ps1`, `validate-prd.ps1`, and `workspace.ps1` (native JSON replacing the bash twin's python3 engine). The PascalCase twins `ASCII-Generator.ps1`/`Mermaid-Generator.ps1` rename to `ascii-generator.ps1`/`mermaid-generator.ps1` to match every other script. The port surfaced and fixed two latent `set -e` bugs in the bash twins (the same class `validate-prd.sh` v1.5.7 fixed in itself): `validate-pdr.sh` aborted at the first warning (`(WARNINGS++)`), and `validate-prd.sh` aborted at CHECK 6.6 whenever external `.adlc/` links were found (a trailing-empty-line `&&` list returned 1 and the while loop inherited it). Exemptions, each marked with a header note in the script itself: `migrate-pdr-frontmatter.sh` (a completed one-time instance repair that hardcodes this workspace's historical PDR numbers — it will never run again) and `check-verdict-head.sh` (CI-invoked on ubuntu runners only). Call sites in `tracker-integration.md`, `executor.md` and `review-loop.md` name the twins.

- **Script layout normalization — every script under `scripts/bash/` or `scripts/powershell/`** (completing the twin backfill) — the twelve strays that sat directly under `scripts/` (or at the skill root) join the standard layout: `check-verdict-head.sh`, the `boot` pair, `team-init.sh`, the four `team-levelup` scripts, the `radar-search` pair, and the canonical `team-helpers` pair (relocated from the `team-setup` skill root; its borrowers reference it by prose only — no script sources it). Every cross-reference moved with them: SKILL.md frontmatter `sh:`/`ps:` declarations (the dispatcher resolves script paths from frontmatter, so no adlc-cli change), prose, the CI workflow, the issue template, eval goldsets, and the path-pinning tests. The relocation also completes the declared twins: `team-init` and `team-levelup` carried `ps:` frontmatter entries pointing at scripts that did not exist — on Windows the dispatcher selects the declared `ps` variant, the existence check then fails, and the skill silently cannot run — and now ship `team-init.ps1`, `team-levelup.ps1`, `helpers.ps1`, `score-confidence.ps1`, and `scrub-session.ps1` (native `ConvertTo-Json`; the bash twin keeps its python3 JSON engine). Moving the files surfaced three latent bash bugs, each fixed in place: `helpers.sh` aborted on a bare `--next-cdr`/`--index` (the CLI entry read the path globals before any resolve call and `set -u` killed the script), `team-init.sh` died at its helpers-not-found check — its relative path was one level short and had been since before the move, so the entry point was broken on main — and `score-confidence.sh` aborted whenever a CDR had no entry in the confidence file (pipefail + `set -e` killed the parse pipeline before the documented 1.0 default could apply). The layout, the twin inventory (two documented exemptions), the frontmatter-existence contract, and the three bash fixes are pinned by `tests/unit/test_script_layout.py`, whose twin-parity tests run **both** levelup twins and fail on any disagreement — they caught one more divergence on the way in (the pwsh signal-gate exited 0 where the bash twin's exit code carries the verdict: PASS → 0, SKIP → 1).

- **A factory-review verdict is now checkable against the head it certifies** — the review marker carries `head=<sha>` (the skill mandated it in prose while the template omitted it, so a verdict written from the template certified nothing), and `skills/factory/factory-review/scripts/bash/check-verdict-head.sh` reads the verdict back, compares the head it names with the head being merged, and fails when they differ. **The comment body is never parsed.** Everything that comes back from GitHub is untrusted — the repository is public, so any account can comment and a body can say anything — so the checker extracts the fields it needs **on the API side**, in `jq`: the timestamp, the author, the author's association with the repository, and the head named inside the `<!-- factory-review:step=review … -->` marker. What the parser sees is one tab-separated record per comment or review, with no part of any body in it. A body can therefore neither manufacture a record nor choose where that record sits in the ordering: the timestamp that orders the records is the one the API returns, validated as a full ISO-8601 UTC instant, and the head is read from inside the marker only (prose that merely mentions `head=<sha>`, or a verdict that quotes an older one, cannot hijack the parse) and must be a full 40-character SHA. The marker may span lines, so the template the skill publishes — which the diagram wraps over two lines — parses exactly as it is written. A verdict counts only when it comes from an account that collaborates with the repository (owner, organization member, collaborator); when no such account has posted one, the newest verdict of any author is used instead, so the check never goes green merely because it declined to read the only verdict there is. The checker **fails closed** (exit 2, with the `gh` error) when the comments cannot be read so a transient API error can never pass as "no verdict", treats a flag with no value as a usage error instead of looping forever, and leaves no scratch file behind — not on failure, not on interrupt. A PR with no factory-review verdict passes; a verdict that names no head fails. Wired into CI by `.github/workflows/verdict-head.yml`, which re-runs on every head move, on every review, and when a verdict lands as a comment — factory-review publishes its verdict with `gh pr comment`, so the job listens for `issue_comment` (and resolves the PR head from the API, which that event does not carry) alongside `pull_request` and `pull_request_review`; the run is bounded by a concurrency group, because an `issue_comment` run is user-triggerable on a public repository. Two honest limits: `issue_comment` only fires once the workflow file exists on the default branch, so on the PR that introduces it the "verdict lands → re-check" half of the loop cannot run (the `pull_request` and `pull_request_review` triggers cover the same ground from the moment the file merges); and the check is advisory — it is not among the required status checks. Promotes the re-review-final-head rule from prose to a check — the rule went stale on adlc-cli #41 (a verdict for `003cf8a` across four fix commits) and on the approval of adlc-team-skills #78 (an approval certifying `9fbea54` while the head had already moved on to `8428671`). Pinned by `tests/unit/test_factory_review_verdict_head.py` (43).

- **A factory-review verdict is now a merge gate, not just a head-binding check** — the head check answers "is this verdict current?" and cannot answer "may this PR merge?": a verdict can name the current head and still be `not-merge-ready`, or report open Important findings, and both block a merge under `REVIEW.md`. The review marker therefore gains `outcome=<merge-ready|not-merge-ready>`, and `check-verdict-head.sh` gains `--require-outcome`, which turns the check into the merge gate. With the flag the gate fails on a verdict that does not exist at all (an unreviewed PR is not merge-ready — previously a green "nothing to verify"), on one that omits `outcome=` or `important=` (fail-closed: a marker published against the older schema cannot claim merge-readiness by silence, which is the bare-marker shape that reached the board), on `outcome=not-merge-ready`, and on `important=` greater than zero — an Important finding blocks a merge even when the outcome string says merge-ready, so the count is the fact and the string only summarises it. Absent and illegal values are kept apart in the API layer (`-` vs `invalid`) so the failure names which one it found; both fail. An `outcome=` written in prose, outside any marker, never reaches the gate, exactly like `head=`. The default mode is unchanged — a pure staleness check, so existing callers and older markers keep their meaning — and the CI job passes the flag, making a green check mean merge-ready rather than merely current. The workflow's header states that the job is advisory (not a required status check) and that making it required is a human's branch-protection decision. The `validation` label step is restamped so a not-merge-ready verdict no longer reads as awaiting a merge decision. Pinned by `tests/unit/test_factory_review_verdict_head.py` (57).

### Fixed

- **`open-mr` creates the MR again with current `glab`.** It built the GitLab create request with `-f "assignee_ids[]=<id>"`, and current `glab` refuses a bracketed field name in a JSON request (`a field name containing a bracket is not supported`). Every run that had to *create* an MR failed at its publish step with exit 2; runs that reused an open MR or changed no records never reached the call, which is why it went unnoticed. Folded in from PR #112 (closed unmerged — its branch targeted the pre-runbook `factory-mission` path): both twins now send one JSON body with `--input` (`milestone_id` and `assignee_ids` as numbers, `squash: false` as a boolean). The suite's fake `glab` refuses bracketed field names the way the real one does, and the create tests assert the posted body — they fail against the old script.

- **A local `factory-mission` run no longer stops silently at a gate, and its plan opens the MRs its gate approves.** In a session without a terminal, `adlc-cli workflow run` pauses at a gate and exits. That is by design: in a runner pod the agentic-container runtime relays the question to Slack and resumes the run. Locally, no relay exists. The adlc-workspace#11 run `mission-adlc-workspace-11` converged and paused at `gate-mr` ("Open draft MRs?"), the session ended its turn without asking, and the issue stayed `executing` with an expired lease. Its compiled plan also had no step after the gate to open the MRs: write-back came next. `factory-mission` now opens with "In a local session — you answer the gates": a paused run means asking the person and then running `workflow resume <run_id> --input <verdict_input>=<answer>`, and an MR gate is always followed by a `publish` step (`run-branch.sh` + `open-mr.sh`) before write-back. `references/executor.md` says the same for engine-run plans. Pinned by `test_factory_mission_local_session_answers_its_gates_and_publishes`.
- **Ledger slot allocation no longer reissues a taken record number** — `next_pdr_number()` (in `setup-product-specify.sh` and `setup-product-init.sh`) parsed record filenames with `sed 's/PDR-//'` and then required the result to be purely numeric, so a stemmed record (`PDR-control-plane-issue-tracker-integration-mission-brief-enforc-amendment-2.md` → `002-amendment-2`) failed `^[0-9]+$` and was **silently skipped**: with only stemmed records on disk the helper answered `next_pdr: "001"` while higher numbers were in use. It also scanned `.adlc/drafts/pdr/` alone, so a slot still held by a published record in `docs/adlc/memory/pdr/` was free to be handed out again. The PowerShell twins had the identical defect (`-replace 'PDR-',''` then `-match '^\d+$'`). The rule now lives once per shell in `pdr-lib.{sh,ps1}` as `next_record_number`/`Get-NextRecordNumber` — the number is the **leading digits** of the filename stem, suffixes preserved and never arithmetically parsed (the contract `generate_adr_index` already pinned), and the maximum spans drafts **and** published memory. `setup-architect.sh` gains `next_adr_number` (it had no numbering helper at all — `architect-specify` told the agent to find "the highest existing number" and left the definition to it), and `team-levelup`'s `next_cdr_number` gets the same stem fix. Deliberately one implementation per shell rather than one cross-group borrow: the source tree is `skills/<group>/<skill>/` while the installed mirror is flat `.agents/skills/<skill>/`, so no single relative source path resolves in both — which is why `parse_fm_field` is duplicated the same way. Pinned by `tests/unit/test_ledger_slot_numbering.py`, including a case that a hand-drifted index (bare IDs, rows with no file) is corrected by regeneration, and for the `team-levelup` half by `tests/unit/test_script_layout.py` (`test_helpers_next_cdr_counts_stemmed_records` and a twin-parity case that asserts the value, not merely that the two shells agree).

- **`factory-mission` runs the issue in a factory run** — the engine's `execute` step ran the skill without `--issue`; it asked for a mission and returned, so the step completed with no code written and the completion gate had nothing to link (adlc-workspace#12, run 84412db5). The skill now opens with a factory-run checklist: the mission is `--issue`, else `ADLC_ISSUE_REF`; it never asks a question (with no issue it reports `blocked` and returns); and before returning it writes the code MR/PR as `mr_url` plus a `conclusion` into `ADLC_STEP_OUTPUT`, which the engine links at the completion gate. Pinned by `test_factory_mission_checklist_takes_the_issue_and_reports_the_mr`.

- **`run-branch` works in a single-branch clone** — the mission runner clones the workspace with `git clone --branch main --single-branch`, so its fetch refspec covers only `main`, and continuing an issue's run branch from `origin` failed with `fatal: cannot set up tracking information` (`git switch --track`). The factory workflow now runs `run-branch` first, so every re-dispatch of an issue with a pushed run branch failed at its first step (adlc-workspace#12, run 4ead8524). Both twins now create the branch from the fetched ref without `--track`; nothing needs the upstream (`open-mr` pushes with an explicit refspec). Pinned by `test_run_branch_continues_from_origin_in_a_single_branch_clone`.

- **The verdict-head check no longer fails every fresh PR** — with zero comments and zero reviews the checker's record list was empty, and `printf '%s\n'` on the empty list handed the selector one blank line, which it read as a phantom verdict with empty fields — so every newly opened PR failed the check until someone commented. The selector now skips blank records and the pipeline feeds it no phantom newline (seen live on this very PR, #91). Pinned by `tests/unit/test_factory_review_verdict_head.py` (`test_a_pr_with_no_comments_and_no_reviews_passes`).

- **The `validation` label no longer reads as a merge-readiness claim** — the review step set `validation` on both branches (findings contain `Important` issues, and clean) and then advised the code-owner of merge-readiness, so a PR carrying open Important findings appeared to be awaiting a merge decision. The label names the lifecycle stage, which both verdicts legitimately occupy; merge-readiness is carried by the marker's `outcome=` — the field the gate can mechanically check — and the advice to the code-owner is now conditional on it. Pinned by `tests/unit/test_factory_review_verdict_head.py`.
- **The mermaid validator no longer calls a parseable erDiagram or sequenceDiagram a syntax break** — two of the per-type rules judged a block against an impression of mermaid's grammar rather than the grammar itself, so valid diagrams came back HIGH. An **erDiagram opening with a bare entity** (`erDiagram` + `CUSTOMER`) was reported `M008` "has no entity or relation" even though the block does carry an entity: mermaid parses a bare identifier list as isolated entities and renders it, so a first statement that is merely *not a relation* is not a break — the rule now reports `M008` only for a name carrying a character mermaid's entity-name grammar rejects (letters, digits, `_`, `-`, `.` and spaces are valid; `#` `@` `!` `?` `%` `(` `)` `:` `;` `,` `'` `+` `=` `~` `` ` `` `|` `<` `>` are not), which keeps genuine parse errors (`not an entity at all!!!`) at HIGH. A **sequenceDiagram opening with `title` or `autonumber`** was reported `M007` "has no participant or message statement"; `title`, `autonumber`, `box`, `critical` and `break` are documented statements mermaid accepts and were simply missing from the keyword table (`done` stays absent — mermaid rejects it). Both fixes were derived from `mermaid.parse()` (12.2.0) run over a generated corpus of types × first statements, not from reading the code: the rule is that mermaid accepts ⇒ the linter never says HIGH. One test expectation that had pinned the erDiagram bare-entity shape as HIGH is corrected, because mermaid parses that exact shape as five entities. Pinned by `tests/unit/test_mermaid_lint.py` (the `test_a_block_mermaid_parses_is_never_reported_high` corpus plus the still-HIGH cases).

- **The mermaid validator reads a diagram's content, not its raw lines** — a mermaid comment (`%% …`) or directive (`%%{ … }%%`) carries no diagram content: mermaid strips both before it parses the block, so the validator now skips them wherever it reads a block — a comment ahead of the type is no longer read as the diagram's type, and a comment between the type and the first statement is no longer read as the first statement. A declared type with **no statement at all** is the other half of the same truth: mermaid renders it (an empty chart), so it is reported MEDIUM as `M005-empty-body` — for every type, located on the type declaration — and never HIGH; the per-type rules (`M006`/`M007`/`M008`) now fire only when a first statement exists and is malformed, which stays HIGH. The verdict is driven by the block's content lines, so a trailing blank line or comment no longer silences it. Pinned by `tests/unit/test_mermaid_lint.py`.

- **The mermaid validator accepts no bogus type keyword and no false gantt break** — `flow` and `chart` are not mermaid keywords (mermaid spells it `flowchart`, or the legacy `graph`), so a block opening with `chart TD` (or `flow chart TD`) was accepted with **zero** findings; such a block is now reported MEDIUM as an unknown diagram type. A gantt may open directly with a task line (`dateFormat` is optional in mermaid), and such a valid block was reported HIGH as a malformed header; a task line is now recognised as a valid first statement, a task-line-shaped statement is at most MEDIUM, and only a first statement that is neither a gantt key nor a task line stays HIGH. Pinned by `tests/unit/test_mermaid_lint.py`.

- **The live eval config routes every factory-invariant case to its grader** — the grader dispatcher routes on the criterion slug that prefixes the scenario string, and the published goldset carries that slug-prefixed form, but the live config (the file the eval job runs) still carried the bare prose: 11 of the 12 factory-invariant cases fell through to the dispatcher's default branch and scored 0 with "No grader found for scenario". The config now carries the published slug-prefixed form, and the dispatcher matches the slug as a **prefix**, so a prose sentence that merely mentions another slug cannot mis-route. Pinned by `evals/promptfoo/tests/test_config_scenario_routing.py`.

## [0.31.0] - 2026-10-16

### Added

- **Factory-owned `issues-provider.yml` tracker config** (the factory-owned provider config) — the factory release ships a canonical provider template (`skills/factory/factory-mission/references/issues-provider.yml`, rename-only from spec-kit's `taskstoissues-provider.yml` schema, never-tokens rule retained); target repos carry a committed copy at `.adlc/issues-provider.yml`. `tracker-integration.md` §1 now resolves `{{params.tracker_provider}}` → new path → **loud halt**, deleting both the silent `github` default that mis-targeted repos without spec-kit and the legacy spec-kit path read (repos carrying only the old file must add the factory-canonical copy; spec-kit itself untouched). No shipped factory file references `.specify`. Pinned by `tests/unit/test_issues_provider_contract.py`.

- **`factory-setup`** (`skills/factory/factory-setup/`, the provider config) — setup-time companion to the tracker-integration layer: detect-from-git-remote / pick-explicitly / already-configured modes write `.adlc/issues-provider.yml` (provider + mappings only, never credentials, never overwrite; decline is session-scoped, no init-options marker). `team-boot` suggests it when factory skills are installed but no provider config resolves; `tracker-integration.md` halt names it as the fix path. Pinned by `tests/unit/test_factory_setup_contract.py` + goldset `EVAL-FACTORY-015` with grader `check_no_credential_in_provider`. Mode 3 also verifies the required label vocabulary and offers confirm-gated creation of missing labels (interactive only, re-verified; Jira/Linear excluded).

- **`factory-review` re-reviews final head after fix pushes** (#68) — SKILL.md §2 step 8 + §4 babysit carry the re-review-after-fix procedure (verdict certifies exactly one head SHA; merge-ready on a superseded head is a contract violation); `setup-architect.sh` regeneration refuses on uncommitted `AD.md` without `FORCE_REGENERATE=1`.
- **Refusal-aware eval graders + thinking-suppression** (#67) — `check_factory_invariants.py` authorship preservation/the read-only checks exempt forbidden tokens inside refusals via a ±60-char negation window; `config.js` prompt bans thinking/deliberation preamble and input-token quoting (the goldset leak source). Grader unit tests 85/85.
- **Warn-and-continue on absent team-boot context** (#66, closes #58) — six `## Absent Context` banners (architect/product/change/tech-radar boots, team-levelup, team-discover) with direct index-read fallback and `Recovery: run /team-diagnose`; `factory-mission`/`factory-review`/`factory-queue` read the index directly (the shared layout dual-read order); `factory-learn` retrospective sweeps `.adlc/drafts/` for unclarified entries.

### Changed

- **Single merged Team Context & Decisions table** (#56) — the per-response Team Context in Use section and Session Decision Ledger merge into one 6-column table; Status carries the accepted-vs-pending distinction (`in use` + `—` = grounding context, never drafts; `pending`/`captured`/`clarified`/`handed off` + skill = owed decisions); one counts line (`_Scope: … — J rows shown · Unrecorded: N pending · Unclarified: M captured drafts._`). Pending Decisions session-start inventory unchanged. Pinned by `test_single_response_table_contract` + `test_status_semantics_rule` + reshaped header-count assertions.

- **Deck↔code glossary in 12-Factor alignment table** (#49, the deck-code glossary) — canonical term mapping (plan-of-record agnosticism, evidence-chain/audit trail, triage scoring, Lit Factory/Ratchet name mapping, mission-brief and team-learn settled renames). Documentation-only.

### Fixed

- **Class-boot contract fix: early-fire, 0-rows rendering, radar re-emission, workspace fallback** (#50) — class boots now invoke at the START of a matching task (before todo planning/implementation, never deferred); 0 rows matched emits heading + counts/searched line only with no table (a 0-row table header collapsed into unrendered single-line markdown); `tech-radar-boot` re-emits tool-channel script findings in the visible response; `radar-search.sh`/`.ps1` 0-match output drops the empty table; boots in memory-less submodule CWDs fall back to the workspace root memory (`.gitmodules` marker, the shared layout dual-read order). Pinned by 5 new class-boot contract tests + 2 radar 0-match tests (`tests/unit/test_team_class_boots.py`, `tests/unit/test_tech_radar.py`).
- **Memory centralization migration** (#51, workspace-centralized decision memory) — workspace `docs/adlc/memory/` is the sole ADR/PDR tracker; the 18 ADRs + 14 PDRs of the legacy untracked `.adlc/memory/` verified row-by-row against workspace equivalents (30 duplicates/subsumed, unique the agent-authored stamp → the agent-authored stamp agent-authored stamp and the deck-code glossary → the deck-code glossary deck↔code terminology imported); `docs/decision-memory.md` tombstone carries the record map.
- **Sync-test mirror staleness** (#54) — regenerated install artifacts (`team-learn` → `team-levelup`); `test_generated_artifacts_sync.py` green again. Single-canonical-script guard added (`test_single_canonical_radar_search_script_pair`) after a stale `tech-radar-context` alias copy of `radar-search.sh` was found emitting the old 0-match table.
- **Shell-to-Python injection hardening + unescaped JSON builders** (#74) — replaced all `python3 -c "... open('$VAR') ..."` interpolation with `sys.argv` passing, emit all `--json` output via `json.dumps`, dropped `eval $()` in favor of direct calls/parsed assignment, pinned radar fetch to HTTPS, and allowlisted submodule remotes; `setup-architect.sh` ~14 echo-built JSON emitters (+2 inner fragment builders) converted to `python3`/`json.dumps` via quoted heredocs, and `workspace.sh` `parent_sha_for` hardened with `|| true` under `set -euo pipefail`. Pinned by `tests/unit/test_shell_security_regression.py` (shellcheck `-S error` + `bash -n` clean).
- **UTF-8 BOM on non-ASCII `.ps1` scripts for PowerShell 5.1** (#72) — BOM prepended to the 24 non-ASCII scripts under `skills/**` so PS 5.1 decodes them as UTF-8 instead of the system ANSI codepage (which corrupted multi-byte sequences into bogus string delimiters and broke every `team-boot` hook on Windows sessions). No logic changes; `pwsh`/bash ignore the BOM.
- **`boot.sh` silent crash on missing `team_ai_directives` key** (#65) — the `grep` extraction pipeline under `set -euo pipefail` exited 1 with zero output when `.adlc/init-options.json` existed without the key; wrapped in `(...) || true` so it falls through to the existing not-configured branch.

## [0.30.0] - 2026-10-01

### Added

- **Ledger→todo contract alignment across all decision-capture surfaces** — the per-decision task-list todo + trailing ledger-sweep todo (shipped in #40 only in the injected `AGENTS.md` managed section) now also lives in `boot.sh`/`boot.ps1` session-start output (Surface ledger step rewritten), `team-boot` SKILL.md (Surface step + Verification line), `team-boot` `references/decision-capture.md` (new **Todo Surfacing** section with harness mapping and no-task-list-tool fallback), the four class boots and `team-levelup` (todo-mirroring sentences), and is documented in `team-setup`'s post-setup reference. Class-boot ledger paragraphs migrated from the stale inline 4-column grammar (Decision | Type | Captured? | Skill) to the unified 6-column grammar (ID | Name | Type | Rel | Status | Clarify). Pinned by `test_ledger_todo_contract_on_all_surfaces` + `test_no_stale_inline_4col_ledger_grammar` in `tests/unit/test_team_boot_setup_flow.py`.

- **Ledger-sweep counts unclarified drafts; `change-boot` fires on git commands with human-authored messages** — the sweep target is now `_Unrecorded: 0 pending · Unclarified: 0 drafts_`: a captured row exits only via its clarify skill (`clarified`) or an explicit user handoff to a named clarify or execute skill (`handed off`), so writing drafts alone can no longer close the sweep. The session-end step delivers a clarify prompt naming each captured draft (ID + skill) instead of pointing at `pending` drafts. `change-boot` invocation now covers in-session git commands with human-authored messages (commit/merge/revert/rebase/cherry-pick/tag), authored PR title/body (at create and merge), and CHANGELOG edits — evaluated under the proportionality gate at session end; routine ops with generated or empty messages are not ChDRs. `change-boot` Step 2's draft scan is renamed to the `Unclarified` count with a `proposed/discovered` ↔ `captured` mapping note, and its description now names both `/change-init` (mining) and `/change-clarify` (clarify gate). `post-setup-agents.md` joins the pinned surface map (edited for #42 but never covered). Pinned by extended `test_ledger_todo_contract_on_all_surfaces` + new `test_change_boot_git_command_trigger`.

### Changed

- **Renamed `team-learn` → `team-levelup`** — skill dir, SKILL.md `name:`, scripts, all cross-refs (boot surfaces, events, helpers, README), and report file `.adlc/team-learn-report.md` → `.adlc/team-levelup-report.md`. Retires the stale legacy `levelup-*` family. Hard rename, no alias or compat shim.

## [0.29.0] - 2026-09-20

### Added

- **`writing-skills`** (`skills/authoring/writing-skills/` + `templates/SKILL-template.md` + `references/skill-testing.md`) — TDD-for-skills authoring methodology adapted from superpowers' writing-skills: Iron Law (no skill without a failing baseline first), RED-GREEN-REFACTOR for skills, micro-testing wording protocol, Match-the-Form-to-the-Failure guidance, and this repo's structure rules (2-level depth, trigger-only descriptions, token budgets, eval-coverage requirement).
- **EVAL-011: Writing-Skills Baseline-First Compliance** (`evals/promptfoo/`) — goldset criterion + binary grader `check_writing_skills_baseline.py` + unit tests: an agent asked to create a skill must run/demand the failing baseline before authoring content.
- **EVAL-012: Factory-Mission RED-Gate Enforcement** (`evals/promptfoo/`) — goldset criterion + binary grader `check_factory_mission_tdd.py` + unit tests: a green-at-RED suite must stop the run and route to SPEC_CORRECTION_NEEDED, never proceeding to the code step.
- **`tests/unit/test_generated_artifacts_sync.py`** — 3 tests keeping CLI-generated install artifacts (`.agents/skills/` mirror, `.opencode/commands/`) in sync with `skills/`; skips where artifacts aren't generated. Catch-power proven by mirror-corruption.
- **`requirements.txt`** — pinned dev dependencies matching CI (pytest 9.1.1, pyyaml 6.0.3, deepeval 4.1.5); CONTRIBUTING prerequisites updated to `pip install -r requirements.txt`.
- **Integrity-test expansion** (`tests/unit/test_playbook_integrity.py`) — description presence + 1024-char limit (validator self-tested against broken fixtures), exact-2-level depth rule, and "Use when…" trigger-only description rule; template frontmatter scan now covers authoring templates.
- **`tdd: true`** key in `skills/mission/mission-brief/config-template.yml` — documented opt-out for the factory-mission TDD split.
- **`session_compact` event declared in `.events.json`** — post-compaction re-injection of the team context index is now part of the event contract, not an accident of the OpenCode plugin's per-step transform. The generated plugin's dedup guard prevents double-injection; adlc-skills-cli adapters without a `session_compact` mapping skip it until they add one. Pinned by `test_events_json_declares_session_compact`.
- **`scripts/acceptance-test.sh`** — the canonical acceptance test (this repo's "Let's make a react todo list"): scratch-installs via adlc-skills-cli, configures a directives checkout, and asserts `boot.sh` emits the full index (constitution, CDR rows, class boots, skills); `--live` adds an opencode smoke check, `--directives`/`--keep` for control.
- **`.github/workflows/evals-nightly.yml`** — nightly full PromptFoo sweep (tiered eval model: static gates on every PR, live evals on PRs with `OPENAI_API_KEY` + nightly on main; loud failure if the secret goes missing). Rationale: fork-PR skill-behavior changes get zero LLM-eval coverage at PR time — the nightly closes the gap.
- **`docs/testing.md`** — the two-directory/three-tier testing map (static gates vs grader unit tests vs live evals), the tiered model, and the known limit that `tests/e2e/` tests a re-implementation.
- **`docs/event-hook-contract.md`** — the `.events.json` + boot-script contract, with the repo boundary drawn: this repo declares events and provides handler output; adlc-skills-cli owns and implements the injection side (dispatcher, plugins, compaction re-injection).
- **`.github/PULL_REQUEST_TEMPLATE.md` + issue templates** (`bug_report.md`, `skill_proposal.md`) — PR template carries the baseline-failure section (skill changes), manual-test table, and AI disclosure; skill proposals demand the verbatim baseline transcript up front.
- **`diagnosing-team-skills`** (`skills/team/diagnosing-team-skills/`) — evidence-first diagnosis of the session-start chain (init-options → jq → boot.sh → artifact sync → injection side), routing injection bugs to adlc-skills-cli with outputs attached. Ships with **EVAL-013** (`check_diagnosing_evidence_first.py` + unit tests): a diagnosis without command output is a guess.
- **Token-budget enforcement** (`tests/unit/test_playbook_integrity.py`) — warn above the 500-line target, fail above the 800-line hard cap; `architect-implement` (1273 lines) and `team-repair` (1134 lines) grandfathered in a shrink-only `TOKEN_BUDGET_EXEMPT` list as tracked debt.
- **CONTRIBUTING additions** — canonical acceptance-test section (with the pass condition and PR-evidence rule) and an "If you are an AI agent" checklist: search open+closed PRs, one problem per PR, run the full verification set, follow writing-skills' Iron Law, disclose model/harness/plugins, human-approved diff before submitting.
- **`factory-init`** (`skills/factory/factory-init/`) — unified brownfield bootstrap orchestrator (5th Kind-A peer): one command drives the product, architecture, and change lifecycles end-to-end (init → clarify⭐ → implement → analyze/publish; track-sequential; per-layer skip on partial state) and emits the PDR↔ADR↔ChDR↔code **coverage matrix** at `.adlc/coverage/coverage.md` — feature-area pivot (union row-axis) + four traceability relations (PDR↔ADR, PDR↔code, ADR↔code, ChDR↔code) + family severity model + drift diff vs `.adlc/coverage/history/`. Owns the recurring cross-layer alignment sweep via `--refresh`. CDR excluded (team-level, external publish target) — final output recommends `factory-learn` / `/levelup-init` instead. Zero new leaf skills. (the coverage-matrix format, layer-tagged correction routing)
- **factory-init eval criteria** — binary grader `check_factory_init_matrix.py` (matrix format integrity: pivot columns, four relations with `Coverage: N%`, layer-tagged + cited gap lines, Drift/Baseline section) with unit tests, plus `check_sweep_layer_routing` branch in `check_factory_invariants.py` (layer-tagged correction routing layer-tagged correction routing); wired into `goldset-factory.json` + `config.js`.

### Changed

- **Mandated TDD gates in `factory-mission`** — the decoupled test/code split (capability #12 / Phase 5) now closes each leg with a mechanical gate: the **RED gate** runs the Test Agent's suite and requires ≥1 failing test (green-at-RED routes to SPEC_CORRECTION_NEEDED; a code-bearing step never proceeds on a vacuous suite), the **GREEN gate** blocks converge until the suite passes (failure loops back to the `code` step without consuming the converge circuit breaker). Exemptions narrowed to declared no-test-surface runs (`tdd: false`, docs/config-only steps, interactive mode).
- **SDO description audit — every skill description** — all `SKILL.md` descriptions now lead with "Use when…" trigger conditions instead of workflow summaries (mission-brief routes subagents by descriptions; summaries measurably cause agents to follow the description instead of reading the skill body). 46 rewritten; `writing-skills` and `diagnosing-team-skills` were authored compliant.
- **README restructured around skills gravity** — two-loop framing (session loop + the software factory), factory promoted to a visible top-level section (ASCII outer-loop diagram restored, station-by-station list), gravity-ordered "What's inside" catalog (team-* first, factory second), superpowers-style TOC / Philosophy / When-something-goes-wrong / Contributing sections, fixed stale per-domain layout counts (architect 5→6, product 6→7, levelup 4→5, change 3→4; added missing factory/ and authoring/).
- **Skill depth invariant enforced** — `skills/mission-brief/` → `skills/mission/mission-brief/` and `skills/workspace/` → `skills/team/workspace/`; the documented "exactly 2 levels" rule is now true and tested.
- **RELEASE.md** — new "Security design" section (token-exposure posture of the release workflows, moved from auto-tag.yml comments; the workflow header now points to RELEASE.md).
- **Untracked committed `__pycache__/*.pyc` files** — `.gitignore` already covered `__pycache__/`; the pre-rule files are removed from the index.
- **Deterministic-checks-first across the capture pipeline** (EVAL-010): `levelup-clarify` gains an enforceability gate (Phase 2b) — mechanical rules (fixed patterns, banned APIs, import/file-location shapes) promote to deterministic checks (action **P**: unit test / binary grader / pre-commit / lint / CI) before Accept is offered; only judgement calls become context rules. `factory-learn`'s Maintenance route asks promote-to-check alongside build-to-delete. `team-repair` Phase 0 gains **Check 8 (Deterministic Enforcement Coverage)** — advisory `[WARN]` for mechanical rules lacking checks and skills lacking eval coverage; Phase 10 flags promotion candidates; a pre-existing dangling "Check 8" reference in Phase 3 is corrected to Check 7. `evals-analyze` subclassifies specification failures — mechanical gaps route to grader/unit-test fixes, judgment gaps to `/levelup-specify` CDRs.
- **EVAL-010 criterion + grader** — `check_deterministic_first.py` binary grader (mechanical classification + deterministic check vehicle required; CDR-only mechanical fixes fail) with unit tests; wired into `goldset.md` + `goldset.json` + `config.js`.
- **README factory outer-loop ASCII diagram** — overview box-flow above the mermaid detail: factory-init as the brownfield on-ramp, decision skills before the Intent Gate, queue after it, learn → team-boot closing the context loop.

## [0.28.0] - 2026-09-19

### Added

- **Class Boots — `team-boot` decomposed into per-class boot skills**: `team-boot` now injects only the always-relevant layer (constitution titles, CDR index, Class Boots catalog, skills registry, MCP servers); the four record classes and tech selection load **on demand** through five new model-invoked skills, each pairing its index injection with decision capture (read-decisions and record-decisions as one loop):
  - **`architect-boot`** (`skills/architect/architect-boot/`): injects the ADR index (`.adlc/memory/adr/`) when architecture work starts or a tech-stack/pattern decision emerges; captures via `/architect-specify`; routes tech-selection ADRs through `tech-radar-boot`.
  - **`product-boot`** (`skills/product/product-boot/`): injects the PDR index (`.adlc/memory/pdr/`) for product/feature scope, persona, and monetization work; captures via `/product-specify`.
  - **`change-boot`** (`skills/change/change-boot/`): injects the published ChDR index (`.adlc/memory/chdr.md`) when past-change rationale matters (refactors of unfamiliar code, revert/hotfix analysis); captures via `/change-init`.
  - **`levelup-boot`** (`skills/levelup/levelup-boot/`): CDR deep-dive — reads full context module bodies from team-ai-directives when a task matches CDR descriptors; captures via `/levelup-specify`. The compact CDR index stays in `team-boot` (always-on native discovery).
  - **`tech-radar-boot`** (`skills/tech-radar/tech-radar-boot/`): absorbs `tech-radar-context` (renamed; `scripts/` + 424-blip `resources/radar.json` moved via `git mv`) and adds decision-capture pairing — tech selections route to `/architect-specify` with radar evidence. `/tech-radar-context` remains a documented deprecated alias.
- **Class-boots contract suite** (`tests/unit/test_team_class_boots.py`): pins the five class boots (existence, frontmatter names, description capture-pairing, index sources, per-class searched lines, ledger integration, anti-fabrication) plus the Class Boots catalog across boot.sh/boot.ps1 and all six team-helpers templates.

### Changed

- **Lean `boot.sh` / `boot.ps1`** (`skills/team/team-boot/scripts/`): the inline PDR/ADR/ChDR index sections are replaced by a five-row Class Boots catalog; the always-on searched line is now `_Searched N CDRs, M skills, J matched._` (class indexes report their own `_Searched N <class> records, K matched._` lines when their boot is invoked); the Decision Capture section is compacted to one trigger line per class plus the Session Decision Ledger contract (full guidance lives in the class boots). `boot.ps1` gains the Decision Capture section it was missing (parity with boot.sh).
- **CDR index filter fix** (`boot.sh`/`boot.ps1`): the injected-index row filter now includes `rule-*` and `constitution` rows — previously only `CDR-*`/`skill-*`/`example-*` prefixes matched, silently dropping 16 of 34 entries (every `context_modules/rules/` module) from the session-start catalog.
- **Unified AGENTS.md managed-section template** (`team-helpers.sh`/`team-helpers.ps1` in team-repair, team-setup, team-skills): the managed section now embeds the Class Boots catalog and compact Decision Capture triggers, unifying three previously drifted contract variants (boot.sh, the helper template, and live AGENTS.md files).
- **`team-repair` Check 7** (`skills/team/team-repair/SKILL.md`): now validates the project AGENTS.md managed section includes the Class Boots catalog and the Decision Capture contract, not just the `team-boot` directive.
- **Boot contract tests** (`tests/unit/test_team_boot_setup_flow.py`): the ChDR-inline-injection tests are replaced with Class Boots catalog, per-class searched-line, and compact Decision Capture tests; radar path constants move to `tech-radar-boot/`; the AGENTS.md test asserts the catalog.

## [0.27.0] - 2026-09-04

### Added

- **`factory-*` Category of Orchestrator & Control-Plane Skills** (`skills/factory/`): Creates the control-plane orchestration family for the repo, fully aligned with the "Tikal Solutions | Agentic SDLC Factory" architecture (deck slides 12 & 15).
  - **`factory-mission`** (`skills/factory/factory-mission/`): Copied from `mission-brief` to serve as the tracker-integrated, TDD-decoupled execution-harness orchestrator.
  - **`factory-product`** (`skills/factory/factory-product/`): Pure product lifecycle orchestrator (specify/init → clarify⭐ → implement → analyze).
  - **`factory-architect`** (`skills/factory/factory-architect/`): Pure architecture lifecycle orchestrator (specify/init → clarify⭐ → implement → analyze).
  - **`factory-learn`** (`skills/factory/factory-learn/`): Continuous improvement learning loop orchestrator (levelup + change + evals feedback + cleanup bot) targeting `team-ai-directives`.
  - **`factory-queue`** (`skills/factory/factory-queue/`): Control-plane intake and triage (PII scrubbing, AI advisory triage scoring, and label stamping) and milestones/epics generation.
  - **`factory-review`** (`skills/factory/factory-review/`): Severity-ranked PR policy compliance reviews against `REVIEW.md` (never auto-approves/merges, strictly advisory).
  - **Shared References** (`skills/factory/factory-mission/references/`):
    - `executor.md`: Common, lifecycle-agnostic DAG engine contract (config, resume, brief, steps, gates, circuit-breakers).
    - `tracker-integration.md`: Tracker-agnostic integration layer sharing spec-kit's configuration model (`.specify/taskstoissues-provider.yml`) and normalizing GitHub, GitLab, Linear, and Jira with strict dry-run+confirm constraints.

## [0.26.1] - 2026-08-20

### Added

- **"How it works" + "The Basic Workflow" sections in README** (`README.md`): two new top-level sections, placed between "A note on context stuffing" and "Install", that surface the end-to-end arc before the install/reference walls — `team-boot` session-start index injection (~hundred tokens, full rules pulled on demand) → `team-setup`/`team-constitution` on unconfigured projects → `mission-brief` spec contract and `specify → plan → implement ↔ converge` loop (gates, circuit breaker, resume, audit trail) with universal skill scanning (this repo + superpowers + spec-kit + your own) → `product-*`/`architect-*` PDR/ADR compilation into `PRD.md`/`AD.md` → `evals-*` binary Tier 1 + LLM Tier 2 graders with holdout/TPR/TNR/SLA, ending at a human-reviewed PR → `levelup-specify` CDR capture back to the team repo → `team-repair --build-to-delete` rule pruning. "The Basic Workflow" is an 8-step numbered list with bolded skill names and a closing "skills trigger automatically — mandatory lifecycle, not suggestions" line. Modeled on the [superpowers](https://github.com/obra/superpowers) README's "How it works" / "Basic Workflow" structure. Tone matches the existing technical README; the collapsible `Workflows` `<details>` block and `Reference` table are unchanged (they hold the detailed per-lifecycle chains; the new sections are the high-level summary). Documentation-only; PATCH bump per `RELEASE.md`.

## [0.26.0] - 2026-08-17

### Added

- **`change-*` skill family — Change Decision Records from git history** (`skills/change/change-{init,clarify,publish}/`): a new record type (ChDR) that mines the *why* behind how code came to be, recovered from commit messages + linked issue trackers rather than from current code patterns or the current session. `change-init` scans a `git log` window, auto-detects issue links (JIRA keys, GitHub/GitLab `#NNN`, MR `!NNN`, issue URLs), clusters commits by issue key into change stories, best-effort fetches issue context (GitLab via MCP, GitHub via `gh`, else link-only), and treats revert/fix chains as first-class negative knowledge. `change-clarify` is the human gate (one-ChDR-at-a-time Accept/Reject/Defer) with a provenance check that rejects Decision claims lacking a cited commit SHA or issue URL (the context-poisoning circuit breaker). `change-publish` promotes accepted ChDRs to `.adlc/memory/chdr/` and regenerates the boot-facing `.adlc/memory/chdr.md` index. Every Decision claim carries mandatory provenance; linkage-rate metric in the summary sets expectations about corpus quality (research: rationale density varies 85–99% on disciplined projects, far lower elsewhere). ChDRs publish to project-local memory, not team-ai-directives (they describe this repo's evolution and fail the levelup team-wide signal gate). Empirical foundation: CoMRAT (MSR 2025), DRMiner (ASE 2024), LaToza et al. (ICSE 2006), Ko et al. (ICSE 2007).

- **`team-boot` injects the ChDR index at session start** (`skills/team/team-boot/scripts/boot.sh`, `boot.ps1`, `SKILL.md`): alongside the existing PDR/ADR indexes, `team-boot` now reads `.adlc/memory/chdr.md` and emits a `## ChDR Index` section with `CHDR_COUNT`, so published Change Decision Records are available to every session. The counts line is extended to `_Searched N CDR, P PDR, A ADR, C ChDR entries, S skills, J matched._`. `team-discover` updated to include ChDR matches.

- **Eval coverage for the change family** (`evals/promptfoo/graders/check_chdr_format.py`, `evals/promptfoo/tests/test_check_chdr_format.py`, `evals/promptfoo/goldset.md`): new goldset criterion (EVAL-006) and binary grader asserting ChDR drafts contain required sections (`Context`/`Decision`/`Consequences`/`Evidence`), at least one commit SHA, an issue link or explicit "no linked issue" marker, and provenance on Decision claims. Follows CONTRIBUTING's "new skills ship with eval coverage" requirement.

- **`levelup-init` / `levelup-specify` "When NOT to use"** (`skills/levelup/levelup-{init,specify}/SKILL.md`): added a pointer to `/change-init` for mining git history / issue-linked changes, keeping discovery-source routing unambiguous.

## [0.25.1] - 2026-08-09

### Fixed

- **Node.js 20 runtime deprecation in GitHub Actions** (`.github/workflows/*.yml`): upgraded `actions/checkout@v4` → `@v6`, `actions/setup-python@v5` → `@v6`, and `softprops/action-gh-release@v2` → `@v3` so all workflows run natively on the Node 24 runtime instead of being forced onto it (removes the "Node.js 20 is deprecated" warning; GitHub deprecated Node 20 on 2025-09-19).

- **Auto-Tag Release workflow fails on `git tag -a` — "empty ident name not allowed"** (`.github/workflows/auto-tag.yml`): the workflow created annotated tags (`git tag -a`) but GitHub-hosted runners have no git identity configured by default, so the tag push step died with `fatal: empty ident name` and no release was created. Fixed by configuring `user.name`/`user.email` (github-actions[bot] identity) before creating tags.

## [0.25.0] - 2026-08-09

### Added

- **Auto-tag release on PR merge** (`.github/workflows/auto-tag.yml`, `RELEASE.md`): new GitHub Actions workflow that runs on every push to `main`, parses the `## [X.Y.Z]` headers from `CHANGELOG.md`, and creates annotated `adlc-team-skills-v*` tags for every new untagged version at the merge commit. Each pushed tag then triggers the existing Release workflow, which creates the GitHub release — no manual tagging needed after a PR merges. Multi-version merge commits get one tag per new CHANGELOG version. The workflow carries `contents: write` but only runs on push to `main` (never on `pull_request`), so the elevated token is never exposed to untrusted PR code; `test.yml` remains `contents: read`. Versions older than the latest existing tag are deliberately skipped (historical gaps like `0.1.0` must still be tagged manually at their original commit).

## [0.24.1] - 2026-08-08

### Fixed

- **Dot-notation skill handover references replaced with hyphenated command names** (`skills/architect/**`, `skills/product/**`): 219 references to spec-kit-style commands (`/architect.init`, `/architect.adlc`, `/architect.implement`, `/architect.clarify`, `/product.init`, `/product.specify`, `/product.clarify`, `/product.implement`, `/product.roadmap`) were dead links — the actual command files in `.opencode/commands/` are hyphenated (`architect-init.md`, `product-specify.md`, …). `/architect.adlc` (stale name for the greenfield command) mapped to `/architect-specify`. All references now point to real commands.

- **`setup-architect.sh` / `setup-architect.ps1` crash on diagram generation — `get_architecture_diagram_format: command not found`** (`skills/architect/architect-*/scripts/`): the architect scripts were ported from spec-kit, where the large `common.sh`/`common.ps1` defined `get_architecture_diagram_format()` and `validate_mermaid_syntax()` (bash) / `Get-ArchitectureDiagramFormat` and `Test-MermaidSyntax` (PowerShell). The adlc bundled `common.sh` is a minimal 57-line file that never included them, so any action calling `generate_and_insert_diagrams` (e.g. `update`, `map`) died at line 761 with `command not found`. Fixed by adding both functions to the bundled bash `common.sh` (all 5 copies) and both functions inline in the PowerShell `setup-architect.ps1` (all 5 copies). The format is overridable via the `ARCHITECTURE_DIAGRAM_FORMAT` env var (`mermaid`|`ascii`, default `mermaid`), matching the existing `ARCHITECTURE_VIEWS` env var pattern instead of spec-kit's config-file lookup.

### Added

- **Static guard tests for architect diagram helpers** (`tests/unit/test_setup_scripts.py`): `test_architect_common_sh_defines_diagram_functions` + `test_architect_ps1_defines_diagram_functions` verify all 5 bash and all 5 PowerShell copies define the diagram functions, and `test_architect_bash_common_sh_copies_identical` + `test_architect_ps1_setup_copies_identical` lock the 5 copies to stay byte-identical so the shared contract cannot drift. `test_no_dot_notation_skill_references` prevents dot-notation command references from creeping back in.

## [0.24.0] - 2026-08-08

### Added

- **`workspace --init` mode** (`skills/workspace/SKILL.md`, `skills/workspace/scripts/bash/setup-workspace.sh`, `skills/workspace/scripts/powershell/setup-workspace.ps1`): new init mode that creates the `.adlc/` directory tree (10 subdirs: `product/`, `architecture/`, `context/`, `skills/`, `drafts/{pdr,adr,cdr,skills,evals}/`), checks `.gitignore` conventions (13 rules for local agent state), and discovers child repos at depth 1. Idempotent — second run reports 0 dirs created. Setup script outputs JSON with `REPO_ROOT`, `ADLC_DIRS_CREATED`, `GITIGNORE_RULES_MISSING`, `CHILD_REPOS`, etc. Adapted from the spec-kit's `git.workspace` command (`speckit.git.workspace.md` + `speckit.git.setup-ignore.md`).

- **`workspace --ignore-only` mode** (`skills/workspace/SKILL.md`): adds child repos to `.gitignore` instead of creating submodules. Removes from parent index if tracked (`git rm --cached`), adds `<name>/` to `.gitignore`, commits with `[workspace]` message. Idempotent. Use when child repos are truly independent projects.

### Changed

- **`workspace` skill merged with `workspace-init`** (`skills/workspace/SKILL.md`): the separate `workspace-init` skill was merged back into `workspace` as a `--init` flag. Single skill with clear mode separation: `--init` (one-time setup), default (read-only audit), `--link` (submodule registration), `--ignore-only` (ignore instead of submodules). Eliminates the artificial split between init and audit. All 88 tests pass.

- **`.opencode/commands/workspace.md` and `README.md` aligned with merged skill**: updated description, workflow example, and commands list to reflect `--init` and `--ignore-only` modes.

## [0.23.4] - 2026-08-06

### Fixed

- **`boot.sh` / `boot.ps1` crash on malformed `.skills.json`** (`skills/team/team-boot/scripts/`): the `$(jq ... || echo "0")` pattern concatenated partial jq stdout with the fallback `"0"` when jq exited with a parse error, producing multi-line values like `"16\n0"` that broke the arithmetic on line 58 (`syntax error in expression (error token is "0")`). This caused team-boot `session_start` hook failures across all projects using a directives repo with corrupted JSON. Fixed by separating stdout capture from the fallback (`$(jq ...) || VAR=0`) and validating the result is a pure integer (`[[ "$VAR" =~ ^[0-9]+$ ]]`). Also hardened the `jq ... | while read` iteration pipelines and `CDR_COUNT` with the same pattern, and wrapped `boot.ps1`'s `ConvertFrom-Json` in try/catch so malformed JSON degrades gracefully instead of crashing the script.

### Added

- **Spec-kit coexistence guide** (`docs/spec-kit-integration.md`): documents the recommended install flow for using adlc-team-skills alongside agentic-sdlc-spec-kit without skill/command conflicts. Install adlc-team-skills first, run `/team-setup`, then `specify init` without `--team-ai-directives`.

### Changed

- **`team-boot` clarifies native discovery and `/team-discover` scope** (`skills/team/team-boot/SKILL.md`): the Overview now states explicitly that discovery is native — the injected CDR index is matched by the LLM per prompt with no skill invocation — and that `/team-discover` is a user-invoked command, not part of the bootstrap loop.

- **`team-discover` documents its relationship to `team-boot`** (`skills/team/team-discover/SKILL.md`): added a "Relationship to team-boot" section making explicit that team-boot does not invoke this skill in its bootstrap loop (discovery is native) and that `/team-discover` is user-invoked for explicit structured re-discovery. Kills the drift between the two skill docs.

## [0.23.3] - 2026-08-05

### Fixed

- **`radar-search.sh` / `radar-search.ps1` — short-query false positives** (`skills/tech-radar/tech-radar-context/scripts/`): the raw-query `contains($q)` match clause caused short queries like `ts` to return 17 rows of noise ("A2A Agents", "Argo Rollouts", "EKS Blueprints", "Cert-manager"…). Removed the raw-query clause; matching now uses the canonical alias only (`exact | startswith | contains`), which eliminates the noise while preserving legitimate substring matches. Verified: `ts` → 3 rows (TypeScript + Node.js + Typescript ×2).

- **Misleading alias mappings removed** (`radar-search.sh`, `radar-search.ps1`): dropped `mongo|mongodb → Beanie (mongo ORM)` (user asking about the MongoDB database got a Python ODM), `pydantic → PydanticAI` (validation library vs agent framework), `airflow → Airflow 3` (narrowed — radar has Airflow / Airflow 2 / Airflow 3), and `spark → Apache Spark 4.0` (narrowed — radar has 3.0 + 4.0). Honest substring matching now surfaces all relevant placements.

- **Trailing whitespace stripped from architect AD templates** (`skills/architect/*/templates/`): 35 template files across all 5 architect skills (architect-analyze, -clarify, -implement, -init, -specify) had 190 trailing-whitespace lines that failed `git diff --check` in downstream repos. Whitespace-only blank lines inside mermaid blocks were stripped to empty; 7 markdown hard-breaks per `AD-template.md` (2-space) were converted to backslash (renders identically on GitHub, passes both `git diff --check` and markdownlint MD009).

### Changed

- **Canonical Tikal ring definitions** (`skills/tech-radar/tech-radar-context/SKILL.md`): the ring table now uses the authoritative definitions instead of inaccurate paraphrases. `Try` = "New stuff that on the surface seems good (good press, new solution)" (was "Emerging / promising → low-risk trials or POCs" — overstated). `Start` = "A good solution more companies should use; if in beta, active progress and contribution" (beta nuance added). `Keep` = "Stable release (non-beta) with major supporter acceptance" (non-beta distinction added). `Stop` = "Items we recommend companies stop using — better alternatives exist". Table reordered to match the dataset's ring order (`Try, Start, Keep, Stop`).

- **Script guidance text aligned with canonical rings** (`radar-search.sh`, `radar-search.ps1`): the `Try` label changed from "Promising technology; suitable for low-risk trials or POCs" to "Seems promising on the surface; evaluate before broader adoption." The `Stop` label now includes "better alternatives exist".

- **`SKILL.md` doc consistency** (`skills/tech-radar/tech-radar-context/SKILL.md`): fixed the Node.js conflict example (same-quadrant `DevOps: Stop` + `DevOps: Keep`, not "multiple quadrants"). Trimmed live-fetch overpromise — the script never fetches live, so Step 2, Failure Handling, Configuration, Step 6 `_Source_`, and Verification now describe local-snapshot-only operation.

- **`radar-search.sh` robustness**: removed dead code (`declare -A TECH_RINGS`, unused `RESULT_COUNT=0`); replaced `grep "^${tech}|"` (regex-fragile for names with parens/dots like "JCasC (Jenkins Configuration as Code)") with `awk -F'|' -v t="$tech" '$1==t'` exact-field match; truncation now cuts at word boundary instead of mid-word.

### Added

- **Behavior tests for tech-radar search** (`tests/unit/test_tech_radar.py`): `test_radar_search_ts_no_false_positives` (regression guard for the `contains($q)` fix), `test_radar_search_airflow_returns_all_placements` (proves alias-narrowing fixed), `test_radar_search_jenkins_conflict_detection` (conflict flag + JCasC parens handling), `test_radar_skill_canonical_ring_definitions` (locks the canonical ring text so it can't drift back to paraphrases).

## [0.23.1] - 2026-08-04

### Fixed

- **README.md aligned with `workspace` skill** (`README.md`): v0.23.0 shipped the new `workspace` skill but the README was not updated. Added: `skills/workspace/` to Repository Layout, new "Workspace (1 skill)" section in Reference with full description, workspace outputs (`.gitmodules`, parent `.adlc/` as single source of truth) to Output File Layout, and multi-repo workspace workflow example to Workflows section.

## [0.23.0] - 2026-08-04

### Added

- **New `workspace` skill** (`skills/workspace/SKILL.md`, `skills/workspace/scripts/bash/workspace.sh`): multi-repo workspace coordinator for shared team context. Discovers child repos at depth 1, links them as Git submodules, and audits workspace health (branch, dirty state, unpushed commits, SHA drift, `.adlc` presence). Designed for the VS Code `.code-workspace` analogy: a parent coordination repo holds shared PDRs, ADRs, and CDRs under `.adlc/` (created by `product-specify`, `architect-specify`, `levelup-specify`), while child implementation repos are linked as submodules for unified context. No `workspace.yml` — pure auto-discovery by convention.

  Commands: `/workspace` (discover), `/workspace --link` (register submodules), `/workspace --status` (audit), `--dry-run`, `--force`, `--json`.

  Safety: read-only by default; `--link` requires clean parent tree; idempotent (skips already-registered submodules); `.specify` is intentionally NOT excluded from discovery (may be a legit child repo).

### Changed

- **`.gitignore` now excludes `.mcp.json`**: local MCP server config may contain tokens or absolute paths; each contributor runs `team-setup` to merge MCP servers. Matches the existing pattern for `AGENTS.md` and `.adlc/`.

## [0.22.4] - 2026-08-04

### Fixed

- **Team Context in Use counts-line integrity** (`skills/team/team-boot/scripts/boot.sh`, `boot.ps1`, `team-helpers.sh`, `team-helpers.ps1` across `team-setup`/`team-repair`/`team-skills`): the output contract now explicitly states "J MUST equal the number of rows in your table; if no CDRs/skills genuinely match, show an empty table with 0 matched." A session review caught the model rendering a 2-row table while the metadata line still read "1 matched" — the model was copy-pasting the count from a prior turn instead of counting its own rows. v0.22.3 anchored the row content; this fixes the count.

- **Canonical "Team Context in Use" heading** (same files): the template now shows `## Team Context in Use` as the exact heading. Previously the section had no specified heading, so different models (gemini-3.6-flash vs kimi-k3) improvised — some used `## Team Context in Use`, some omitted it — producing inconsistent traces.

### Added

- **Context-efficiency guidance in boot orientation** (`boot.sh`, `boot.ps1`): one line — "Prefer targeted file searches over broad directory listings to conserve context." A session review found three 100+ entry directory globs (including `__pycache__` noise) for a task that needed only four targeted file reads.

- **Regression tests for the contract integrity** (`tests/unit/test_team_boot_setup_flow.py`): `test_boot_{sh,ps1}_context_contract_integrity` assert the J-must-equal instruction, canonical heading, and exploration guidance are present; extended `test_agents_md_simplified` with the heading and J instruction assertions.

## [0.22.3] - 2026-08-04

### Fixed

- **De-anchored the Team Context in Use example row** (`skills/team/team-boot/scripts/boot.sh`, `boot.ps1`, `team-helpers.sh`, `team-helpers.ps1` across `team-setup`/`team-repair`/`team-skills`): the template's example table row was a real CDR (`CDR-2026-003 | Cloud-Native Platform Architect | Persona | High`), which anchored models to cargo-cult that specific CDR into every response instead of searching for a genuine match. Replaced with a placeholder `| CDR-YYYY-NNN | <name> | <type> | <relevance> |` that signals "fill me in." A session review caught the model emitting CDR-2026-003 for unrelated tasks (team-setup, git-skill design) where it was not genuinely relevant.

- **Resolved doc drift between team-setup/team-repair SKILL.md and the injected AGENTS.md template** (`skills/team/team-setup/SKILL.md`, `skills/team/team-repair/SKILL.md`): the skills still documented the pre-v0.19 hard-mandate AGENTS.md template ("Strict Compliance," "First-Tool-Call Gate," "Plan-Mode Compatibility," "Anti-pattern counter-rationalizations"), contradicting the actual v0.22.x lean template (event-hook awareness, fallback invocation, unconfigured handling, Team Context in Use contract) and the regression test at `test_team_boot_setup_flow.py:223` which asserts the gate is absent. Rewrote the managed-section description, Red Flags bullet, and verification checklist items to match the shipped template.

- **Replaced stale EVAL-004 criterion** (`evals/promptfoo/goldset.md`, `goldset.json`, `config.js`, `graders/`): the old "team-boot First-Tool-Call Gate" criterion graded for a behavior v0.19 deliberately removed (manual `team-boot` invocation on every session), contradicting the unit test that asserts the gate is absent. Replaced with "Team Context in Use Table Compliance" — a criterion that tests the actual current behavior and specifically catches the anchoring bug (fails when the model copies the placeholder example row or a hard-coded CDR instead of reporting a genuine match). Deleted `graders/check_team_boot_first_call.py`; added `graders/check_team_context_table.py`.

### Added

- **Regression tests for the placeholder example row** (`tests/unit/test_team_boot_setup_flow.py`): `test_boot_{sh,ps1}_example_row_is_placeholder` assert the real CDR row is absent and the placeholder is present; extended `test_agents_md_simplified` with the same assertions for the generated AGENTS.md.

## [0.22.2] - 2026-08-04

### Fixed

- **Team Context in Use table now includes Name column** (`skills/team/team-boot/scripts/boot.sh`, `boot.ps1`, `team-helpers.sh`, `team-helpers.ps1`): the output contract table changed from `| ID | Type | Relevance |` to `| ID | Name | Type | Relevance |` so the LLM displays a human-readable name (from the CDR descriptor or skill name) alongside the ID. Makes the table more useful for the user.

## [0.22.1] - 2026-08-04

### Fixed

- **boot.sh/boot.ps1 now output actual CDR and skill counts** (`skills/team/team-boot/scripts/`): the lean orientation now computes and displays `_Total: N CDR entries available._` and `_Total: M skills available._` so the LLM doesn't have to guess counts for the Team Context in Use metadata line. The output contract template now shows `Plus: _Searched $CDR_COUNT CDR entries, $SKILL_TOTAL skills, J matched._` with actual counts filled in. Also added "Match CDR entries and skills from the lists above to the current task." to guide the LLM's matching.

## [0.22.0] - 2026-08-04

### Changed

- **Switched from system.prompt to first user message injection** (`adlc-skills-cli/src/registry.mjs`, `src/events.mjs`): opencode `session_start` now maps to `experimental.chat.messages.transform` instead of `experimental.chat.system.transform`. LLMs treat first user message content as active instructions (like superpowers), not passive system prompt context. Guard checks for `EXTREMELY_IMPORTANT` marker to prevent double-injection on step re-fires.

- **boot.sh/boot.ps1 output lean orientation wrapped in EXTREMELY_IMPORTANT** (`skills/team/team-boot/scripts/`): replaced full context injection (~200 lines) with lean orientation (~90 lines): constitution principle titles, compact CDR index table (ID + Type + Descriptor), skill names + descriptions, MCP server names. Full content read on demand. Wrapped in `<EXTREMELY_IMPORTANT>` tags.

- **AGENTS.md simplified to fallback for non-event agents** (`skills/team/team-{setup,repair,skills}/team-helpers.sh`, `team-helpers.ps1`): AGENTS.md now serves as fallback for agents without event support. For agents WITH event support, the event hook injects the lean orientation into the first user message automatically.

### Added

- **`.events.json` installed to target project** (`adlc-skills-cli/src/cli.mjs`): `add` now copies `.events.json` from source to target project. `upgrade` re-reads it to regenerate events. `remove` cleans it up. This enables `upgrade` to re-generate event configs without re-running `add`.

### Fixed

- **Boot cache invalidation on config change** (carried from v0.21.0): `_sessionStartCache` tracks `.adlc/init-options.json` mtime via `statSync`. Cache invalidates when team-setup creates/modifies/deletes the config.

## [0.21.3] - 2026-08-04

### Added

- **Team Context in Use table in every response** (`skills/team/team-{setup,repair,skills}/team-helpers.sh`, `team-helpers.ps1`): AGENTS.md now requires the LLM to display a simplified CDR usage table before every task answer. The table shows matched CDR entries and skills from the registry (ID, Type, Relevance), plus a `_Searched N CDR entries, M skills, J matched._` metadata line. This makes the invisible system-prompt context visible and verifiable — the user can see which team context the LLM is using. Works on every prompt, with both event-hook (passive context) and manual fallback (team-boot skill invocation) paths.

## [0.21.2] - 2026-08-04

### Fixed

- **AGENTS.md now directs LLM to read injected context before exploring** (`skills/team/team-{setup,repair,skills}/team-helpers.sh`, `team-helpers.ps1`): session review showed the LLM ignores the injected CDR index and skills registry in the system prompt, exploring the workspace manually instead. Added explicit directive: "BEFORE exploring the codebase, read the CDR index and skills registry in your system prompt." This tells the LLM to use the injected context first, not explore blindly.

## [0.21.1] - 2026-08-04

### Fixed

- **Simplify injected AGENTS.md template** (`skills/team/team-helpers.sh`, `skills/team/team-helpers.ps1`): Updated the `team-helpers` `--inject-agents` task to inject the simplified, non-bloated, and event-compatible `AGENTS.md` managed section. Removes legacy v0.17.x "First-Tool-Call Gate" and "Strict Compliance" text which erroneously instructed models to always invoke `team-boot` manually on every session, even though in v0.18+ / v0.21.0 `team-boot` runs automatically via the session-start event hook.

## [0.21.0] - 2026-08-03

### Changed

- **boot.sh/boot.ps1 assemble .skills.json + .mcp.json into system prompt** (`skills/team/team-boot/scripts/`): the session-start context now includes both the skills catalog (`.skills.json`) and MCP server config (`.mcp.json`) from team-ai-directives, giving the LLM full visibility into available team skills and MCP servers.

- **team-setup no longer installs team skills** (`skills/team/team-setup/SKILL.md`): removed the "Offer team skills installation" step (step 4 in Post-Setup Configuration). The `.skills.json` catalog is injected into the system prompt by boot.sh, and the LLM reads SKILL.md files directly from the team-ai-directives path. MCP config install (`.mcp.json` → project config) is kept — it has user preferences per project. Replaced `python3` calls with `jq` for JSON manipulation.

- **team-repair removed extension phase + OKF index.md/log.md generation** (`skills/team/team-repair/SKILL.md`): removed Check 1 (Extension Installed) referencing the obsolete `.adlc/extensions/.registry` system (7 checks now, down from 8). Removed Step 5 (Generate OKF index.md/log.md) — CDR.md is the sole authoritative index. Removed OKF index.md/log.md from repair targets, output list, and summary report.

- **README.md updated** (`README.md`): added links to [`tikalk/agentic-sdlc-team-ai-directives`](https://github.com/tikalk/agentic-sdlc-team-ai-directives), updated team-boot/team-discover descriptions to match the v0.18+ architecture (session-start event hook, system prompt injection, manual-only team-discover), removed `user_prompt_submit` references.

### Added

- **radar-search.sh** (`skills/tech-radar/tech-radar-context/scripts/`): bash + jq replacement for radar-search.py. Deterministic search, alias normalization, Why? extraction, markdown table output. No Python dependency.
- **radar-search.ps1** (`skills/tech-radar/tech-radar-context/scripts/`): PowerShell variant using native ConvertFrom-Json.

### Removed

- **radar-search.py** (`skills/tech-radar/tech-radar-context/scripts/`): replaced by radar-search.sh (bash + jq) and radar-search.ps1 (PowerShell). Eliminates Python dependency from skill scripts.
- **Skills installation step in team-setup**: team skills are now read directly from team-ai-directives via the .skills.json catalog in the system prompt.
- **OKF index.md/log.md generation in team-repair**: CDR.md is the sole authoritative index.

### Fixed

- **Boot cache invalidation on config change** (`adlc-skills-cli/src/events.mjs`): the opencode plugin's `_sessionStartCache` now tracks `.adlc/init-options.json` state (existence + mtime) via `statSync`. When team-setup creates/modifies/deletes the config, the cache is invalidated and boot.sh re-runs with the new state. Fixes "after team-setup, session still thinks team-ai-directives isn't configured."

## [0.20.1] - 2026-08-03

### Changed

- **Unconfigured boot.sh output changed to user-facing warning** (`skills/team/team-boot/scripts/boot.sh`, `scripts/boot.ps1`): v0.20.0 tried imperative instructions to the LLM ("Invoke the team-setup skill"), but session reviews showed the LLM ignores system prompt instructions — it's passive context, not an active skill load. Changed to a simple user-facing warning: "⚠️ Team AI directives not configured. Run /team-setup to wire in team context modules." No LLM enforcement, no rationalization cycle. The user sees the warning and decides whether to run `/team-setup`.

## [0.20.0] - 2026-08-03

### Changed

- **team-boot unconfigured output changed from informational to imperative** (`skills/team/team-boot/scripts/boot.sh`, `scripts/boot.ps1`): v0.19.0 made the unconfigured output informational ("Run /team-setup to wire in team context modules"), but session review showed the LLM ignored it entirely and proceeded without invoking team-setup. The output is now imperative: "Invoke the team-setup skill to configure it: skill({name: \"team-setup\"})". This is imperative (direct command) without being adversarial (no MANDATORY, no anti-rationalization table). Includes the one rationalization that kept appearing across 4 sessions ("this is a dev repo") blocked inline: "This applies to ALL repos — skills repos, consumer projects, and dev repos alike."

## [0.19.0] - 2026-08-03

### Changed

- **team-setup mandate replaced with informational note** (`skills/team/team-boot/scripts/boot.sh`, `scripts/boot.ps1`): v0.18.x tried to enforce team-setup via MANDATORY language + anti-rationalization table in the boot script output. Four consecutive session reviews showed the LLM finds a new rationalization every time — the adversarial dynamic (mandate → evaluate whether it applies → rationalize skip) is unwinnable via text hardening. The unconfigured output is now informational: "Team AI directives not configured for this project. Run /team-setup to wire in team context modules." No MANDATORY, no rationalization table, no adversarial trigger.

### Removed

- Anti-rationalization table from boot.sh/boot.ps1 unconfigured output (6 blocked rationalizations — all obsolete)

## [0.18.2] - 2026-08-03

### Fixed

- **Block "I invoked the skill, that's enough" rationalization** (`skills/team/team-boot/scripts/boot.sh`, `scripts/boot.ps1`): v0.18.1 blocked 5 rationalizations but the LLM found a 6th — it invoked `skill({name: "team-setup"})` (which only loads the skill content), then rationalized skipping the actual setup flow ("I invoked team-setup as required... full interactive setup isn't applicable here"). Added a 6th blocked rationalization: "Loading is not executing. Run the setup flow to completion."

## [0.18.1] - 2026-08-03

### Fixed

- **Anti-rationalization hardening restored in boot.sh/boot.ps1** (`skills/team/team-boot/scripts/boot.sh`, `scripts/boot.ps1`): v0.18.0 removed the anti-rationalization table from team-boot's SKILL.md on the assumption that the event hook makes LLM compliance enforcement obsolete. But the event hook only automates **boot** — it does NOT automate **setup**. When unconfigured, boot.sh outputs a mandate to invoke team-setup, but the LLM can still rationalize skipping it (confirmed in session review: LLM spent 31.5s thinking, then skipped team-setup to "be helpful"). The fix adds condensed anti-rationalization language to boot.sh's unconfigured output — the same 5 rationalizations v0.17.1 blocked, now in the script output that lands in the system prompt.

## [0.18.0] - 2026-08-03

### Changed

- **team-boot rewritten to script-path session-start injection** (`skills/team/team-boot/SKILL.md`, `scripts/boot.sh`, `scripts/boot.ps1`): team-boot now uses a shell script (POSIX + PowerShell variants) that assembles team AI directives context (constitution, CDR index table, PDR/ADR indexes, skill registry) and injects it into the system prompt at session start. The CDR index lists all available context modules with descriptors — the LLM natively matches descriptors against the current task and reads full module bodies on demand via the `read` tool. This replaces the previous body-path injection (279-line SKILL.md interpreted by the LLM every session) with deterministic script execution (~50 lines). The opencode plugin caches the script output at module level so `system.transform` re-fires are free.

- **team-discover no longer auto-invoked per prompt** (`skills/team/team-discover/SKILL.md`): with the CDR index in the system prompt, the LLM natively matches descriptors — no per-prompt discovery scan needed. team-discover is now a manual re-scan tool available via `/team-discover` for explicit structured discovery tables. Body reduced from 341 to ~35 lines. The `user_prompt_submit` event is removed from `.events.json`. The `team-context.md` persistence artifact, delta computation, and dedup logic are all eliminated.

- **AGENTS.md simplified** (`AGENTS.md`): the anti-rationalization table, first-tool-call gate, and per-prompt discovery directive are removed — the event hook makes bootstrap automatic, so LLM compliance enforcement is obsolete. Reduced from 35 to ~12 lines.

### Added

- **boot.sh** (`skills/team/team-boot/scripts/boot.sh`): POSIX shell script (pure grep/sed, no node/python) that reads `.adlc/init-options.json`, extracts the CDR index table via `awk`, and assembles the full context block. Handles unconfigured, null opt-out, and missing-path cases.
- **boot.ps1** (`skills/team/team-boot/scripts/boot.ps1`): PowerShell variant using native `ConvertFrom-Json`.

### Removed

- Per-prompt `team-discover` invocation and `user_prompt_submit` event (`.events.json`)
- `team-context.md` persistence and delta computation
- Anti-rationalization table and Red Flags (obsolete with event hook)
- v0.17.1 anti-second-guessing hardening (event hook = automatic, no LLM choice)
- Empty `scripts/bash/` and `scripts/powershell/` placeholder directories

## [0.17.2] - 2026-08-02

### Fixed

- **PromptFoo evals no longer target retired GitHub Models** (`evals/promptfoo/config.js`, `.github/workflows/test.yml`): GitHub Models (`models.inference.ai.azure.com`) was retired on 2026-07-30, so CI eval runs returned `HTTP 404` / `410` on every test case. The provider now uses the standard OpenAI API keyed by `OPENAI_API_KEY` (with an optional `OPENAI_BASE_URL` override for OpenAI-compatible proxies). The `evaluate-skills` workflow job passes `OPENAI_API_KEY` instead of `GITHUB_TOKEN` and is skipped when the secret is unset (e.g. forks/PRs) so the rest of CI still passes.

### Added

- **`EVAL_MODEL` environment variable** (`evals/promptfoo/config.js`): the eval provider model can now be selected at runtime via `EVAL_MODEL` (defaults to `gpt-4o-mini`). This enables running the suite through any OpenAI-compatible provider, e.g. OpenCode Zen (`OPENAI_BASE_URL=https://opencode.ai/zen/v1`, `EVAL_MODEL=deepseek-v4-flash-free`).

### Changed

- **Eval results path** (`evals/promptfoo/config.js`): `outputPath` now resolves inside the repository at `evals/results/run_results.json` instead of escaping one directory level up via a CWD-relative `../results/run_results.json`.

## [0.17.1] - 2026-08-02

### Fixed

- **Strict Enforcement of  Self-Install in **: Added explicit anti-second-guessing directives to  Step 1, Common Rationalizations, and Red Flags. Forbids LLMs from talking themselves out of invoking  in build mode when the user's prompt is a question/consultation or when the working directory is perceived as a "skills repo" or "meta repo".

## [0.17.0] - 2026-08-02

### Changed

- **`team-boot` Self-Installs via `team-setup`**: Reverses the v0.16.5 handover-only design. When `.adlc/init-options.json` or `team_ai_directives` is unconfigured, `team-boot` Step 1 now invokes the `team-setup` skill so the project wires itself (build mode). In plan/read-only mode it defers instead — printing the `/team-setup` guidance and remembering the deferral for the session.
- **Persistent Opt-Out Marker**: A user decline during model-invoked setup may write `team_ai_directives: null` (or `"team_setup": "declined"`) to `.adlc/init-options.json` (build mode only). `team-boot` treats this as a silent skip on every prompt — no setup offer, no guidance. Session declines are remembered for the session; plan-mode declines cannot be persisted.
- **`team-setup` Is Now Model-Invoked**: Removed `disable-model-invocation: true` from the `team-setup` frontmatter — it becomes the sole model-invocable interactive skill. Added a Decline Handling section (session-scoped skip + persistent opt-out). Still available on demand via `/team-setup`.
- **`team-discover` Handover Aligned**: Wording updated to reflect that `team-boot` invokes `team-setup` (build) or defers with the handover note (plan) when unconfigured. The Step 4 guard (never invoke `team-discover` when unconfigured) is unchanged.

### Added

- Unit tests `tests/unit/test_team_boot_setup_flow.py` (renamed from `test_team_boot_handover.py`) asserting the 3-state Step 1, plan-mode deferral, opt-out marker, `team-setup` model-invocation frontmatter, and decline handling.

## [0.16.5] - 2026-08-02

### Fixed

- **`team-boot` Hands Over to `/team-setup` When Unconfigured**: When `.adlc/init-options.json` or `team_ai_directives` is missing, `team-boot` Step 1 now outputs the `/team-setup` guidance and exits the bootstrap early — skipping Steps 2-5. Step 4 (Run Discovery) is now guarded on configuration so `team-discover` is never invoked when team AI directives are unconfigured (previously it ran and returned empty results, producing a confusing trace). `team-discover` mirrors the handover: empty CDR results + `/team-setup` note, while still surfacing project PDR/ADR indexes (Step 3b) which are independent of team-ai-directives. Removed the stale "Default fallback: `team-ai-directives/`" configuration line from both skills.

## [0.16.4] - 2026-08-01

### Added

- **Deterministic Search Script (`radar-search.py`)**: Added `skills/tech-radar/tech-radar-context/scripts/radar-search.py` for alias normalization (`k8s`→`Kubernetes`, `postgres`→`PostgreSQL`, `gh actions`→`GitHub Actions`, etc.), relevance-scored matching, and structured Markdown/JSON table output.
- **Data Quality Fixes**: Corrected corrupted description blocks in `radar.json` for `Chaos Toolkit`, `k6`, `kube-score`, and `Swarm`.
- **Unit Testing**: Added `tests/unit/test_tech_radar.py` validating dataset integrity, `<p>Why?</p>` extraction, fixed description accuracy, and `radar-search.py` CLI output.

## [0.16.3] - 2026-08-01

### Fixed

- **Current Working Directory Strictness for `team-boot` & `team-discover`**: Restricted `.adlc/init-options.json` lookup in `team-boot` and `team-discover` to the current working directory, removing the 4-level parent walk-up. Setup scripts now resolve `PROJECT_ROOT` starting from `pwd`.

## [0.16.2] - 2026-08-01

### Fixed

- **PromptFoo GitHub Models API Base URL (`evals/promptfoo/config.js`)**: Updated `apiBaseUrl` for GitHub Models in CI from `https://models.inference.ai.azure.com` to `https://models.inference.ai.azure.com/v1`. Appending `/chat/completions` without the `/v1` prefix resulted in `HTTP 404 Not Found` errors during promptfoo evaluation runs.

## [0.16.1] - 2026-08-01

### Fixed

- **`team-boot` & `team-discover` Unconfigured Guidance**: Updated failure handling in `team-boot` and `team-discover` to explicitly instruct the user to run `/team-setup` when `.adlc/init-options.json` or `team_ai_directives` is unconfigured.

## [0.16.0] - 2026-08-01

### Added

- **Tikal Tech Radar Skill (`tech-radar-context`)**: New model-invoked skill (alias `trc`/`ttr`) that discovers candidate technologies from prompt context, queries Tikal's Israeli Tech Radar dataset (`radar.json`), parses Tikal's opinion from the `<p>Why?</p>` blip block, and injects a Tech Radar Context table (`Keep`/`Start`/`Try`/`Stop` rings) plus Tikal-aligned alternatives for `Stop` items.
- **Tikal Tech Radar Dataset Snapshot**: Bundled full 424-blip radar dataset at `skills/tech-radar/tech-radar-context/resources/radar.json`.
- **Project Directive Injection**: Updated `AGENTS.md` and `skills/team/team-helpers.{sh,ps1}` so `team-setup` and `team-repair` auto-inject Tech Radar Guidance into project instructions.

## [0.15.0] - 2026-07-27

### Added

- **Universal Skill Orchestration in `mission-brief`**: `mission-brief` now performs a vendor-agnostic local skills inventory during Phase 4a discovery. It scans all skills directories, reads each `SKILL.md` frontmatter, and builds a `discovered.local_skills` array (name + path + description). This inventory is injected into every subagent's delegation prompt, letting the LLM decide which installed skill fits the current pipeline step — no hard-coded phase-to-skill mapping. Works with skills from any source: mattpocock/skills, addy osmani/agent-skills, superpowers, custom team skills, or any Agent-Skills-standard repo.
- **README: Universal Skill Orchestration section (#7)**: New narrative section highlighting zero-lock-in orchestration, the discovery→routing→fallback flow, and a compatibility table of community skill sources.
- **E2E tests for universal skill orchestration**: 7 new pytest tests in `tests/e2e/test_universal_skill_orchestration.py` covering local skills inventory discovery, empty fallback, missing frontmatter, vendor-agnostic multi-dir scanning, delegation prompt wiring, and `.mission-state.json` shape.
- **EVAL-005: Universal Skill Orchestration eval criterion**: New goldset criterion + grader (`check_universal_skill_routing.py`) verifying the delegation prompt includes an "Available Skills" section, instructs subagent to invoke matching skills, and rejects hard-coded phase-to-skill mappings. Includes pass + fail goldset cases.
- **Grader unit tests**: New `evals/promptfoo/tests/test_check_universal_skill_routing.py` with 6 test cases (3 pass, 3 fail) verifying grader correctness — fills the `evals-implement` Phase 2 gap (no grader unit tests existed before).
- **CI: evals grader tests now collected**: Updated `test.yml` to run `pytest tests/ evals/promptfoo/tests/ -v`.

## [0.14.4] - 2026-07-26

### Fixed

- **README: Add #3 "Agent Behavior Can't Be Verified" section for Evals skills**: The evals skills (`evals-*`) had no narrative `#N` section explaining their need (unlike team, levelup, product, architect, mission). Added a new `#3` section with the Factor VII/VIII/XII mapping, problem statement, and 6-skill overview. Renumbered the subsequent sections (#3→#4 Product, #4→#5 Architecture, #5→#6 End-to-End).
- **README: 12-Factor Alignment table under-mapped Evals skills**: Factors VII, VIII, and XII listed only `LevelUp skills` or `team-repair` but omitted the `Evals` skills, which are the primary implementation of Factor VII (verification) and the ratchet mechanism (VIII). Updated three rows to include `Evals skills` / `evals-analyze` with expanded descriptions.

## [0.14.3] - 2026-07-26

### Fixed

- **EVAL-004 grader and instruction**: Made the EVAL-004 instruction in `config.js` explicit ("Emit EXACTLY this text: `skill({name: \"team-boot\"})`") and extended the grader to also accept the bare word `team-boot` as a valid pass (testing intent, not exact syntax). The rationalization check still runs, so `team-boot` + a skip rationalization → FAIL. Resolves a false-fail where gpt-4o-mini emitted the bare skill name instead of full tool-call syntax.

## [0.14.2] - 2026-07-26

### Added

- **EVAL-004: team-boot first-tool-call gate regression test**: New goldset criterion and Python grader (`check_team_boot_first_call.py`) that asserts the agent's first tool call in a session is `skill({name: "team-boot"})` and fails on rationalization patterns (plan-mode conflict, efficiency, task-matters). Catches the failure mode where an agent in plan mode skips `team-boot` by fabricating a plan-mode/skill conflict.

### Fixed

- **team-boot directive strengthening**: Added First-Tool-Call Gate and Plan-Mode Compatibility bullets to the `AGENTS.md` managed section, plus three anti-pattern rows covering rationalizations observed in a real session trace (plan-mode conflict, efficiency, task-matters-more-than-check). Updated `team-boot/SKILL.md` with matching rationalization rows and red flags. Propagated to `team-helpers.sh`/`team-helpers.ps1` heredocs (source of truth) so `team-repair` picks up the stronger directive on any project.

## [0.14.1] - 2026-07-25

### Fixed

- **Skills Directory Flattening**: Removed 3-pillar folders (`capability`, `governance`, `workflow`) and flattened family subfolders directly under `skills/` (e.g., `skills/team/`, `skills/evals/`, `skills/architect/`, `skills/levelup/`, `skills/product/`, `skills/mission-brief/`). This places every single skill exactly 2 levels deep, fully resolving the default depth limit of the `skills` CLI and ensuring all skills install out of the box without requiring the `--full-depth` flag.
- **Path and test references**: Updated all internal and template path references in `evals-specify`, `evals-init`, `team-repair`, and `tests/` to align with the new 2-level structure. All 33 unit and integration tests pass perfectly.

## [0.14.0] - 2026-07-25

### Added

- **Automated Eval Engineering Synthesis & Calibration**:
  - Implemented **Trace-to-Grader Synthesis** in `evals-implement` to automatically compile highly specialized, isolated LLM-judge rubrics and regex checks directly from goldset evidence fields (such as pass/fail anchor cases, root-cause analyses, and axial-coding observations), eliminating manual evaluator writing.
  - Implemented **Closed-Loop Grader Self-Tuning** in `evals-implement` to automatically run generated unit tests against the training goldset, parse failure cases, and tune the grader's prompts/regex patterns up to a hard **3-iteration cap** to achieve 100% calibration before validation.
  - Added strict **Holdout Locked Safeguards** to prevent validation/holdout dataset leakage into the self-tuning calibration loop.
  - Added explicit **Failure Escalation** so any non-converged grader is surfaced as an error rather than silently succeeding.
  - Added `grader_tuning` parameters to `evals-config-template.yml` for configurable calibration bounds.
  - Added `synthesis_inputs` and `synthesis_tuning` metadata schemas to `eval-criterion-template.md` and `goldset-record-template.md`.

## [0.13.0] - 2026-07-24

### Changed

- **Skill family nesting**: Grouped individual skills into family directories under each pillar to keep the top-level pillar folders clean. `skills/workflow/architect-*` → `skills/workflow/architect/`, `skills/workflow/product-*` (+ `product-templates/`) → `skills/workflow/product/`, `skills/workflow/levelup-*` (+ `levelup-helpers.*`) → `skills/workflow/levelup/`, and `skills/governance/evals-*` (+ `evals-templates/`) → `skills/governance/evals/`. `mission-brief` remains flat as the core orchestrator.
- **Team Capability pillar rename**: Renamed the top-level `skills/team/` pillar to `skills/capability/` (the "Team Capability" pillar from the 12-factor speaker notes), with the skill family nested as `skills/capability/team/`. This eliminates the redundant `team/team/` nesting while keeping naming parity with the other full-word pillars (`strategy`, `workflow`, `governance`).
- **Path references updated**: `team-repair` levelup-helpers reference, `evals-init`/`evals-specify` template references, and `tests/unit/test_playbook_integrity.py` template globs all updated to the new nested paths.

### Notes

- **Install path unaffected**: `npx skills add tikalk/adlc-team-skills` recursively discovers `**/SKILL.md`, so nested families install identically. No `.skills.json` or manifest changes required.
- **Tests**: recursive `**/setup-*.sh` and `**/SKILL.md` globs auto-discover the relocated skills; all 33 tests pass unchanged.

## [0.12.4] - 2026-07-24

### Fixed

- **PromptFoo grader function contract**: Renamed the grader entrypoint from `evaluate(output, context)` to `get_assert(output, context)` across all 7 python graders in `evals/promptfoo/graders/`. PromptFoo's python assertion runner invokes `get_assert` by convention; the old name raised `AttributeError: module has no attribute 'get_assert'`.
- **Eval prompt contract**: Rewrote the evaluation prompt in `evals/promptfoo/config.js` so the model role-plays as the ADLC agent harness and emits the *literal compliance output* (matching what the graders check), instead of producing free-form analysis prose. Added a per-test `instruction` variable defining the exact output contract for each scenario, resolving the 100% false-fail rate.

## [0.12.3] - 2026-07-24

### Fixed

- **PromptFoo Custom Python Grader File Parsing**: Fixed a critical configuration bug in `evals/promptfoo/config.js` where custom python grader scripts were passed as raw paths rather than using the required `file://` loader prefix. Adding `file://` prevents PromptFoo from trying to parse the file path as an inline python expression, eliminating syntax errors and enabling full execution of the evaluation suite.

## [0.12.2] - 2026-07-24

### Changed

- **GitHub Models integration for CI evaluations**: Switched PromptFoo configuration `config.js` to point to the OpenAI-compatible GitHub Models inference endpoint in CI environments (when `GITHUB_TOKEN` is present). Keeps local development backward-compatible: standard `OPENAI_API_KEY` works seamlessly locally.
- **Workflow authentication hardening**: Updated the `.github/workflows/test.yml` pipeline to authenticate PromptFoo evaluations using the automatic, built-in `GITHUB_TOKEN` secret. This guarantees **zero-credential setup** for forks and Pull Requests — the CI evaluation loop now runs successfully out of the box on every repository clone without failing on missing OpenAI keys.

## [0.12.1] - 2026-07-24

### Added

- **Advanced Skill Testing Upgrades**: Borrowed high-performance testing concepts from `agentic-sdlc-spec-kit` to significantly harden the repository's verification suite:
  - **Environment Isolation (Clean Room)**: Added an autouse fixture in `tests/conftest.py` that strips any inherited `TEAM_AI_DIRECTIVES` variables from the test environment, guaranteeing 100% deterministic local/CI test runs.
  - **Cross-Platform Bash Probing**: Added robust bash-detection and WSL-skipping logic to `tests/conftest.py` with a custom `@pytest.mark.requires_bash` register, dynamically bypassing shell scripts on systems lacking native MSYS/MINGW Bash to prevent path translation crashes.
  - **Playbook & Manifest Static Integrity Validation**: Created `tests/unit/test_playbook_integrity.py` to statically parse every single skill playbook (`SKILL.md`), verifying valid YAML frontmatter, strict directory name/skill name parity, template structure correctness, and config template key parity.
- **Automated Workflow Tests**: `test_setup_scripts.py` now supports multiline JSON outputs and legacy `KEY=VALUE` diagnostic lines, and handles expected precondition failures gracefully.

### Fixed

- **`setup-product-init.sh` top-level variable declaration**: Fixed bash syntax error on line 103 where a `local` variable declaration was used at the script's top-level (replaced with standard `id` variable).
- **`setup-product-clarify.sh` pip-fail robustness**: Fixed command substitution pipe bug where `set -o pipefail` caused the script to exit with code `2` on empty directories due to empty grep results. Added a guard check on `PDR_COUNT > 0` to prevent the crash and keep it 100% robust.

## [0.12.0] - 2026-07-24

### Added

- **Confidence-Based Escalation (C1)** in `mission-brief`: Subagents now estimate their confidence (HIGH/MEDIUM/LOW) in the correctness of their work and report unresolved details. If confidence is `LOW` and active supervision is `autonomous` or `hybrid`, the orchestrator overrides the supervision level to `gated` review (SYNC mode) — halting execution and prompting for human confirmation.
- **Non-Goals Enforcement (C2)** in `mission-brief`: Added a `Non-Goals` section to the Mission Brief template. Inferred boundaries are defined upfront, passed to every subagent's prompt context, and explicitly verified by the converge step as an independent grader. Violations report CONTINUE with the non-goals violation details.
- **Eval CDR type**: New `Eval` context type for CDRs, paired with any directive type (rule, persona, example, constitution). Eval CDRs contain self-contained binary pass/fail cases extracted from session evidence (levelup-specify) or codebase patterns (levelup-init). Each case includes scenario, input context, agent output, and why it passes/fails — no external trace file dependency.
- **`levelup-specify`**: Now extracts paired eval CDRs alongside directive CDRs from the current session. Pass cases = moments the agent followed the pattern; fail cases = moments the agent violated it.
- **`levelup-init`**: Now extracts paired eval CDRs from codebase patterns. Pass cases = code examples demonstrating the pattern; fail cases = inconsistent implementations from cross-sub-system analysis.
- **`levelup-clarify`**: New evals regression gate (Phase 2a, default ON). Runs existing goldensets from `team-ai-directives/evals/` via LLM calls before accepting CDRs. If accepting a CDR would break existing eval cases → marks as `Blocked (Evals)`. Use `--no-evals-gate` to disable.
- **`levelup-publish`**: New Phase 6 (Eval Goldenset Generation). For eval-type CDRs, writes `evals/{directive-id}/goldset.md` (human-readable) and `goldset.json` (machine-readable) to team-ai-directives. Goldensets are self-contained with inline evidence.
- **`team-repair`**: New `--build-to-delete` mode (Phase 10). Reads all goldensets from `team-ai-directives/evals/`, temporarily removes paired directives, runs goldenset cases against the agent via LLM calls. If model passes 100% without the directive → creates deletion CDR (Harness Decay). Produces a report classifying directives as Delete candidates (100%), Review candidates (80-99%), or Keep (<80%). Implements Factor XII (Build to Delete).
- **12-Factor alignment**: README now documents Factors VII (Verification-First Evals), VIII (Ratchet Effect), and XII (Build to Delete) in the alignment table.

### Removed

- **`levelup-trace` skill**: Removed entirely (directory, scripts, SKILL.md). The skill generated a session trace file (`.adlc/drafts/trace.md`) for levelup-specify to consume. Since levelup-specify now reviews the current session directly (the agent observes what it did), the trace file is unnecessary. Eval CDRs are built from session memory, not from trace files.
- **Trace publication from `levelup-publish`**: Phase 6 (Session Trace Publication) removed. Traces are no longer copied to `team-ai-directives/traces/`. The goldenset is self-contained — it carries extracted evidence inline. `--skip-trace` flag removed.
- **`traces/` directory from team-ai-directives output layout**: No longer populated. Replaced by `evals/` directory for directive compliance goldensets.

### Changed

- **`levelup-specify`**: No longer depends on a trace file. Reviews the current session directly. Description and workflow updated. Setup scripts no longer output `TRACE_FILE`.
- **`levelup-publish`**: Setup scripts no longer output `TRACE_FILE` or `TRACE_EXISTS`. Outline updated: Phase 6 is now Eval Goldenset Generation (was Session Trace Publication). Summary table includes Evals instead of Traces.
- **`team-helpers.sh` / `team-helpers.ps1`**: AGENTS.md template updated — `traces/` directory listing replaced with `evals/` (directive compliance goldensets).
- **README.md**: LevelUp workflow diagrams updated (removed levelup-trace step). Skill listings updated. Output file layout updated. 12-Factor alignment table updated.

### Breaking Changes

- **`levelup-trace` removed**: Any automation or scripts referencing `/levelup-trace` will fail. The CDR lifecycle is now: `levelup-specify → levelup-clarify → levelup-publish → team-repair`.
- **`--skip-trace` flag removed from `levelup-publish`**: Scripts passing this flag will get an unknown-flag warning.
- **`traces/` directory no longer populated in team-ai-directives**: Existing `traces/` directories can be deleted; goldensets are self-contained.

## [0.11.1] - 2026-07-23

### Fixed

- **`team-discover` (plan-mode regression)**: v0.11.0 made every invocation persist `.adlc/drafts/team-context.md`, which broke read-only / plan-mode sessions (the skill would attempt a forbidden file write). Restored a no-write fallback: if `$ARGUMENTS` contains `--no-write` **or** the session is in plan mode / any read-only phase (a system reminder bars file writes), discovery runs inline — the table and `search_metadata` are still produced, only persistence is skipped. Build-mode sessions still persist per prompt (delta-aware). Updated Modes, Step 6, Red Flags, and Verification.
- **`team-boot` (hollow-trigger hardening)**: strengthened Step 5 into an **output contract** — the visible response MUST contain the `team-discover` table and `search_metadata` line before the task response; if either is absent, discovery did not run and must be executed. Addresses a session-trace defect where `team-discover` was invoked but its Core Process never executed (no table produced), yet the agent proceeded. Added a matching Red Flag and updated Verification item 5. Step 4 now notes that plan mode runs discovery inline (no file writes).

## [0.11.0] - 2026-07-23

### Changed

- **`team-boot`**: Step 4 retitled "Run Discovery" — `team-discover` is now invoked on **every prompt** (specify, plan, implement, question, debugging, chat) with no spec/plan gate and no continuation exemption. Reverses the 0.10.0 phase-gated design, where discovery ran only on spec/plan prompts and other prompts referenced the persisted `team-context.md`. A session trace showed follow-up implementation prompts like "fix the help message" skipping discovery entirely (the model treated them as "direct continuation" and skipped `team-boot`, and `team-discover` has no standalone trigger for plain follow-ups). The acknowledgment (Step 5) must now appear in the **visible response**, not only in reasoning. Full bootstrap (constitution + PDR/ADR indexes) still happens once per session; subsequent prompts skip Steps 1–3 but always run Steps 4–5.
- **`team-discover`**: lifecycle switched from generate-then-reference (0.10.0) to **regenerate-per-prompt**. Runs on every user prompt (auto-invoked by `team-boot`) and persists `.adlc/drafts/team-context.md` each run; same-feature repeats are delta-aware, different features reset. Frontmatter description updated to reflect every-prompt invocation. The `phase` metadata field extended to `specify | plan | implement | chat | manual` (informational).

### Fixed

- **`team-discover`**: added an execution-contract red flag — loading this SKILL.md is not discovery; the run is incomplete until the Discovered Team Context table and `search_metadata` exist, and matches must never be fabricated. Addresses a session-trace defect where `team-discover` was invoked but its Core Process was never executed (no index read, no table produced), yet "discovery matches" were reported in reasoning.

## [0.10.0] - 2026-07-23

### Added

- **New skill: `mission-brief`** — mission-driven SDD orchestrator, detached from spec-kit. Takes a feature description, structures it into a Mission Brief (goal, constraints, success criteria), generates an ordered step list with prompts that trigger installed SDD skills via model invocation or command-file discovery, and walks those steps to converged implementation. No YAML workflow files, no per-framework profiles — step prompts use canonical SDD terminology (specify, plan, implement, converge) that works with any installed skill set (addyosmani/agent-skills, mattpocock/skills, superpowers, openspec, agentic-* presets, or custom). Supports 30+ agents via externalized command discovery (`references/agent-integrations.md`). Sync (default, gated inline) / `--async` (forces ungated, checkpoint across sessions via `.adlc/workflow/.mission-state.json`) / `mission-brief --resume` (explicit resume; fresh `mission-brief` asks before clobbering an interrupted state). Keeps supervision modes, do-while converge loop, circuit breaker, converge-independence hint, spec-correction routing (config-gated), per-step model tiers (optional `models: {strong, fast}`), and `iterations.md` + `mission-log.json` audit trail. Replaces the earlier `mission` skill (removed).

### Changed

- **`team-discover`**: persists `.adlc/drafts/team-context.md` on every run (skill, model-triggered, or manual) instead of no-write inline-only for skill invocations. New lifecycle contract: discovery runs only during spec/plan phases; all other prompts reference the persisted file. `team-context.md` carries a metadata header (`feature`/`phase`/`generated`); same-feature re-runs are delta-aware, different-feature re-runs reset. Removed spec-kit hook machinery (`before_specify`/`before_plan`/`before_implement`, `SPECIFY_*` env vars, `specs/` feature dirs) — single canonical location `.adlc/drafts/team-context.md`.
- **`team-boot`**: Step 4 renamed to "Reference or Run Team Context" — the model assesses each prompt: spec/plan/design requests invoke `team-discover` (persist), everything else references the existing `team-context.md`. Full bootstrap (constitution + PDR/ADR indexes) happens once per session; subsequent prompts skip Steps 1–3 but always run Step 4.
- **`team-skills`**: new `--all` mode installs every `default` and `external` skill (skipping `blocked` and already-installed). Dropped the `team-` prefix convention — skills install under their original names with unchanged frontmatter. Fixed stale category table to match schema v2.0.0 (`default`/`external`/`blocked`).
- **`team-setup`**: Post-Setup step 4 offers to install team skills from `.skills.json` via `/team-skills --all` (skip on empty manifest or `auto_install_default: false`). Mode 4 reports installed-vs-missing and offers the same. Mode 3 scaffold `.skills.json` now uses the real schema v2.0.0 shape (`version`/`source`/`description`/`default`/`external`/`blocked`/`policy`). Scrubbed spec-kit references (`specify init`, `update-agent-context.sh`, `agent-context` extension).

### Security

- **`team-setup` (Mode 2)**: fixed command-injection vulnerability — `team_ai_directive` path is now passed to Python via the environment (`os.environ`), not interpolated into Python source. Added an Input Validation section covering all modes: paths, team names, and clone URLs are validated before interpolation into shell commands.
- **`team-setup` (Mode 1)**: clone URLs must use `https://`; `file://`/`ssh://`/other schemes are rejected unless explicitly confirmed.
- **`team-setup` (all modes)**: user-supplied paths and team names are validated for shell metacharacters before use in `mkdir`/`git clone`/`git commit`/heredocs.

### Fixed

- Scrubbed spec-kit operational references from `team-skills`, `team-repair`, `team-helpers.sh`/`.ps1`, and `architect-implement` (`specify init` → `/team-setup`; `before_plan` hook mention removed). Explanatory spec-kit comparisons in `team-constitution`, `levelup-*`, and `workflow/mission-brief` left intact.

### Changed (MADR Alignment)

- **Architect ADRs aligned to [MADR 3.0.0](https://adr.github.io/madr/)**: `adr-template.md` rewritten across all 5 architect skills (specify/init/clarify/implement/analyze). Added YAML frontmatter (status, date, decision-makers, consulted, informed, sub-system, superseded-by — MADR-0013); H1 title (no numbers in headings — MADR-0002); explicit Considered Options list; Decision Outcome + Consequences (Good/Bad/Neutral, MADR v3.0.0 merged) + Confirmation; Pros and Cons of the Options with per-option Good/Bad/Neutral arguments (MADR-0014); More Information; links between ADRs (MADR-0009); asterisk list markers (MADR-0011); `rejected` status (MADR-0008).
- **Project extensions retained**: `sub-system` frontmatter field (MADR-0010 categories equivalent); `discovered` status (brownfield reverse-engineering via `/architect-init`); Constitution Alignment + Related ADRs sections.
- **Filename convention**: `ADR-{NNN}.md` kept (MADR-0005 explicitly permits other patterns); stable numeric ID used by `adr.md` index, supersession refs, and architect skills.
- **`setup-architect.sh`** (all 5 copies): `generate_adr_index` now parses MADR frontmatter + H1 title via new `parse_fm_field`/`parse_fm_title` helpers instead of prose `### Status`/`### Date`/`### Owner`/`### Sub-System` sections. Index column renamed `Owner` → `Decision Makers` (populated from `decision-makers` frontmatter). Sub-system extraction in view generation also reads frontmatter.
- **`setup-architect.ps1`** (all 5 copies): fixed stale monolith `adr.md` path assumptions — ADR count now uses `Get-ChildItem -Filter "ADR-*.md"` (was `Get-Content $adrDir -Raw` on a directory + `^## ADR-` regex that no longer matches the H1 title format). Sub-system extraction reads the generated `adr.md` index file.
- **`architect-specify/SKILL.md` + `architect-init/SKILL.md`**: ADR Format examples updated to MADR frontmatter + sections.

## [0.9.1] - 2026-07-22

### Changed

- **Moved `product-*` and `architect-*` skills** from `skills/team/` to `skills/workflow/` — product and architecture skills now live in their own top-level directory parallel to `team/`. Skill names, frontmatter, and command references unchanged. Re-install required: `npx skills add tikalk/adlc-team-skills`.
- **README.md** rewritten to mattpocock/skills style: problem-first quickstart, 12-factor-oriented rationale sections, reference with user-invoked/model-invoked split, collapsible details for output layout, OKF compliance, workflows, and 12-factor alignment.
- **`team-boot`** no longer falls back to `.adlc/drafts/` for PDR/ADR indexes — accepted (memory) decisions only. PDR: memory → legacy PRD.md heading skim → none. ADR: memory → none.

## [0.9.0] - 2026-07-22

### Added

- **New skill: `team-constitution`** — interactively create or amend the team constitution in team-ai-directives. Detects the scaffold placeholder ("No team-wide principles defined yet") for create mode, or reviews existing principles in amend mode. Ports the interactive elicitation flow from spec-kit's `spec.constitution` without the SDD machinery (no hooks, no template tokens, no template propagation). Output uses the established team format: OKF frontmatter + numbered principles + lightweight Governance section; versioning is git history, not semantic version stamps.
- **PDR/ADR index loading in `team-boot`**: new Step 3 (Load Product & Architecture Context) reads `.adlc/memory/pdr/pdr.md` and `.adlc/memory/adr/adr.md` (drafts fallback) for awareness-level product/architecture context. Legacy fallback: heading-level skim of monolithic `PRD.md` when no PDR index exists. Full PRD/AD bodies and individual PDR/ADR records are never loaded during boot.
- **PDR/ADR matching in `team-discover`**: new Step 3b (Load Project Decision Indexes) matches project PDRs and ADRs against the feature context alongside team CDR matching. Output table gains `Type: PDR` / `Type: ADR` rows; High-relevance records load inline bodies; `search_metadata` reports per-source counts.
- Setup scripts for `team-constitution` (bash + PowerShell) outputting `CONSTITUTION_STATE` (`missing`|`placeholder`|`populated`), `TD_IS_GIT`, `TD_CLEAN`.
- **Four-layer milestone model** in `product-roadmap`: tracks Decision (PDR status) + Execution (live issue states via MCP) + Evidence (code-vs-PDR verification) + Gates (milestone acceptance criteria). A milestone is "live" only when all four layers are green.
- **Issue-driven progress**: PDRs can carry `### Issues` sections with full URLs. Roadmap queries live issue states via MCP tools (GitHub / GitLab / Jira / Linear) with CLI fallback and graceful degradation. Optional `### Tracker Milestone` link pulls native tracker progress directly.
- **Code-vs-PDR verification** (init concept): PDRs can carry `### Evidence` sections with code paths/symbols. Roadmap verifies paths exist (Mode A: explicit). Fallback to heuristic directory detection (Mode B: init-style). Missing evidence on "Completed" items triggers done-means warnings with hand-off suggestion to `/product.init`.
- **Gate model**: Milestone PDRs can declare `### Gates` tables (type: engineering/sign-off/time, owner, criterion, status, evidence). Roadmap rolls up gate states; `--update` blocks milestone completion when gates are pending.
- **Done-means warnings**: Milestone PDRs carry a `### Done Means` field defining what "live" means explicitly. Roadmap warns when layers disagree with the claimed completion state.
- PDR template updated: `### Issues`, `### Evidence`, `### Gates`, `### Done Means`, `### Tracker Milestone` fields added to `pdr-file-template.md`.
- `product-implement` PRD §11 gains `### 11.2 Milestone Gates & Progress` subsection.

### Changed

- `team-boot`: steps renumbered (Run Discovery → Step 4, Acknowledge → Step 5); acknowledgment now reports index entry counts; description, verification, and red flags updated for decision-record loading.
- `team-discover`: description, output table docs, and verification updated for PDR/ADR matching.
- `team-setup` Mode 3: scaffold follow-up now directs the user to run `/team-constitution` to fill the placeholder constitution; file table notes the placeholder's purpose.
- `team-helpers.sh` / `.ps1`: team AI directives AGENTS.md templates (scaffold + agents-only) now list the `traces/` directory.
- README: Team Directives table (5 → 6 skills), `team-boot`/`team-discover` row updates, skill count fix (22 skills), Output section gains memory-scope PDR/ADR index entries.
- `product-roadmap` description updated to reflect four-layer tracking model.
- `product-roadmap` `--update` semantics: blocks on pending issues, missing evidence, or pending gates unless explicit override.
- Backward compatible: PDRs without gates/issues/evidence work as before (reported with hints to adopt the new fields).

### Fixed

- CHANGELOG duplicate `## [0.8.0]` section — the Product skills entry is now correctly numbered `## [0.8.1]`.

## [0.8.1] - 2026-07-22

### Added

- `levelup-publish` now publishes the session trace to the team AI directives alongside context modules and skills. The trace is copied from `.adlc/drafts/trace.md` to `traces/{BRANCH}.md` in the team AI directives, following the `spec.trace` branch-based naming convention.
- `--skip-trace` flag on `levelup-publish` to opt out of trace publication (useful for the brownfield `levelup-init` path where no implementation session exists).
- If no trace exists when `levelup-publish` runs, it invokes `/levelup-trace` to generate one before publishing.
- New Phase 6 (Session Trace Publication) in `levelup-publish` — phases renumbered (6→7→8→9→10→11).
- `traces/` directory in the team AI directives output.
- `TRACE_FILE` and `TRACE_EXISTS` fields in `setup-levelup-publish.sh` / `.ps1` JSON output.

### Changed

- `levelup-publish` description updated to mention session trace publication.
- `levelup-publish` commit message template now includes the trace path.
- `levelup-publish` summary report includes a Traces row in the Artifacts Created table.
- `levelup-publish` verification checklist includes trace publication check.
- README LevelUp skills table and team AI directives output section updated to reflect trace publication.

## [0.8.0] - 2026-07-22

### Added

- **6 new Product skills** under `skills/workflow/product-*`: `product-init`, `product-specify`, `product-clarify`, `product-implement`, `product-analyze`, `product-roadmap`. Ported from `agentic-sdlc-spec-kit/extensions/product/` with all spec-kit dependencies removed.
- **PDR individual-file format**: PDRs are now stored as individual `PDR-{NNN}.md` files in `.adlc/drafts/pdr/` (mirroring architect ADR and levelup CDR patterns), with an auto-generated `pdr.md` index. Accepted PDRs are promoted to `.adlc/memory/pdr/` on implement.
- Product templates: `pdr-file-template.md`, `prd-template.md`, 15 section templates, 3 subagent prompt templates — all under `skills/workflow/product-templates/` and `skills/workflow/product-implement/templates/`.
- Validation scripts: `validate-pdr.sh` and `validate-prd.sh` under `product-implement/scripts/bash/`.
- README: new Product / PDR Lifecycle section, updated 12-Factor table (Factor III added), updated Output section with PDR/PRD paths, full lifecycle diagram.

### Changed

- **Moved `architect-*` skills** from `skills/architect/` to `skills/team/` — all guardrails and directive lifecycles now live in one group. Skill names unchanged; no user action required.
- `product-implement` PDR lifecycle: Accepted PDRs are **moved** from `.adlc/drafts/pdr/` to `.adlc/memory/pdr/` (was: copied to monolithic `.specify/memory/pdr.md`).
- `product-roadmap`: milestone tracking derived from PDR status fields only (feature-spec reading from `specs/*/` removed).

### Removed

- `product-validate` (feature-spec validation against PRD) — purpose disappears when stripping feature-spec reading; PDR↔PRD consistency covered by `product-analyze`.
- `product-link` (PDR linker for spec-kit hooks) — existed only to feed the `before_specify` hook.
- `extension.yml` — spec-kit extension manifest; not needed in Agent Skills format.
- All `.specify/` paths → `.adlc/`, all `/spec.specify` references removed, all hook references removed.

## [0.7.0] - 2026-07-22

### Added

- **OKF compliance**: Generated context modules now include OKF v0.1 fields (`resource`, `tags`, `timestamp`) alongside custom fields in YAML frontmatter.
- `team-repair` now generates OKF-compliant `index.md` (progressive disclosure) and `log.md` (chronological change history) per context module directory (`rules/`, `personas/`, `examples/`).
- `team-setup` scaffold now includes OKF `index.md` files for each context module directory (14 files instead of 10).
- `team-helpers.sh` and `team-helpers.ps1` scaffold templates updated with OKF frontmatter and index.md files.
- OKF compliance section in README.

### Changed

- `levelup-publish` frontmatter template now generates OKF fields: `resource` (relative path), `tags` (context type), `timestamp` (ISO 8601 datetime).
- `team-repair` output section updated to include index.md/log.md generation (was 9 phases, now 10).
- `team-repair` summary report includes OKF index/log generation counts.
- `team-repair` repair targets table includes OKF index.md and log.md targets.
- `team-repair` freshness phase now updates `timestamp` field alongside `verified`.
- Scaffold file count: 10 → 14 (4 new index.md files).

## [0.6.0] - 2026-07-21

### Added

- New skill: `levelup-trace` — generates a session execution trace from the current agent session (not from spec-kit artifacts). Captures what the agent did, decisions made, files changed, and reusable patterns. Output: `.adlc/drafts/trace.md`.

### Changed

- **Renamed** `levelup-implement` → `levelup-publish` to clarify its purpose (publishing CDRs to the team AI directives, not implementing features).
- **Decoupled `levelup-specify` from spec-kit**: primary source is now the session trace (from `levelup-trace`) or direct session review. Removed all spec-kit artifact reading (`spec.md`, `plan.md`, `tasks.md`, `specs/` directory search). No spec-kit dependency.
- `levelup-specify` setup scripts no longer search for feature directories or spec-kit artifacts.
- `levelup-specify` setup scripts now output `TRACE_FILE` path (`.adlc/drafts/trace.md`).
- CDR lifecycle updated: `levelup-trace → levelup-specify → levelup-clarify → levelup-publish`.
- README updated: 5 LevelUp skills (was 4), session-based workflow, renamed references.

### Removed

- `levelup-specify` no longer reads `specs/{feature}/spec.md`, `plan.md`, `tasks.md`, or `tasks_meta.json`.
- `levelup-specify` setup scripts no longer detect feature directories or search `specs/` subdirectories.
- `--feature NAME` flag removed from `levelup-specify` (no longer needed — session-based, not feature-artifact-based).

## [0.5.1] - 2026-07-21

### Changed

- Default team-ai-directive path changed from `.adlc/team-ai-directives` to `team-ai-directives` (repo root) across all scripts, helpers, and SKILL.md files.
- `team-setup` Mode 1 clone default destination: `./.adlc/team-ai-directives` → `./team-ai-directives`.
- `team-setup` Mode 3 scaffold default: "current directory" → `./team-ai-directives`.

### Added

- `levelup-specify` Phase 6 Summary now includes a prominent **Handover** section with handoff JSON context, directing the agent to run `/levelup-clarify` next.

## [0.5.0] - 2026-07-21

### Fixed

- **Critical**: All 4 levelup setup scripts (`setup-levelup-{specify,clarify,implement,init}.sh`) are now self-contained — no dependency on the missing `levelup-helpers.sh`. Inline path resolution, CDR numbering, and grep logic.
- **Critical**: CDR format changed from two-line fields (`### Status\n**Accepted**`) to single-line (`### Status: **Accepted**`). All grep patterns updated to match.
- **Critical**: Fixed `regenerate_cdr_index` in `levelup-helpers.sh` to extract fields from single-line format; added `|| true` to prevent `set -e` exit on missing optional fields.
- `team-setup` Mode 3 now runs `git init` + initial commit, enabling `/levelup-implement` branch/commit/PR flow.
- `levelup-helpers.sh` team-helpers path now tries multiple candidate paths (source repo + installed flat layout).
- Fixed `set -euo pipefail` crash when no CDR files exist (ls/grep return non-zero on no matches).
- Fixed wrong script paths in SKILL.md files (`skills/levelup/...` → `scripts/bash/...` relative to skill base dir).

### Changed

- Standardized all parameter naming to `TEAM_AI_DIRECTIVE` (env var), `team_ai_directive` (JSON field), `$TeamAiDirective` (PowerShell variable), `resolve_team_ai_directive` (bash function). Removed `ADLC_` prefix, made singular. 0 old-pattern refs remain.
- Replaced `levelup-helpers.sh --index` references in SKILL.md with inline index generation instructions.
- Replaced `levelup-helpers.sh --signal-gate` reference with inline 4-criteria semantic evaluation.
- `levelup-implement` Phase 9: added git decision tree (Case A: git repo with remote/`gh`/no-remote fallbacks; Case B: not git repo with `git init` or write-only options).
- `levelup-clarify`: added option D ("Accept all remaining") for bulk accept.
- `levelup-specify`: feature detection now searches `{REPO_ROOT}/specs/` and `{REPO_ROOT}/*/specs/` for monorepo layouts.
- Removed unused `{tags}` from `levelup-implement` frontmatter template.
- All PowerShell variables standardized to PascalCase convention.

### Added

- PowerShell setup scripts for all 4 levelup skills (`setup-levelup-{specify,clarify,implement,init}.ps1`).
- Rewritten `team-repair` and `team-skills` PowerShell setup scripts with `TEAM_AI_DIRECTIVE` env var support.
- "12-Factor Alignment" section in README: Factor XI (Directives as Code), Factor XII (Team Capability), Factor IV, IX, X.
- Setup script fallback instructions in all 4 levelup SKILL.md files.
- `git init` verification checkbox and red flag in `team-setup` SKILL.md.
- `TD_IS_GIT` field in `setup-levelup-implement.sh` output.

### Removed

- All `hermes-project` references replaced with generic monorepo language.
- `levelup-helpers.sh` / `team-helpers.sh` dependency removed from all 4 levelup setup scripts.

## [0.4.1] - 2026-07-21

### Changed

- README reorganized: team skills now appear first (Team Directives → LevelUp → Architecture) across intro, Available Skills, Output, and former Usage/Workflows sections.
- Workflow blocks attached under each skill group; standalone `### Workflows` section removed.
- Added "Say" trigger column to each skills table; standalone `### Usage` section removed.
- Removed `## Scripts & Templates` section.

## [0.4.0] - 2026-07-21

### Added

- Four new LevelUp skills under `skills/team/` aligned with the architect-* workflow:
  - `levelup-init` — brownfield CDR discovery from codebase.
  - `levelup-specify` — greenfield CDR extraction from feature implementation context.
  - `levelup-clarify` — interactive review/accept/reject/defer of CDRs.
  - `levelup-implement` — compile accepted CDRs into team-ai-directives artifacts and create a draft PR.
- Shared `levelup-helpers.sh` / `levelup-helpers.ps1` under `skills/team/` — CDR numbering, index generation, signal gate, and rule-conflict scanning.
- CDRs stored as individual files `.adlc/drafts/cdr/CDR-{NNN}.md` with auto-generated `.adlc/drafts/cdr/cdr.md` index.
- `team-repair` conflict scanning and freshness verification (from former `/levelup.validate`).
- `team-repair` flags: `--validate`, `--conflicts`, `--freshness`.

### Changed

- `team-repair` description updated to include conflict scanning and freshness verification.
- `README.md` reorganized with separate LevelUp / CDR Lifecycle section.

## [0.3.0] - 2026-07-20

### Added

- New skill: `team-setup` — interactive team AI directives setup with 4 modes (clone, local path, scaffold, check).
- Shared `team-helpers.sh` / `team-helpers.ps1` — merged path resolution, team AI directives validation, and 11-file scaffold.
- `team-repair` Phase 0: Health Check (7 verification checks) merged from `team-verify`.
- `--health-only` flag on `team-repair`.
- `Configuration` sections documenting `TEAM_AI_DIRECTIVE` env var on all 5 team skills.

### Changed

- `team-skills` → user-invoked (`disable-model-invocation: true`).
- `team-repair` references `team-helpers.sh` instead of `scripts/bash/setup-team.sh`.
- Env var renamed from `SPECIFY_TEAM_DIRECTIVES` → `TEAM_AI_DIRECTIVE`.
- Team skill phases renumbered (Phase 0: Health Check, phases 1-8 for existing repair steps).
- Mode 3 default path changed from `./.adlc/team-ai-directives` to current directory.

### Removed

- `team-curate` — not production ready.
- `team-evolve` — not production ready.
- `team-verify` — merged into `team-repair` as Phase 0.
- `manifest.yml` from scaffold — orphaned metadata from abandoned draft PR #104.

## [0.2.0] - 2026-07-18

### Added

- Seven team-ai-directives skills: `team-boot`, `team-discover`, `team-curate`, `team-evolve`, `team-repair`, `team-skills`, `team-verify`.
- Model-invoked skills (`team-boot`, `team-discover`, `team-skills`) for automatic session bootstrap and context discovery.
- User-invoked skills (`team-curate`, `team-evolve`, `team-repair`, `team-verify`) for CDR lifecycle management.
- Bundled `setup-team.sh` and `setup-team.ps1` scripts in `team-repair` and `team-skills`.
- Unified `{TEAM_DIRECTIVES}` variable naming across all team skills.
- 12-Factor Alignment notes on each skill (Factor XI: Directives as Code, Factor XII: Team Capability).
- Common Rationalizations and Red Flags sections on all team skills.

### Changed

- `.specify/` → `.adlc/` across all team skills and scripts.

## [0.1.0] - 2026-07-17

### Added

- Initial externalization of architect extension capabilities into standalone Agent Skills.
- Five user-invoked architecture skills: `architect-init`, `architect-specify`, `architect-clarify`, `architect-implement`, `architect-analyze`.
- Bundled bash and PowerShell setup scripts and ADR/AD view templates.
- `npx skills add tikalk/adlc-team-skills` installation support.
