---
name: memory-tools
description: Reference-only shared library and deterministic helper contracts for ADLC OKF v0.3 memory stores (docs/memory/). Provides skill-local Python 3.10+ stdlib helpers for memory-root resolution, OKF v0.3 frontmatter parsing, trust-tier computation, path resolution, and subsystem loading with zero skills-to-adlc-cli coupling.
reference-only: true
disable-model-invocation: true
---

# memory-tools

> **Scope rule**: scripts stay skill-local — never source a script from another skill or couple skills to `adlc-cli`. For another skill's workflow, invoke that skill via the Skill tool. `scripts/` paths below are relative to this skill. `{MEMORY_ROOT}` denotes the resolved memory bundle root (`docs/memory/`, `docs/adlc/memory/`, or `.adlc/memory/`).

## What this skill does

`memory-tools` is the shared, deterministic Python 3.10+ stdlib library and helper contract for ADLC's OKF v0.3 memory system (`docs/memory/`).

- **Core library** (`scripts/lib/memory_core.py`) — pure stdlib primitives for memory-root discovery, OKF v0.3 YAML 1.2 frontmatter parsing, §5.3 trust-tier computation, §6.2 / §12.1 link/path resolution, and `subsystems.yml` loading.
- **Zero coupling** — zero third-party Python dependencies and zero `skills -> adlc-cli` imports.

**Reference-only rule:** this skill is reference-only — never invoke `memory-tools` via the Skill tool. Memory skills read these contracts and run or import helpers under `scripts/` directly.

---

## Core Library (`scripts/lib/memory_core.py`)

| Function | Signature | Contract |
|--|--|--|
| `resolve_memory_root` | `(cwd: Path) -> tuple[Path \| None, str]` | Bounded walk-up returning `(root, kind)` with priority `"canonical"` (`docs/memory/`) → `"transition"` (`docs/adlc/memory/`) → `"legacy"` (`.adlc/memory/`) → `"none"`, honoring `.gitmodules` / `.adlc/workspace.yml` workspace-root fallback. |
| `parse_frontmatter` | `(text: str) -> tuple[dict, str]` | Parses OKF v0.3 YAML 1.2 frontmatter (quoted strings preserved as `str`, inline `{ k: v }` maps, block/flow lists) and returns `(frontmatter_dict, body)`. |
| `compute_trust_tier` | `(fm: dict) -> str` | OKF v0.3 §5.3 trust tier: `"human-reviewed"`, `"machine-confirmed"`, or `"unverified"`. Only `verified[]` entries with `at >= generated.at` (or when `generated` is absent) count; only `human:<id>` grants `"human-reviewed"`, `process:<id>` grants `"machine-confirmed"`, `team:<id>` never grants `"human-reviewed"`. |
| `resolve_okf_path` | `(ref: str, source_file: Path, bundle_root: Path, okf_version: str \| None) -> Path \| None` | OKF v0.3 §6.2 path resolution: leading `/` resolves from `bundle_root`; bare relative resolves from `source_file.parent`; `[[wikilink]]` normalizes to bundle-root `.md` (or exact extension if present); for `okf_version` `"0.2"` / `"0.1"` / `None`, retries unresolved bare relative paths from `bundle_root` (§12.1). |
| `load_subsystems` | `(bundle_root: Path) -> list[str]` | Loads canonical sub-system names from `<bundle_root>/subsystems.yml` (returns `[]` if absent). |

---

## OKF v0.3 Conformance Notes

1. Only the bundle-root `index.md` carries frontmatter (`okf_version: "0.3"`, `title`, `description`); nested `index.md` files and `log.md` carry no frontmatter.
2. Quoted scalar values such as `okf_version: "0.3"` are always preserved as `str`, never coerced to `float`.
3. Read-fallback priority is strictly `docs/memory/` (`canonical`) → `docs/adlc/memory/` (`transition`) → `.adlc/memory/` (`legacy`), and reads are strictly side-effect-free.
