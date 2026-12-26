# Layer 3 Implementation Plan — memory-context, memory-boot, L0/L1/L2 Packing & Golden-Set Eval

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship Layer 3 of the memory system: `memory-context` retrieval (RRF + BM25 + L0/L1/L2 packer), `memory-boot` class boot, `.adlc/handoff.md` regeneration, and `memory-eval` with a golden set.

**Architecture:** `memory-context.{sh,ps1}` is the single retrieval engine: three keyless streams (sub-system `use_when` lines, `memory-graph.json` slice, cross-sub-system BM25) fused by RRF k=60, packed coverage-first into a fenced brief. `memory-boot` calls it once. `memory-eval` measures recall@k against a labeled golden set before any tuning.

**Tech Stack:** Pure Bash + PowerShell (zero Python under `skills/`), awk/jq; pytest for the test matrix; no LLM calls (deterministic only).

**Spec:** `docs/superpowers/specs/2026-11-29-memory-system-improvement-design.md` §6.3 · **Contracts:** `docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md`

## Global Constraints

- Bash + PowerShell lockstep; zero `.py` files under `skills/` (enforced by `test_no_python_runtime_scripts.py`).
- JSON emission only via `jq -n` (enforced by `test_no_unescaped_json_builders`).
- No `[[`-bracket record-ID citations in prose (enforced by `test_no_record_id_citations.py`).
- All scripts registered in `skills/memory/memory-tools/SKILL.md` script table.
- Empty store ⇒ exit 0 with empty brief; never non-zero on empty.
- Every file compiled or emitted must be byte-deterministic (no timestamps, no locale).

## Review Focus

- Empty/missing `memory-graph.json` — Layer 3 must degrade to streams 1+3 silently, never error or print a stack (test pins this).
- Unicode/multibyte `use_when` lines — byte-budget clamps must not split a UTF-8 codepoint (test pins this).
- Duplicate records matching one query (same record in stream 1 and stream 3) — RRF must dedupe by record id, listing it once (test pins this).
- Fence escaping — a record body containing `-->` or a nested fence must not break the untrusted-memory fence (test pins this).
- `--budget` exhaustion — packer must truncate by dropping whole records (L2 first, then L1), never mid-body, and still emit the omitted-pointer reserve (test pins this).

---

### Task 1: `mc_bm25` scoring helper (stream 3 engine)

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-context.sh`
- Create: `skills/memory/memory-tools/scripts/powershell/memory-context.ps1`
- Test: `tests/unit/test_memory_context.py`

**Interfaces:**
- Consumes: `mc_resolve_memory_root` from `memory-core.sh` (existing); `source memory-core.sh` pattern from `memory-stats.sh`.
- Produces: `mc_bm25 "<query>" <index-file>` → prints `record_id<TAB>score` lines, descending; `mc_tokenise` internal helper. PowerShell twin: `Get-McBm25`.

- [ ] **Step 1: Write the failing test** — pytest parametrized: query "promotion" over a fixture index with 3 records containing the word 0/1/2 times asserts descending scores and exact top id.

- [ ] **Step 2: Run** `pytest tests/unit/test_memory_context.py -k bm25 -v` — expect FAIL (script absent).

- [ ] **Step 3: Implement** BM25 (k1=1.5, b=0.75) over a prebuilt `id<TAB>text` TSV index; tokenize on `[[:alnum:]_]+` lowercased.

- [ ] **Step 4: Run** — expect PASS. Then `pwsh -NoProfile` twin test for identical ordering.

- [ ] **Step 5: Commit** `feat(memory-context): BM25 stream-3 scorer`.

### Task 2: RRF fusion + 3-stream reader

**Files:**
- Modify: `skills/memory/memory-tools/scripts/bash/memory-context.sh` (append)
- Modify: `skills/memory/memory-tools/scripts/powershell/memory-context.ps1` (append)
- Test: `tests/unit/test_memory_context.py` (append)

**Interfaces:**
- Consumes: Task 1 `mc_bm25`; `memory-graph.json` per Contract 1 (absent ⇒ skip stream 2).
- Produces: `mc_rrf <stream1-file> <stream2-file> <stream3-file>` → fused `id<TAB>score` (RRF k=60, authority weights accepted-ADR/CDR ×1.2, ChDR ×1.0, wiki ×0.8), deduped by id keeping best score.

- [ ] **Step 1: Failing test** — two streams rank the same record differently; assert single fused row with correct RRF sum; a duplicate-id case asserts one output row.
- [ ] **Step 2: Run — FAIL.** **Step 3: Implement RRF + stream readers** (stream 1: `use_when` lines from `<sub-system>/index.md` where sub-system chosen by `--sub-system` or first arg; stream 2: `memory-graph.json` paths filter; stream 3: Task 1). **Step 4: PASS both shells.** **Step 5: Commit** `feat(memory-context): RRF fusion of three streams`.

### Task 3: L0/L1/L2 coverage-first packer + fence

**Files:**
- Modify: same two scripts (append)
- Test: `tests/unit/test_memory_context.py` (append)

**Interfaces:**
- Consumes: Task 2 fused ranking; record files under `<memory_root>/<family>/<sub-system>/`.
- Produces: `mc_pack <fused-file> --budget <bytes>` → fenced brief text (Contract 2 fence markers, L0 ≤256 B/record `use_when`, L1 ≤500 B prose, L2 whole body; crowded-family compression at ≥4 L0 siblings; omitted-pointer reserve at end).

- [ ] **Step 1: Failing tests** — (a) 10 matches, budget fits only L0: assert all 10 L0 lines present, no L1; (b) `-->` in body: assert fence intact; (c) multibyte clamp: assert no broken codepoint.
- [ ] **Step 2: FAIL.** **Step 3: Implement packer** (whole-record drop on overflow; pointer reserve). **Step 4: PASS.** **Step 5: Commit** `feat(memory-context): coverage-first L0/L1/L2 packer with untrusted fence`.

### Task 4: CLI surface + `--sync-graph` no-op-ready wiring

**Files:**
- Modify: same two scripts (arg parsing, main)
- Modify: `skills/memory/memory-tools/SKILL.md` (register script rows)
- Test: `tests/unit/test_memory_context.py` (append)

**Interfaces:**
- Produces: full Contract 2 CLI; `--json` emits `{"matches":[{id,family,sub_system,score}...],"brief":"..."}` via `jq -n`; `--sync-graph` present, syncing `memory-graph.json` from `docs/memory/graph/` when present (Layer 4 fills it later; absent is fine).

- [ ] **Step 1: Failing tests** — `--help` lists all flags; empty store exits 0 with empty brief; `--json` parses and round-trips. **Step 2: FAIL.** **Step 3: Implement.** **Step 4: PASS.** **Step 5: Commit** `feat(memory-context): CLI surface, JSON mode, graph-sync wiring`.

### Task 5: `memory-boot` class boot

**Files:**
- Create: `skills/memory/memory-boot/SKILL.md`
- Modify: `skills/team/team-boot/SKILL.md` (add Class Boots table row: `memory-boot` | memory brief (`memory-context`) | codebase orientation; cross-repo navigation; file-scoped governing rules; cross-harness resume | read-only — no capture)
- Test: `tests/unit/test_memory_boot.py`

**Interfaces:**
- Consumes: `memory-context` CLI (Task 4).
- Produces: SKILL.md defining on-demand invocation, output contract (Facts vs Policy vs Handoff sections), absent-context fallback line; no script of its own (delegates to `memory-context`).

- [ ] **Step 1: Failing test** — parse SKILL.md: has description, trigger list, output contract with the three sections, "read-only" capture column. **Step 2: FAIL.** **Step 3: Write SKILL.md** following `architect-boot/SKILL.md` structure. **Step 4: PASS.** **Step 5: Commit** `feat(memory-boot): on-demand orientation class boot`.

### Task 6: `.adlc/handoff.md` regeneration (`memory-handoff.{sh,ps1}`)

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-handoff.sh` (+ ps1 twin)
- Test: `tests/unit/test_memory_handoff.py`

**Interfaces:**
- Produces: `memory-handoff --regen` reading git status, current branch/HEAD, modified `docs/memory/` state → writes gitignored `.adlc/handoff.md` with sections Task / Touched Files / Open Decisions / HEAD / Links; never summarizes prior handoff (always regenerates from authoritative state).

- [ ] **Step 1: Failing test** — in a fixture repo with 2 modified files, run regen; assert file has 5 sections, correct HEAD, both files, and a second run overwrites byte-identically. **Step 2: FAIL.** **Step 3: Implement** (+ add `.adlc/handoff.md` to `.gitignore`). **Step 4: PASS.** **Step 5: Commit** `feat(memory-handoff): authoritative working-state regeneration`.

### Task 7: `memory-eval` + golden set

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-eval.sh` (+ ps1)
- Create: `docs/memory/evals/retrieval-golden-set.yml` (30+ labeled queries against current workspace store)
- Test: `tests/unit/test_memory_eval.py`

**Interfaces:**
- Consumes: `memory-context --json` (Task 4).
- Produces: `memory-eval --queries <yml> --k 5` → recall@k / precision table per query; exit 1 if any recall@5 < 0.5; golden set format: `- q: "..."; expect: [ADR-..., PDR-...]`.

- [ ] **Step 1: Failing test** — 3-query fixture golden set, one query designed to fail, assert exit 1 and reported miss. **Step 2: FAIL.** **Step 3: Implement eval; author 30 golden queries** by sampling real records across all sub-systems. **Step 4: PASS + run against real store, all recall@5 ≥ 0.5.** **Step 5: Commit** `feat(memory-eval): retrieval golden set harness`.

### Task 8: Lane integration gate

- [ ] **Step 1:** Run full `pytest tests/unit/ -q` — expect all green including pre-existing suites.
- [ ] **Step 2:** `bash scripts/acceptance-test.sh` (Tier 1) — expect PASS.
- [ ] **Step 3:** Rebase on `main`, push branch, open PR citing this plan + contracts doc.
