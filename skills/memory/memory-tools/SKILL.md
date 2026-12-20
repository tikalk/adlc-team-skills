---
name: memory-tools
description: Reference-only shared library and deterministic CLI helpers for ADLC OKF v0.3 memory stores (docs/memory/) and org directives. Provides skill-local Python 3.10+ stdlib tools (memory-index, memory-doctor, memory-stats, memory_migrate) and core primitives with zero third-party or adlc-cli coupling.
reference-only: true
disable-model-invocation: true
---

# memory-tools

**Scope rule**: scripts stay skill-local — never source a script from another skill or import `adlc-cli`. To run another skill's workflow, invoke that skill via the Skill tool. `scripts/` paths below are relative to this skill. `{MEMORY_ROOT}` denotes the resolved memory bundle root (`docs/memory/`, `docs/adlc/memory/`, or `.adlc/memory/`).

## What this skill provides

`memory-tools` is the shared, deterministic Python 3.10+ stdlib library and CLI helper suite for ADLC's OKF v0.3 memory system (`docs/memory/`) and org directives (`tikal-team-ai-directives`).

- **Zero coupling**: zero third-party Python dependencies and zero `skills -> adlc-cli` imports.
- **Cross-platform entry points**: every CLI helper ships paired Bash (`scripts/bash/<tool>.sh`) and PowerShell (`scripts/powershell/<tool>.ps1`) wrappers with identical flags forwarding to `scripts/lib/<tool>.py`.
- **Reference-only rule**: this skill is reference-only — never invoke `memory-tools` via the Skill tool. Memory skills read these contracts and run helpers under `scripts/` directly.

---

## CLI Tools

### 1. `memory-index` — Deterministic OKF v0.3 Index Compiler

- **Bash**: `scripts/bash/memory-index.sh`
- **PowerShell**: `scripts/powershell/memory-index.ps1`
- **Library**: `scripts/lib/memory_index.py`
- **CLI contract**:
  ```
  memory-index.{sh,ps1} [--root <dir>] [--directives <dir>] [--family adr|pdr|chdr|cdr|org|all] [--check]
  ```
- **Behavior**:
  - Compiles `<bundle>/index.md` (preserving existing frontmatter), `<bundle>/MEMORY.md` (preserving hand-written lines above `## Index`), `<bundle>/<family>/<sub-system>/index.md` (no frontmatter), and `<bundle>/<family>/<family>.md`.
  - When `--directives <dir>` is passed (with `--family org|cdr|all`), compiles `<directives>/CDR.md` (with derived `stale` badge and no static `Age` column) and `<directives>/context_modules/**/index.md`.
  - Writes atomically (`mkstemp` + `0644` + `os.replace`) and byte-idempotently.
  - `--check` exits `0` if all generated indexes are up to date, `1` if any differ (without writing), `2` on invalid arguments/paths.

### 2. `memory-doctor` — OKF v0.3 Invariant Linter & Dedup Checker

- **Bash**: `scripts/bash/memory-doctor.sh`
- **PowerShell**: `scripts/powershell/memory-doctor.ps1`
- **Library**: `scripts/lib/memory_doctor.py`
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
- **Library**: `scripts/lib/memory_stats.py`
- **CLI contract**:
  ```
  memory-stats.{sh,ps1} [--cwd <dir>] [--directives <dir>]
  ```
- **Behavior**:
  - Emits a single JSON object on stdout with `memory_root`, `layout` (`canonical|transition|legacy|none`), `org_cdrs`, `project_cdrs`, `adrs`, `pdrs`, `chdrs`, `evals`, and `pending_drafts` (`{adr, pdr, chdr, cdr, evals}`), skipping family index files in `.adlc/drafts/<family>/`.

### 4. `memory_migrate.py` — One-Shot OKF v0.3 Consolidation Migrator

- **Library / CLI**: `python3 scripts/lib/memory_migrate.py`
- **CLI contract**:
  ```
  python3 scripts/lib/memory_migrate.py --repo <dir> [--dry-run] [--report <path>]
  ```
- **Behavior**:
  - Consolidates legacy (`docs/adlc/memory/`, `.adlc/memory/`) decision records into canonical OKF v0.3 layout (`docs/memory/<family>/<sub-system>/`), normalizes frontmatter and links, compiles indexes via `memory_index.py`, and verifies via `memory_doctor.py`.

---

## Core Library (`scripts/lib/memory_core.py`)

| Function | Signature | Contract |
|----------|-----------|----------|
| `resolve_memory_root` | `(cwd: Path) -> tuple[Path \| None, str]` | Bounded walk-up returning `(root, kind)` with priority `docs/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`) → `(None, "none")`, stopping at workspace root (`.gitmodules` / `.adlc/workspace.yml`) or standalone git toplevel (ADR-514). |
| `parse_frontmatter` | `(text: str) -> tuple[dict[str, Any], str]` | Minimal stdlib YAML 1.2 block/flow frontmatter parser; preserves quoted scalars like `okf_version: "0.3"` as `str`. |
| `compute_trust_tier` | `(fm: dict[str, Any]) -> str` | OKF v0.3 §5.3 trust tier (`"human-reviewed"`, `"machine-confirmed"`, or `"unverified"`) based on `verified` entries with `at >= generated.at` (`human:*` → `"human-reviewed"`, `process:*` → `"machine-confirmed"`, `team:*` never grants `"human-reviewed"`). |
| `resolve_okf_path` | `(ref: str, source_file: Path, bundle_root: Path, okf_version: str \| None) -> Path \| None` | OKF v0.3 §6.2 path resolution: leading `/` resolves from `bundle_root`; bare relative resolves from `source_file.parent`; `[[wikilink]]` normalizes to bundle-root `.md` (or exact extension if present); for `okf_version` in `("0.2", "0.1", None)`, retries unresolved bare relative paths from `bundle_root` (§12.1). |
| `load_subsystems` | `(bundle_root: Path) -> list[str]` | Loads canonical sub-system names from `<bundle_root>/subsystems.yml` (returns `[]` if absent). |

---

## OKF v0.3 Conformance Notes

1. Only bundle-root `index.md` carries frontmatter (`okf_version: "0.3"`, `title`, `description`); nested `index.md` files and `log.md` carry no frontmatter.
2. Quoted scalar values like `okf_version: "0.3"` are always preserved as `str`, never coerced to `float`.
3. Read-fallback priority is strictly `docs/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`), and reads are strictly side-effect-free.
