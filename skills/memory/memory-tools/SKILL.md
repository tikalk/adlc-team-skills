---
name: memory-tools
description: Use when a memory skill needs deterministic OKF v0.3 index compilation, invariant linting, deduplication checks, or memory/draft statistics via pure Bash and PowerShell helpers.
reference-only: true
disable-model-invocation: true
---

# memory-tools

**Scope rule**: scripts stay skill-local — never source a script from another skill or import `adlc-cli`. To run another skill's workflow, invoke that skill via the Skill tool. `scripts/` paths below are relative to this skill. `{MEMORY_ROOT}` denotes the resolved memory bundle root (`docs/adlc/memory/`, `docs/adlc/memory/`, or `.adlc/memory/`).

## What this skill provides

`memory-tools` is the shared, deterministic pure Bash + pure PowerShell CLI helper suite for ADLC's OKF v0.3 memory system (`docs/adlc/memory/`) and org directives (`tikal-team-ai-directives`).

- **Zero Python runtime coupling**: pure Bash/POSIX awk (`scripts/bash/*.sh`) and pure PowerShell (`scripts/powershell/*.ps1`) with zero `.py` files under `skills/` and zero `skills -> adlc-cli` coupling.
- **Cross-platform parity**: every helper ships paired Bash (`scripts/bash/<tool>.sh`) and PowerShell (`scripts/powershell/<tool>.ps1`) implementations with identical flags and outputs.
- **Reference-only rule**: this skill is reference-only — never invoke `memory-tools` via the Skill tool. Memory skills read these contracts and run helpers under `scripts/` directly.

---

## CLI Tools

### 1. `memory-index` — Deterministic OKF v0.3 Index Compiler

- **Bash**: `scripts/bash/memory-index.sh`
- **PowerShell**: `scripts/powershell/memory-index.ps1`
- **CLI contract**:
  ```
  memory-index.{sh,ps1} [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check]
  ```
- **Behavior**:
  - Compiles `<bundle>/index.md` (preserving existing frontmatter), `<bundle>/MEMORY.md` (preserving hand-written lines above `## Index`), `<bundle>/<family>/<sub-system>/index.md` (no frontmatter), and `<bundle>/<family>/<family>.md`.
  - When `--directives <dir>` is passed (with `--family org|cdr|all`), compiles `<directives>/CDR.md` (with derived `stale` badge and no static `Age` column) and `<directives>/context_modules/**/index.md`.
  - Writes atomically (temp file + `0644` + rename) and byte-idempotently.
  - `--check` exits `0` if all generated indexes are up to date, `1` if any differ (without writing), `2` on invalid arguments/paths.

### 2. `memory-doctor` — OKF v0.3 Invariant Linter & Dedup Checker

- **Bash**: `scripts/bash/memory-doctor.sh`
- **PowerShell**: `scripts/powershell/memory-doctor.ps1`
- **CLI contract**:
  ```
  memory-doctor.{sh,ps1} [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all]
                         [--check-dup <file>] [--fix] [--json] [--draft-cap <N>]
                         [--skills-dir <dir>]...
  ```
- **Behavior**:
  - Validates OKF v0.3 invariants: root `index.md` frontmatter (`okf_version: "0.3"`), nested `index.md`/`log.md` frontmatter absence, record frontmatter & prefix casing (`ADR-`, `PDR-`, `ChDR-`, `CDR-`), boilerplate slug lint, link integrity & active-table purity, subsystem alignment against `subsystems.yml`, `.adlc/drafts/` hygiene & cap (skipping family index files), and directives `CDR.md` / `/skill` reference resolution.
  - Auto-discovers its own enclosing `skills/` (or `.agents/skills/`) root plus `<directives>/.agents/skills`; additional roots can be passed via repeatable `--skills-dir <dir>`.
  - `--check-dup <file>` runs `similarTo` deduplication against existing records in the bundle.
  - `--fix` applies safe mechanical fixes (e.g. `ChDR-` prefix casing) and re-validates.
  - Exits `0` when error-free, `1` when errors are found, `2` on invalid usage.

### 3. `memory-stats` — Unified Memory & Pending-Draft Statistics

- **Bash**: `scripts/bash/memory-stats.sh`
- **PowerShell**: `scripts/powershell/memory-stats.ps1`
- **CLI contract**:
  ```
  memory-stats.{sh,ps1} [--cwd <dir>] [--directives <dir>]
  ```
- **Behavior**:
  - Emits a single JSON object on stdout with `memory_root`, `layout` (`canonical|transition|legacy|none`), `org_cdrs`, `project_cdrs`, `adrs`, `pdrs`, `chdrs`, `evals`, and `pending_drafts` (`{adr, pdr, chdr, cdr, evals}`), skipping family index files in `.adlc/drafts/<family>/`.

### 4. `memory-guard` — Layer 5 Pre-Tool-Use Policy Evaluator

- **Bash**: `scripts/bash/memory-guard.sh`
- **PowerShell**: `scripts/powershell/memory-guard.ps1`
- **CLI contract**:
  ```
  memory-guard.{sh,ps1} --check [-Bundle <yml>] [-Audit <jsonl>]   (stdin: call JSON)
  ```
- **Behavior**:
  - Reads one tool call (`{"tool":"write|edit|bash","path":"...","command":"...","attended":bool}`) from stdin, evaluates it against the compiled bundle `docs/adlc/memory/policies/memory-guard.yml` (produced by `memory-index`), and prints exactly one verdict line: `{"decision":"deny|allow|warn","reason":"...","record":"..."}`.
  - Precedence across matching clauses: allow > warn > deny. Brace globs (`docs/adlc/memory/{adr,pdr}/**`) expand, never match literally. `**` crosses `/`, `*` and `?` do not.
  - The CLI layer is authoritative for attendance: `ADLC_RUN_ID` set ⇒ unattended. Unattended infra failure (missing/corrupt bundle, guard crash) fails **closed** (deny, exit 1); attended fails **open** (warn + loud stderr, exit 0).
  - Appends one audit entry per deny/warn/infra verdict to `.adlc/policy-audit.jsonl`.
  - Exit codes: 0 allow/warn, 1 deny, 2 usage error. `mode` (`log-only|enforce`) lives in `.hooks.json`, never in the bundle.

### 5. `memory-guard-replay` — Pre-Activation Trace Simulation

- **Bash**: `scripts/bash/memory-guard-replay.sh`
- **PowerShell**: `scripts/powershell/memory-guard-replay.ps1`
- **CLI contract**:
  ```
  memory-guard-replay.{sh,ps1} --trace <calls.jsonl> --bundle <memory-guard.yml>   (-TracePath / -BundleFile in PowerShell)
  ```
- **Behavior**:
  - Replays a recorded pre-tool-use call trace (JSONL) against a compiled bundle and reports, as a single line: `{"total":N,"would_deny":n,"denied":[{"index":i,"call":{...},"reason":"...","id":"..."}]}`. Malformed/blank trace lines are skipped (not counted).
  - Sources the live guard's matcher (`memory-guard.sh` / `memory-guard.ps1 -SourceOnly`) so replay and live evaluation can never diverge. Use before flipping `.hooks.json` from `log-only` to `enforce`.
### 4. `memory-graph-sync` — Layer 4 Record Scanner + Deterministic Decision Overlay

- **Bash**: `scripts/bash/memory-graph-sync.sh`
- **PowerShell**: `scripts/powershell/memory-graph-sync.ps1`
- **CLI contract**:
  ```
  memory-graph-sync.{sh,ps1} scan-records --repo <dir>
  memory-graph-sync.{sh,ps1} compile-overlay <graph.json> <records.json> --repo <name> --out <path>
  memory-graph-sync.{sh,ps1} --repo <dir> [--graph-file <path>] [--provider <auto|graphify|none>]
  ```
- **Behavior**:
  - `scan-records` emits `{okf_version, repo, records[]}` from OKF frontmatter (`status`, `x-adlc-sub-system`, `repos`, `paths`) plus body backticked refs and `[[wikilinks]]` as `symbols`; `superseded`/archived records are excluded entirely.
  - `compile-overlay` joins records to any normalized code-graph `graph.json` (`nodes[]` with `id` + `community`, optional `community_name`/`label`/`source_file`) — paths glob vs `source_file`, then symbol vs label/id, then symbol vs `source_file` — maps communities, and writes a byte-deterministic Contract 1 `memory-graph.json` (sorted keys, no timestamps). Malformed graph input fails loudly before any output write; `graph.json` is never mutated.
  - `--repo <dir>` end-to-end: resolves graph input in provider-neutral order — `--graph-file <path>` (or `ADLC_CODE_GRAPH_FILE`, zero external CLI execution), else `--provider <auto|graphify|none>` (or `ADLC_CODE_GRAPH_PROVIDER`; legacy `MG_NO_GRAPHIFY=1` maps to `none`) using `.adlc/code-graph/graph.json` (primary) with `.adlc/graphify-cache/graph.json` (legacy fallback), compiling the overlay to `docs/adlc/memory/graph/memory-graph.json`. Graphify remains the default `auto` producer when installed on `PATH`. Both cache dirs stay gitignored.

### 5. `memory-workspace-index` — Layer 4 Federated Workspace Index

- **Bash**: `scripts/bash/memory-workspace-index.sh`
- **PowerShell**: `scripts/powershell/memory-workspace-index.ps1`
- **CLI contract**:
  ```
  memory-workspace-index.{sh,ps1} --workspace <dir> [--include-root]
  ```
- **Behavior**:
  - Discovers child repos (`.gitmodules` paths or child dirs with `.git`/`docs/adlc/memory/graph`), merges per-repo `docs/adlc/memory/graph/memory-graph.json` files into `.adlc/workspace-graph.json` (node ids prefixed `<repo>__`, community ids offset by `1000 * repo_index`, original kept as `local_community`; loads node `source_file` from sibling `docs/adlc/memory/graph/graph.json` when present for accurate drift alerts). Pass `--include-root` (`-IncludeRoot` in PowerShell) to also include the workspace root's own `docs/adlc/memory/graph/memory-graph.json` keyed by the workspace directory basename.
  - Overlay: cross-repo decision bridges (records governing ≥2 repos; `repos: []` attaches workspace-wide), polyglot seam note, and advisory drift alerts (record symbols matching no workspace node) — alerts never affect exit code.
  - Compiles `docs/adlc/memory/workspace-index.md`: Repo Catalog, Decision-to-Repo Routing Matrix, Cross-Repo Findings. Byte-deterministic output.
### 4. `memory-context` — Layer 3 Retrieval Engine (RRF + BM25 + L0/L1/L2 Packer)

- **Bash**: `scripts/bash/memory-context.sh`
- **PowerShell**: `scripts/powershell/memory-context.ps1`
- **CLI contract**:
  ```
  memory-context.{sh,ps1} [--cwd <dir>] [--family <adr|pdr|chdr|cdr>]
    [--sub-system <name>] [--repo <name>] [--path-prefix <glob>] [--tag <t>]
    [--sync-graph] [--budget <bytes>] [--json] [query]
  ```
- **Behavior**:
  - Fuses three keyless streams via RRF (`k=60`) + authority weights (decision records ADR/CDR/PDR ×1.2, ChDR ×1.0, wiki ×0.8): stream 1 = `use_when` lines from `<sub-system>/index.md`, stream 2 = `docs/adlc/memory/graph/memory-graph.json` records filtered by `--repo`/`--path-prefix` (absent graph ⇒ empty stream, never an error), stream 3 = two-field BM25 (`k1=1.5, b=0.75`) over the whole store — body field plus the record-id slug as a title field fused with `MC_S3_TITLE_BOOST` (default 2.0, spec §6.3.2 title boost), so slug-exact matches outrank longer shared-vocabulary bodies.
  - Packs coverage-first into a fenced brief (`<!-- adlc:untrusted-memory:start/end -->`): L0 `use_when` ≤256 B covering all matches → L1 prose ≤500 B → L2 whole bodies only when they fit entirely; omitted-pointer reserve at the end.
  - `--json` emits `{"matches":[{id, family, sub_system, score}...], "brief": "..."}` via `jq -n` (Bash) / `ConvertTo-Json` (PowerShell); default emits the fenced brief.
  - `--sync-graph` copies `.adlc/code-graph/` (primary) or `graphify-out/` (legacy fallback) — `graph.json` and optional `wiki/index.md` — into `docs/adlc/memory/graph/` when present.
  - Empty store ⇒ exit 0 with an empty brief — never non-zero on empty.
  - Test subcommands: `bm25 <query> <index.tsv>`, `rrf <s1> <s2> <s3>`, `pack-file <fused.tsv> [--budget <bytes>]` (with `MC_MEMORY_ROOT` env var).

### 5. `memory-handoff` — Working-State Handoff Regeneration

- **Bash**: `scripts/bash/memory-handoff.sh`
- **PowerShell**: `scripts/powershell/memory-handoff.ps1`
- **CLI contract**:
  ```
  memory-handoff.{sh,ps1} --regen [--cwd <dir>]
  ```
- **Behavior**:
  - Regenerates the gitignored `.adlc/handoff.md` from authoritative state only: `## Task` (branch + last commit subject), `## Touched Files` (git status porcelain, `.adlc/` excluded except `.adlc/drafts/`), `## Open Decisions` (touched `docs/adlc/memory/` files + pending drafts), `## HEAD` (full SHA), `## Links` (`[[record]]` pointers for touched memory records).
  - Never summarizes a prior handoff — every run is a full regeneration (prevents compaction error compounding, spec §6.3.3). Deterministic: no timestamps; identical state ⇒ byte-identical output.
  - Exits 2 outside a git work tree or without `--regen`.

### 6. `memory-eval` — Retrieval Golden-Set Evaluation

- **Bash**: `scripts/bash/memory-eval.sh`
- **PowerShell**: `scripts/powershell/memory-eval.ps1`
- **CLI contract**:
  ```
  memory-eval.{sh,ps1} --queries <golden.yml> [--cwd <dir>] [--k <n>]
    [--threshold <0..1>] [--json] [--context <memory-context-path>]
  ```
- **Behavior**:
  - Runs each labeled golden query through `memory-context --json` and scores recall@k per query (`expect` ids present in the top-k matches); prints a `query / expect / recall@k / hits` table plus a `recall@k >= <threshold> for <p>/<total> queries` summary line.
  - Exit 1 when any recall@k falls below the threshold (default 0.5); exit 2 on invalid arguments or a missing queries file (relative `--queries` resolves against `--cwd` first).
  - Golden set lives at `docs/adlc/memory/evals/retrieval-golden-set.yml` (`- q: "..."` + `expect: [ID, ...]` blocks); measures retrieval **before** tuning RRF weights or L0/L1/L2 budgets (spec §6.3.4).
  - `--json` emits `{k, threshold, total, passing, queries: [{q, expect, hit_ids, recall}...]}`.

---

## Core Library (`scripts/bash/memory-core.sh` & `scripts/powershell/memory-core.ps1`)

| Helper | Subcommand | Contract |
|--------|------------|----------|
| `mc_resolve_memory_root` / `Resolve-MemoryRoot` | `resolve-root <cwd>` | Bounded walk-up returning `(root, kind)` with priority `docs/adlc/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`) → `(empty, "none")`, stopping at workspace root (`.gitmodules` / `.adlc/workspace.yml`) or standalone git toplevel. |
| `mc_parse_frontmatter` / `ConvertFrom-OkfFrontmatter` | `parse-frontmatter <file>` | Pure Bash/awk and PowerShell YAML 1.2 block/flow frontmatter parser; preserves quoted scalars like `okf_version: "0.3"` as strings. |
| `mc_compute_trust_tier` / `Get-OkfTrustTier` | `trust-tier <file>` | OKF v0.3 §5.3 trust tier (`"human-reviewed"`, `"machine-confirmed"`, or `"unverified"`) based on `verified` entries with `at >= generated.at` (`human:*` → `"human-reviewed"`, `process:*` → `"machine-confirmed"`, `team:*` never grants `"human-reviewed"`, malformed `generated.at` fails closed to `"unverified"`). |
| `mc_resolve_okf_path` / `Resolve-OkfPath` | `resolve-path <ref> <src> <bundle> [ver]` | OKF v0.3 §6.2 path resolution: leading `/` resolves from `bundle_root`; bare relative resolves from `source_file`'s parent; `[[wikilink]]` normalizes to bundle-root `.md` (or exact extension if present); for `okf_version` in `("0.2", "0.1", empty)`, retries unresolved bare relative paths from `bundle_root` (§12.1). |
| `mc_load_subsystems` / `Get-OkfSubsystems` | `load-subsystems <bundle>` | Loads canonical sub-system names from `<bundle_root>/subsystems.yml` (returns empty if absent). |

---

## OKF v0.3 Conformance Notes

1. Only bundle-root `index.md` carries frontmatter (`okf_version: "0.3"`, `title`, `description`); nested `index.md` files and `log.md` carry no frontmatter.
2. Quoted scalar values like `okf_version: "0.3"` are always preserved as strings, never coerced to float.
3. Read-fallback priority is strictly `docs/adlc/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`), and reads are strictly side-effect-free.
