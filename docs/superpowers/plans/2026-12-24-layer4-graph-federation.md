# Layer 4 Implementation Plan — Per-Repo Graphify & Federated Workspace Index

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship Layer 4: per-repo Graphify output under `docs/memory/graph/`, the deterministic `memory-graph.json` decision overlay, and the federated `workspace-index.md` with cross-repo bridges/seams/drift alerts.

**Architecture:** `memory-graph-sync.{sh,ps1}` shells out to the existing `graphify` tool per repo (incremental `graphify update`, zero LLM) and compiles `memory-graph.json` per Contract 1 by joining OKF record frontmatter (`repos`/`paths`, backticked refs, `[[wikilinks]]`, `amends`) to graph nodes. `memory-workspace-index.{sh,ps1}` merges per-repo graphs (native `graphify merge-graphs`) then applies the ADLC seam overlay (decision bridges, polyglot seams, drift alerts) and compiles `workspace-index.md`.

**Tech Stack:** Pure Bash + PowerShell; `graphify` CLI (pre-existing); `jq`; pytest.

**Spec:** `docs/superpowers/specs/2026-11-29-memory-system-improvement-design.md` §6.4 · **Contracts:** `docs/superpowers/plans/2026-12-24-layers-3-4-5-interface-contracts.md`

## Global Constraints

- `memory-graph.json` byte-deterministic (Contract 1); sorted keys; no timestamps.
- `graph.json` and wiki caches are gitignored (`.adlc/graphify-cache/`); only `memory-graph.json`, `wiki/`, `GRAPH_REPORT.md` are committed.
- `memory-graph.json` compiler never mutates `graph.json`.
- Drift alerts are advisory output only — never block CI.
- Zero `.py` under `skills/`; `jq -n` for JSON emission; pytest green per task.

## Review Focus

- Repo renamed or records moved — overlay compiler must match records by slug, not by path, and emit a `moved` note instead of dropping the record (test pins this).
- Two records claiming the same path glob — both must appear in `records[]`, no silent last-wins (test pins this).
- Malformed `graphify` output (truncated JSON) — sync must fail loudly before writing any partial `memory-graph.json` (test pins this).
- A governing record with `repos: []` (workspace-wide) — must attach to all repos in the merge, not be skipped (test pins this).
- `superseded` records must be excluded from the overlay entirely (test pins this).

---

### Task 1: Record-side scanner (frontmatter → records array)

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-graph-sync.sh` (+ ps1 twin)
- Test: `tests/unit/test_memory_graph_sync.py`

**Interfaces:**
- Consumes: `mc_resolve_memory_root` (memory-core.sh); OKF v0.3 frontmatter conventions.
- Produces: `mg_scan_records <memory_root>` → JSON `records[]` per Contract 1 (id, family, sub_system, status, repos, paths, symbols from backticked refs in body, excluding `superseded`).

- [ ] **Step 1: Failing test** — fixture store with an accepted ADR (paths frontmatter + backticked file ref in body), a `superseded` ADR (asserted absent), and a workspace-wide record (`repos: []`). **Step 2: FAIL.** **Step 3: Implement scanner** (awk frontmatter parser consistent with `memory-index`). **Step 4: PASS + ps1 parity.** **Step 5: Commit** `feat(memory-graph-sync): record-side scanner`.

### Task 2: Node-side join + `memory-graph.json` compiler

**Files:**
- Modify: both scripts (append)
- Test: `tests/unit/test_memory_graph_sync.py` (append)

**Interfaces:**
- Consumes: Task 1 records; `graphify` `graph.json` node/edge JSON.
- Produces: `mg_compile_overlay <graph.json> <records.json>` → full Contract 1 `memory-graph.json` (records matched to node ids via path/symbol joins; communities mapped).

- [ ] **Step 1: Failing tests** — fixture graph.json with 2 nodes matching a record's paths glob; assert node_ids attached; malformed graph.json input asserts non-zero exit and no output file written. **Step 2: FAIL.** **Step 3: Implement join** (match by paths glob, then symbol, then wikilink; keep order deterministic). **Step 4: PASS + byte-determinism test (two runs → identical sha256).** **Step 5: Commit** `feat(memory-graph-sync): deterministic decision overlay compiler`.

### Task 3: `--sync-graph` end-to-end + workspace wiring

**Files:**
- Modify: both scripts (main entry)
- Modify: `.gitignore` (workspace + repo level: `.adlc/graphify-cache/`)
- Test: `tests/unit/test_memory_graph_sync.py` (append)

**Interfaces:**
- Produces: `memory-graph-sync --repo <dir>` full pipeline: run `graphify update` (if `graphify` available; else reuse cached `graph.json` with a loud note), compile overlay, write `docs/memory/graph/memory-graph.json`.

- [ ] **Step 1: Failing test** — fixture repo with pre-generated graph.json (no graphify binary needed): sync writes correct overlay + gitignore covers caches. **Step 2: FAIL.** **Step 3: Implement.** **Step 4: PASS.** **Step 5: Commit** `feat(memory-graph-sync): end-to-end sync pipeline`.

### Task 4: Federated workspace index (merge + seam overlay)

**Files:**
- Create: `skills/memory/memory-tools/scripts/bash/memory-workspace-index.sh` (+ ps1)
- Test: `tests/unit/test_memory_workspace_index.py`

**Interfaces:**
- Consumes: per-repo `memory-graph.json` files (Task 3 output across repos).
- Produces: `memory-workspace-index --workspace <dir>` → `.adlc/workspace-graph.json` (repo-prefixed node ids, offset community ids) + `docs/memory/workspace-index.md` with Repo Catalog, Decision-to-Repo Routing Matrix, Cross-Repo Findings (bridges, polyglot seams, drift alerts).

- [ ] **Step 1: Failing tests** — two fixture repo graphs sharing one record id (a cross-repo decision): assert a bridge row; repo A referencing a skill deleted in repo B: assert a drift-alert row; record with `repos: []`: assert attached to both repos. **Step 2: FAIL.** **Step 3: Implement** merge (reuse `graphify merge-graphs` when available, else deterministic jq merge) + overlay in awk. **Step 4: PASS.** **Step 5: Commit** `feat(memory-workspace-index): federated index with bridges, seams, drift alerts`.

### Task 5: Lane integration gate

- [ ] **Step 1:** Full `pytest tests/unit/ -q` green. **Step 2:** Run `memory-graph-sync` against the real `adlc-workspace` repo in a scratch dir; verify overlay attaches ≥20 known records. **Step 3:** Rebase on `main` (after Lane A merged), push, open PR citing plan + contracts.
