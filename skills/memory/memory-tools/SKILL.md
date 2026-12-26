---
name: memory-tools
description: Use when a memory skill needs deterministic OKF v0.3 index compilation, invariant linting, deduplication checks, or memory/draft statistics via pure Bash and PowerShell helpers.
reference-only: true
disable-model-invocation: true
---

# memory-tools

**Scope rule**: scripts stay skill-local — never source a script from another skill or import `adlc-cli`. To run another skill's workflow, invoke that skill via the Skill tool. `scripts/` paths below are relative to this skill. `{MEMORY_ROOT}` denotes the resolved memory bundle root (`docs/memory/`, `docs/adlc/memory/`, or `.adlc/memory/`).

## What this skill provides

`memory-tools` is the shared, deterministic pure Bash + pure PowerShell CLI helper suite for ADLC's OKF v0.3 memory system (`docs/memory/`) and org directives (`tikal-team-ai-directives`).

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
  - Reads one tool call (`{"tool":"write|edit|bash","path":"...","command":"...","attended":bool}`) from stdin, evaluates it against the compiled bundle `docs/memory/policies/memory-guard.yml` (produced by `memory-index`), and prints exactly one verdict line: `{"decision":"deny|allow|warn","reason":"...","record":"..."}`.
  - Precedence across matching clauses: allow > warn > deny. Brace globs (`docs/memory/{adr,pdr}/**`) expand, never match literally. `**` crosses `/`, `*` and `?` do not.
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

---

## Core Library (`scripts/bash/memory-core.sh` & `scripts/powershell/memory-core.ps1`)

| Helper | Subcommand | Contract |
|--------|------------|----------|
| `mc_resolve_memory_root` / `Resolve-MemoryRoot` | `resolve-root <cwd>` | Bounded walk-up returning `(root, kind)` with priority `docs/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`) → `(empty, "none")`, stopping at workspace root (`.gitmodules` / `.adlc/workspace.yml`) or standalone git toplevel. |
| `mc_parse_frontmatter` / `ConvertFrom-OkfFrontmatter` | `parse-frontmatter <file>` | Pure Bash/awk and PowerShell YAML 1.2 block/flow frontmatter parser; preserves quoted scalars like `okf_version: "0.3"` as strings. |
| `mc_compute_trust_tier` / `Get-OkfTrustTier` | `trust-tier <file>` | OKF v0.3 §5.3 trust tier (`"human-reviewed"`, `"machine-confirmed"`, or `"unverified"`) based on `verified` entries with `at >= generated.at` (`human:*` → `"human-reviewed"`, `process:*` → `"machine-confirmed"`, `team:*` never grants `"human-reviewed"`, malformed `generated.at` fails closed to `"unverified"`). |
| `mc_resolve_okf_path` / `Resolve-OkfPath` | `resolve-path <ref> <src> <bundle> [ver]` | OKF v0.3 §6.2 path resolution: leading `/` resolves from `bundle_root`; bare relative resolves from `source_file`'s parent; `[[wikilink]]` normalizes to bundle-root `.md` (or exact extension if present); for `okf_version` in `("0.2", "0.1", empty)`, retries unresolved bare relative paths from `bundle_root` (§12.1). |
| `mc_load_subsystems` / `Get-OkfSubsystems` | `load-subsystems <bundle>` | Loads canonical sub-system names from `<bundle_root>/subsystems.yml` (returns empty if absent). |

---

## OKF v0.3 Conformance Notes

1. Only bundle-root `index.md` carries frontmatter (`okf_version: "0.3"`, `title`, `description`); nested `index.md` files and `log.md` carry no frontmatter.
2. Quoted scalar values like `okf_version: "0.3"` are always preserved as strings, never coerced to float.
3. Read-fallback priority is strictly `docs/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`), and reads are strictly side-effect-free.
