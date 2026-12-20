"""Unified OKF v0.3 memory & draft statistics for ADLC memory-tools.

Zero third-party dependencies: Python 3.10+ standard library only.
Zero skills -> adlc-cli coupling.

CLI:
  memory-stats.{sh,ps1} [--cwd <dir>] [--directives <dir>]

Outputs JSON on stdout:
  {
    "memory_root": "...",
    "layout": "canonical|transition|legacy|none",
    "org_cdrs": int,
    "project_cdrs": int,
    "adrs": int,
    "pdrs": int,
    "chdrs": int,
    "evals": int,
    "pending_drafts": {"adr": int, "pdr": int, "chdr": int, "cdr": int, "evals": int}
  }
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from typing import Any

_LIB_DIR = Path(__file__).resolve().parent
if str(_LIB_DIR) not in sys.path:
    sys.path.insert(0, str(_LIB_DIR))

import memory_core as mc  # noqa: E402

_CDR_TABLE_HEADER_RE = re.compile(r"^\|\s*ID\s*\|")
_CDR_TABLE_SEP_RE = re.compile(r"^\|\s*-+")
_CHDR_INDEX_ROW_RE = re.compile(r"^\|\s*chdr", re.IGNORECASE)
_PENDING_DRAFT_OPEN_RE = re.compile(
    r"status:[ *]*(?:proposed|discovered|draft|captured|clarified)",
    re.IGNORECASE,
)
_PENDING_DECISION_CLOSE_RE = re.compile(
    r"status:[ *]*(?:accepted|rejected)",
    re.IGNORECASE,
)
_SKIP_DRAFT_NAMES = frozenset(
    {"adr.md", "pdr.md", "chdr.md", "cdr.md", "evals.md", "index.md", "log.md", "memory.md"}
)


def _read_text_safe(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _count_family_files(family_dir: Path, prefix: str) -> int:
    """Count Markdown record files matching *prefix* case-insensitively.

    Walks both flat legacy layouts (``<family>/PREFIX-*.md``) and canonical
    OKF v0.3 sub-system folders (``<family>/<sub-system>/PREFIX-*.md``).
    """
    if not family_dir.is_dir():
        return 0
    prefix_lower = prefix.lower()
    count = 0
    for path in family_dir.rglob("*"):
        if not path.is_file():
            continue
        name_lower = path.name.lower()
        if name_lower.endswith(".md") and name_lower.startswith(prefix_lower):
            count += 1
    return count


def _count_chdrs(memory_root: Path) -> int:
    """Count ChDRs file-preferred (case-insensitive prefix) with index fallback."""
    file_count = _count_family_files(memory_root / "chdr", "chdr-")
    if file_count > 0:
        return file_count

    for index_path in (memory_root / "chdr" / "chdr.md", memory_root / "chdr.md"):
        if index_path.is_file():
            text = _read_text_safe(index_path)
            return sum(1 for line in text.splitlines() if _CHDR_INDEX_ROW_RE.match(line))
    return 0


def _count_evals(cwd: Path, memory_root: Path | None) -> int:
    if memory_root is not None:
        return _count_family_files(memory_root / "evals", "eval-")

    for candidate in (
        cwd / "docs" / "memory" / "evals",
        cwd / "docs" / "adlc" / "memory" / "evals",
        cwd / ".adlc" / "memory" / "evals",
    ):
        if candidate.is_dir():
            return _count_family_files(candidate, "eval-")
    return 0


def _count_org_cdrs(directives_dir: Path | None) -> int:
    if directives_dir is None or not directives_dir.is_dir():
        return 0

    cdr_md = directives_dir / "CDR.md"
    if cdr_md.is_file():
        count = 0
        for line in _read_text_safe(cdr_md).splitlines():
            if not line.startswith("|"):
                continue
            if _CDR_TABLE_HEADER_RE.match(line) or _CDR_TABLE_SEP_RE.match(line):
                continue
            count += 1
        return count

    total = 0
    for sub in ("rules", "personas", "examples"):
        idx = directives_dir / "context_modules" / sub / "index.md"
        if idx.is_file():
            for line in _read_text_safe(idx).splitlines():
                if line.startswith("* ["):
                    total += 1
    return total


def _resolve_drafts_root(cwd: Path) -> Path:
    env_val = os.environ.get("ADLC_DRAFTS", "").strip()
    if env_val:
        p = Path(env_val)
        return p if p.is_absolute() else (cwd / p)
    return cwd / ".adlc" / "drafts"


def _count_pending_local_open(drafts_dir: Path) -> int:
    if not drafts_dir.is_dir():
        return 0
    count = 0
    for entry in drafts_dir.iterdir():
        if not entry.is_file() or entry.suffix.lower() != ".md":
            continue
        if entry.name.lower() in _SKIP_DRAFT_NAMES:
            continue
        if _PENDING_DRAFT_OPEN_RE.search(_read_text_safe(entry)):
            count += 1
    return count


def _count_pending_cdrs(drafts_dir: Path, directives_dir: Path | None) -> int:
    count = 0
    if drafts_dir.is_dir():
        for entry in drafts_dir.iterdir():
            if not entry.is_file() or entry.suffix.lower() != ".md":
                continue
            if entry.name.lower() in _SKIP_DRAFT_NAMES:
                continue
            if not _PENDING_DECISION_CLOSE_RE.search(_read_text_safe(entry)):
                count += 1

    if directives_dir is not None and (directives_dir / ".git").exists():
        try:
            ref_check = subprocess.run(
                ["git", "-C", str(directives_dir), "show-ref", "--verify", "--quiet", "refs/heads/adlc"],
                capture_output=True,
                timeout=10,
                check=False,
            )
            if ref_check.returncode == 0:
                ls_proc = subprocess.run(
                    ["git", "-C", str(directives_dir), "ls-tree", "-z", "--name-only", "adlc:drafts/cdr/"],
                    capture_output=True,
                    text=True,
                    timeout=10,
                    check=False,
                )
                if ls_proc.returncode == 0 and ls_proc.stdout:
                    for filename in ls_proc.stdout.split("\0"):
                        if not filename or not (filename.startswith("CDR-") and filename.endswith(".md")):
                            continue
                        show_proc = subprocess.run(
                            ["git", "-C", str(directives_dir), "show", f"adlc:drafts/cdr/{filename}"],
                            capture_output=True,
                            text=True,
                            timeout=10,
                            check=False,
                        )
                        body = show_proc.stdout if show_proc.returncode == 0 else ""
                        if not _PENDING_DECISION_CLOSE_RE.search(body):
                            count += 1
        except (OSError, subprocess.SubprocessError):
            pass

    return count


def collect_memory_stats(cwd: Path, directives_dir: Path | None = None) -> dict[str, Any]:
    """Compute unified memory and pending-draft counts for *cwd*."""
    resolved_cwd = Path(cwd).resolve()
    resolved_directives = Path(directives_dir).resolve() if directives_dir is not None else None

    memory_root, layout = mc.resolve_memory_root(resolved_cwd)

    if memory_root is not None:
        adrs = _count_family_files(memory_root / "adr", "adr-")
        pdrs = _count_family_files(memory_root / "pdr", "pdr-")
        chdrs = _count_chdrs(memory_root)
        project_cdrs = _count_family_files(memory_root / "cdr", "cdr-")
    else:
        adrs = 0
        pdrs = 0
        chdrs = 0
        project_cdrs = 0

    evals = _count_evals(resolved_cwd, memory_root)
    org_cdrs = _count_org_cdrs(resolved_directives)

    drafts_root = _resolve_drafts_root(resolved_cwd)
    pending_drafts = {
        "adr": _count_pending_local_open(drafts_root / "adr"),
        "pdr": _count_pending_local_open(drafts_root / "pdr"),
        "chdr": _count_pending_local_open(drafts_root / "chdr"),
        "cdr": _count_pending_cdrs(drafts_root / "cdr", resolved_directives),
        "evals": _count_pending_local_open(drafts_root / "evals"),
    }

    return {
        "memory_root": str(memory_root) if memory_root is not None else "",
        "layout": layout,
        "org_cdrs": org_cdrs,
        "project_cdrs": project_cdrs,
        "adrs": adrs,
        "pdrs": pdrs,
        "chdrs": chdrs,
        "evals": evals,
        "pending_drafts": pending_drafts,
    }


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="memory-stats",
        description="Unified OKF v0.3 memory and pending-draft statistics (JSON stdout).",
    )
    parser.add_argument(
        "--cwd",
        default=".",
        help="Working directory to resolve memory root from (default: current directory).",
    )
    parser.add_argument(
        "--directives",
        default=None,
        help="Optional path to team-ai-directives repository for org CDR & adlc-branch draft counts.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _build_parser().parse_args(argv)
    directives_path = Path(args.directives) if args.directives else None
    stats = collect_memory_stats(Path(args.cwd), directives_path)
    sys.stdout.write(json.dumps(stats) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
