# Layers 3–5 Interface Contracts (Sprint 0 Freeze)

> **For agentic workers:** This document freezes the shared interfaces the three
> parallel lane plans build against. It is binding: lane plans argue from it, and
> schema changes require lane-sync approval.

**Goal:** One page of frozen contracts so Layer 3 (memory-context), Layer 4 (graph federation), and Layer 5 (memory-guard) can be built in parallel without merge-time surprises.

**Spec:** `docs/superpowers/specs/2026-11-29-memory-system-improvement-design.md` sections 6.3, 6.4, 6.5

## Contract 1 — `memory-graph.json` schema (Layer 4 produces, Layer 3 consumes)

- File location: `<repo>/docs/memory/graph/memory-graph.json` (committed; `graph.json` caches stay gitignored in `.adlc/graphify-cache/`).
- Top-level shape:

```json
{
  "okf_version": "0.3",
  "repo": "<repo-name>",
  "records": [
    {
      "id": "ADR-<slug>",
      "family": "adr|pdr|chdr|cdr",
      "sub_system": "<sub-system>",
      "status": "accepted|stable|...",
      "repos": ["<repo-name>"],
      "paths": ["<repo-relative-glob>"],
      "symbols": ["<backticked-ref-from-body>"]
    }
  ],
  "communities": [{ "id": 0, "label": "...", "node_ids": ["..."] }]
}
```

- Deterministic compiler output (same inputs → byte-identical file; no timestamps).
- Layer 3 must treat absence as empty stream 2 (graceful degradation), never error.

## Contract 2 — `memory-context` CLI (Layer 3 produces, boots consume)

```
memory-context.{sh,ps1} [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]
  [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]
  [--sync-graph] [--budget <bytes>] [--json]
```

- Fuses 3 streams via RRF (`k=60`) + authority weights (accepted ADR/CDR > ChDR > wiki).
- Emits one fenced brief: `<!-- adlc:untrusted-memory:start -->` … `<!-- adlc:untrusted-memory:end -->`; trusted instructions stay outside.
- L0 (use_when ≤256 B, cover all matches) → L1 (≤500 B prose, top matches) → L2 (full body only if it fits whole).
- `--json` emits structured matches for tests; default emits the fenced brief.
- Exit 0 with empty brief when the store has no matches — never non-zero on empty.

## Contract 3 — compiled policy bundle `docs/memory/policies/memory-guard.yml` (Layers 2/3 author via `x-adlc-policy`, Layer 5 enforces)

- Compiled by `memory-index` from `x-adlc-policy` frontmatter clauses; never hand-edited.
- Clause shape:

```yaml
version: 1
clauses:
  - id: deny-accepted-record-writes-unattended
    match: { path_glob: "docs/memory/{adr,pdr,chdr,cdr}/**", attended: false, tool: "write|edit" }
    action: deny
    reason: "Accepted records are immutable in unattended runs (Constitution #6)"
    record: "<source OKF record id>"
  - id: allow-clarify-promotion
    match: { command_glob: "*move_adr*", attended: true }
    action: allow
```

- `action: deny|allow|warn`; `mode` (log-only/enforce) lives in `.hooks.json`, not here.
- Guard denial output (stdout, one line JSON): `{"decision":"deny","reason":"...","record":"..."}`.
- Failure modes: guard crash/timeout ⇒ fail-closed unattended, fail-open-with-warning attended (in `enforce` mode).

## Merge & test conventions

- All three lanes: Bash + PowerShell lockstep, zero Python under `skills/`, `pytest tests/unit/` green per lane.
- Lane A (L3) merges first, then B, then C; each rebases on main before opening its PR.
- Shared-file touches limited to: `skills/memory/memory-tools/SKILL.md` registration table, `tests/unit/` additions.
