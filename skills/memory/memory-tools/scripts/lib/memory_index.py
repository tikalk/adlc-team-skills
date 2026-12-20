"""Deterministic OKF v0.3 Index Compiler for ADLC memory-tools.

Zero third-party dependencies: Python 3.10+ standard library only.
Zero skills -> adlc-cli coupling.

Compiles atomically (temp-file + os.replace) and byte-idempotently:
  1. <bundle>/index.md (preserves existing YAML frontmatter incl. okf_version: "0.3")
  2. <bundle>/MEMORY.md (preserves hand-written lines above `## Index`)
  3. <bundle>/<family>/<sub-system>/index.md (no frontmatter per OKF v0.3 §8.1; active L0 lines)
  4. <bundle>/<family>/<family>.md (Sub-System Topic Map + Active vs Archived / Deprecated)
  5. <directives>/CDR.md + <directives>/context_modules/**/index.md when --directives is given
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import date, datetime, timezone
import os
from pathlib import Path
import re
import sys
import tempfile
from typing import Any

_LIB_DIR = Path(__file__).resolve().parent
if str(_LIB_DIR) not in sys.path:
    sys.path.insert(0, str(_LIB_DIR))

import memory_core as mc  # noqa: E402

BUNDLE_FAMILIES = ("adr", "pdr", "chdr", "cdr")
ALL_FAMILY_CHOICES = ("adr", "pdr", "chdr", "cdr", "org", "all")

_FAMILY_TITLES = {
    "adr": "Architecture Decision Records (ADR)",
    "pdr": "Product Decision Records (PDR)",
    "chdr": "Change Decision Records (ChDR)",
    "cdr": "Context Directive Records (CDR)",
}

_ARCHIVED_STATUSES = frozenset(
    {
        "deprecated",
        "superseded",
        "archived",
        "rejected",
        "obsolete",
        "withdrawn",
        "retired",
    }
)

_SKIP_FILENAMES = frozenset({"index.md", "log.md", "memory.md"})


# ---------------------------------------------------------------------------
# Data models & helpers
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class BundleRecord:
    record_id: str
    title: str
    status: str
    sub_system: str
    dir_sub_system: str | None
    use_when: str
    trust_tier: str
    superseded_by: str
    is_archived: bool
    rel_from_family: str
    path: Path


@dataclass(frozen=True)
class DirectiveRecord:
    record_id: str
    rel_path: str
    doc_type: str
    title: str
    description: str
    generated_date: str
    verified_date: str
    status: str
    is_stale: bool
    is_archived: bool
    trust_tier: str
    use_when: str
    path: Path


def _escape_cell(value: Any) -> str:
    if value is None:
        return ""
    text = str(value).replace("\r\n", "\n").replace("\r", "\n")
    text = re.sub(r"\s+", " ", text).strip()
    return text.replace("|", "\\|")


def _extract_raw_frontmatter(text: str) -> str | None:
    """Return the verbatim YAML frontmatter block (normalized to LF), or None."""
    cleaned = text.lstrip("\ufeff")
    match_open = re.match(r"^---[ \t]*\r?\n", cleaned)
    if not match_open:
        return None
    rest = cleaned[match_open.end() :]
    match_close = re.search(r"^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)", rest, re.MULTILINE)
    if not match_close:
        return None
    raw_block = cleaned[: match_open.end() + match_close.end()]
    normalized = raw_block.replace("\r\n", "\n").replace("\r", "\n")
    if not normalized.endswith("\n"):
        normalized += "\n"
    return normalized


def _extract_first_heading(body: str) -> str:
    for line in body.splitlines():
        m = re.match(r"^#\s+(.+?)\s*$", line)
        if m:
            return m.group(1).strip()
    return ""


def _parse_iso_datetime(value: Any) -> datetime | None:
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    if isinstance(value, date):
        return datetime(value.year, value.month, value.day, tzinfo=timezone.utc)
    if not isinstance(value, str):
        return None
    raw = value.strip()
    if not raw:
        return None
    if raw.endswith("Z") or raw.endswith("z"):
        raw = raw[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(raw)
    except ValueError:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt


def _format_date(value: Any) -> str:
    dt = _parse_iso_datetime(value)
    if dt is not None:
        return dt.date().isoformat()
    if isinstance(value, str):
        m = re.match(r"^(\d{4}-\d{2}-\d{2})", value.strip())
        if m:
            return m.group(1)
    return "—"


def _latest_verified_dt(fm: dict[str, Any]) -> datetime | None:
    verified = fm.get("verified")
    if isinstance(verified, list):
        dates: list[datetime] = []
        for entry in verified:
            if isinstance(entry, dict):
                dt = _parse_iso_datetime(entry.get("at"))
                if dt is not None:
                    dates.append(dt)
            elif isinstance(entry, str):
                dt = _parse_iso_datetime(entry)
                if dt is not None:
                    dates.append(dt)
        return max(dates) if dates else None
    return _parse_iso_datetime(verified)


def _parse_stale_after_days(value: Any) -> int | None:
    if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
        return value
    if not isinstance(value, str):
        return None
    raw = value.strip().lower()
    m = re.fullmatch(r"(\d+)\s*([dwmy])?", raw)
    if not m:
        return None
    amount = int(m.group(1))
    unit = m.group(2) or "d"
    multiplier = {"d": 1, "w": 7, "m": 30, "y": 365}[unit]
    return amount * multiplier


def _is_record_stale(fm: dict[str, Any], today: date) -> bool:
    stale_days = _parse_stale_after_days(fm.get("stale_after"))
    if stale_days is None:
        return False
    verified_dt = _latest_verified_dt(fm)
    if verified_dt is None:
        return False
    return (today - verified_dt.date()).days > stale_days


def _sort_key_id(record_id: str) -> tuple[str, int, str]:
    """Deterministic natural-ish sort key for IDs like ADR-001, CDR-2026-005."""
    m = re.match(r"^([A-Za-z-]+?)(\d+)$", record_id)
    if m:
        return (m.group(1).lower(), int(m.group(2)), record_id)
    return (record_id.lower(), -1, record_id)


def _order_subsystems(discovered: list[str], canonical: list[str]) -> list[str]:
    canonical_index = {name: idx for idx, name in enumerate(canonical)}
    unique = sorted(set(discovered), key=lambda s: (s.lower(), s))
    return sorted(
        unique,
        key=lambda s: (
            0 if s in canonical_index else 1,
            canonical_index.get(s, 0),
            s.lower(),
            s,
        ),
    )


def _atomic_write_text(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_name = tempfile.mkstemp(
        prefix=f".{path.name}.",
        suffix=".tmp",
        dir=str(path.parent),
    )
    tmp_path = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(content)
        os.chmod(tmp_path, 0o644)
        os.replace(tmp_path, path)
    except BaseException:
        try:
            tmp_path.unlink(missing_ok=True)
        except OSError:
            pass
        raise


# ---------------------------------------------------------------------------
# Bundle family scanning & rendering
# ---------------------------------------------------------------------------


def _scan_family(bundle_root: Path, family: str) -> tuple[list[BundleRecord], list[Path]]:
    """Scan `<bundle_root>/<family>/` for decision records and sub-system dirs."""
    family_dir = bundle_root / family
    if not family_dir.is_dir():
        return [], []

    skip_names = set(_SKIP_FILENAMES) | {f"{family}.md"}
    records: list[BundleRecord] = []
    sub_dirs: list[Path] = sorted(
        [
            d
            for d in family_dir.iterdir()
            if d.is_dir() and not d.name.startswith(".")
        ],
        key=lambda p: (p.name.lower(), p.name),
    )

    for md_file in sorted(family_dir.rglob("*.md"), key=lambda p: p.as_posix()):
        if any(part.startswith(".") for part in md_file.relative_to(family_dir).parts):
            continue
        if md_file.name.lower() in skip_names:
            continue

        rel = md_file.relative_to(family_dir)
        dir_sub = rel.parts[0] if len(rel.parts) > 1 else None
        raw_text = md_file.read_text(encoding="utf-8")
        fm, body = mc.parse_frontmatter(raw_text)

        record_id = str(fm.get("id") or fm.get("cdr_ref") or md_file.stem).strip()
        title = str(fm.get("title") or _extract_first_heading(body) or record_id).strip()
        raw_status = str(fm.get("status") or "active").strip()
        status_lower = raw_status.lower()
        superseded_by = str(fm.get("superseded_by") or "").strip()
        is_archived = status_lower in _ARCHIVED_STATUSES or bool(superseded_by)

        fm_sub = fm.get("x-adlc-sub-system") or fm.get("sub_system") or fm.get("subsystem")
        sub_system = str(fm_sub).strip() if fm_sub else (dir_sub or "general")

        use_when = str(
            fm.get("x-adlc-use-when")
            or fm.get("use_when")
            or fm.get("description")
            or title
        ).strip()

        trust_tier = mc.compute_trust_tier(fm)

        records.append(
            BundleRecord(
                record_id=record_id,
                title=title,
                status=raw_status,
                sub_system=sub_system,
                dir_sub_system=dir_sub,
                use_when=use_when,
                trust_tier=trust_tier,
                superseded_by=superseded_by,
                is_archived=is_archived,
                rel_from_family=rel.as_posix(),
                path=md_file,
            )
        )

    records.sort(key=lambda r: (_sort_key_id(r.record_id), r.rel_from_family))
    return records, sub_dirs


def _render_subsystem_index(
    family: str,
    sub_system: str,
    sub_dir: Path,
    records: list[BundleRecord],
) -> str:
    """Render `<bundle>/<family>/<sub-system>/index.md` (NO frontmatter, OKF v0.3 §8.1)."""
    active = [r for r in records if not r.is_archived]
    lines: list[str] = [f"# {family.upper()} — {sub_system}", ""]
    if not active:
        lines.append("_No active records._")
    else:
        for rec in active:
            rel_link = rec.path.relative_to(sub_dir).as_posix()
            summary = rec.use_when
            if summary and summary.lower() != rec.title.lower():
                lines.append(f"* [{rec.record_id}]({rel_link}) — {rec.title}: {summary}")
            else:
                lines.append(f"* [{rec.record_id}]({rel_link}) — {rec.title}")
    return "\n".join(lines) + "\n"


def _render_family_index(
    family: str,
    records: list[BundleRecord],
    sub_dirs: list[Path],
    canonical_subsystems: list[str],
) -> str:
    """Render `<bundle>/<family>/<family>.md` (NO frontmatter)."""
    title = _FAMILY_TITLES.get(family, family.upper())
    active = [r for r in records if not r.is_archived]
    archived = [r for r in records if r.is_archived]

    discovered_subs = [d.name for d in sub_dirs] + [r.sub_system for r in records]
    ordered_subs = _order_subsystems(discovered_subs, canonical_subsystems)
    dir_names = {d.name for d in sub_dirs}

    lines: list[str] = [
        f"# {title}",
        "",
        "## Sub-System Topic Map",
        "",
    ]

    if not ordered_subs:
        lines.append("_No sub-systems._")
    else:
        lines.append("| Sub-System | Active | Archived | Index |")
        lines.append("|------------|--------|----------|-------|")
        for sub in ordered_subs:
            sub_active = sum(1 for r in active if r.sub_system == sub)
            sub_archived = sum(1 for r in archived if r.sub_system == sub)
            idx_link = f"[{sub}/index.md]({sub}/index.md)" if sub in dir_names else "—"
            lines.append(
                f"| {_escape_cell(sub)} | {sub_active} | {sub_archived} | {idx_link} |"
            )

    lines.extend(["", "## Active", ""])
    if not active:
        lines.append("_No active records._")
    else:
        lines.append("| ID | Sub-System | Title | Status | Trust | Use When |")
        lines.append("|----|------------|-------|--------|-------|----------|")
        for rec in active:
            id_link = f"[{_escape_cell(rec.record_id)}]({rec.rel_from_family})"
            lines.append(
                f"| {id_link} | {_escape_cell(rec.sub_system)} | {_escape_cell(rec.title)} "
                f"| {_escape_cell(rec.status)} | {_escape_cell(rec.trust_tier)} "
                f"| {_escape_cell(rec.use_when)} |"
            )

    lines.extend(["", "## Archived / Deprecated", ""])
    if not archived:
        lines.append("_None._")
    else:
        lines.append("| ID | Sub-System | Title | Status | Superseded By |")
        lines.append("|----|------------|-------|--------|---------------|")
        for rec in archived:
            id_link = f"[{_escape_cell(rec.record_id)}]({rec.rel_from_family})"
            sup = _escape_cell(rec.superseded_by) if rec.superseded_by else "—"
            lines.append(
                f"| {id_link} | {_escape_cell(rec.sub_system)} | {_escape_cell(rec.title)} "
                f"| {_escape_cell(rec.status)} | {sup} |"
            )

    return "\n".join(lines) + "\n"


def _render_bundle_root_index(
    bundle_root: Path,
    family_stats: dict[str, tuple[list[BundleRecord], list[Path]]],
    canonical_subsystems: list[str],
) -> str:
    """Render `<bundle>/index.md`, preserving existing YAML frontmatter verbatim."""
    index_path = bundle_root / "index.md"
    raw_fm: str | None = None
    title = "Memory Index"
    if index_path.is_file():
        existing = index_path.read_text(encoding="utf-8")
        raw_fm = _extract_raw_frontmatter(existing)
        parsed_fm, _ = mc.parse_frontmatter(existing)
        if parsed_fm.get("title"):
            title = str(parsed_fm["title"]).strip()

    if raw_fm is None:
        raw_fm = (
            "---\n"
            'okf_version: "0.3"\n'
            f'title: "{title}"\n'
            'description: "OKF v0.3 memory bundle index"\n'
            "---\n"
        )

    lines: list[str] = [f"# {title}", "", "## Families", ""]
    present_families = [f for f in BUNDLE_FAMILIES if f in family_stats]
    if not present_families:
        lines.append("_No memory families present._")
    else:
        for fam in present_families:
            recs, sub_dirs = family_stats[fam]
            active_count = sum(1 for r in recs if not r.is_archived)
            archived_count = sum(1 for r in recs if r.is_archived)
            fam_title = _FAMILY_TITLES.get(fam, fam.upper())
            lines.append(
                f"* [{fam_title}]({fam}/{fam}.md) — {active_count} active, {archived_count} archived"
            )
            ordered_dirs = _order_subsystems(
                [d.name for d in sub_dirs], canonical_subsystems
            )
            for sub in ordered_dirs:
                sub_active = sum(
                    1 for r in recs if r.dir_sub_system == sub and not r.is_archived
                )
                lines.append(
                    f"  * [{sub}]({fam}/{sub}/index.md) ({sub_active} active)"
                )

    return raw_fm + "\n" + "\n".join(lines) + "\n"


def _render_memory_md(
    bundle_root: Path,
    family_stats: dict[str, tuple[list[BundleRecord], list[Path]]],
    canonical_subsystems: list[str],
) -> str:
    """Render `<bundle>/MEMORY.md`, preserving hand-written lines above `## Index`."""
    memory_path = bundle_root / "MEMORY.md"
    prefix = "# Memory"
    if memory_path.is_file():
        existing = memory_path.read_text(encoding="utf-8").replace("\r\n", "\n").replace("\r", "\n")
        existing_lines = existing.split("\n")
        split_idx: int | None = None
        in_fence = False
        for idx, line in enumerate(existing_lines):
            stripped = line.lstrip()
            if stripped.startswith("```") or stripped.startswith("~~~"):
                in_fence = not in_fence
                continue
            if not in_fence and re.match(r"^##\s+Index\s*$", line):
                split_idx = idx
                break
        if split_idx is not None:
            kept = "\n".join(existing_lines[:split_idx]).rstrip("\n")
            prefix = kept if kept.strip() else "# Memory"
        else:
            kept = existing.rstrip("\n")
            prefix = kept if kept.strip() else "# Memory"

    index_lines: list[str] = ["## Index", ""]
    present_families = [f for f in BUNDLE_FAMILIES if f in family_stats]
    if not present_families:
        index_lines.append("_No indexed families._")
    else:
        for fam in present_families:
            recs, sub_dirs = family_stats[fam]
            active_count = sum(1 for r in recs if not r.is_archived)
            archived_count = sum(1 for r in recs if r.is_archived)
            index_lines.append(
                f"- [{fam.upper()}]({fam}/{fam}.md): {active_count} active, {archived_count} archived"
            )
            ordered_dirs = _order_subsystems(
                [d.name for d in sub_dirs], canonical_subsystems
            )
            for sub in ordered_dirs:
                sub_active = sum(
                    1 for r in recs if r.dir_sub_system == sub and not r.is_archived
                )
                index_lines.append(
                    f"  - [{sub}]({fam}/{sub}/index.md) ({sub_active} active)"
                )

    return prefix + "\n\n" + "\n".join(index_lines) + "\n"


def _plan_bundle_outputs(
    bundle_root: Path,
    selected_family: str,
) -> dict[Path, str]:
    """Build `{target_path: rendered_content}` for bundle compilation."""
    canonical_subsystems = mc.load_subsystems(bundle_root)
    all_present: dict[str, tuple[list[BundleRecord], list[Path]]] = {}
    for fam in BUNDLE_FAMILIES:
        if (bundle_root / fam).is_dir():
            all_present[fam] = _scan_family(bundle_root, fam)

    target_families = (
        list(all_present.keys())
        if selected_family == "all"
        else ([selected_family] if selected_family in all_present else [])
    )

    outputs: dict[Path, str] = {}
    outputs[bundle_root / "index.md"] = _render_bundle_root_index(
        bundle_root, all_present, canonical_subsystems
    )
    outputs[bundle_root / "MEMORY.md"] = _render_memory_md(
        bundle_root, all_present, canonical_subsystems
    )

    for fam in target_families:
        recs, sub_dirs = all_present[fam]
        outputs[bundle_root / fam / f"{fam}.md"] = _render_family_index(
            fam, recs, sub_dirs, canonical_subsystems
        )
        for sub_dir in sub_dirs:
            sub_recs = [r for r in recs if r.dir_sub_system == sub_dir.name]
            outputs[sub_dir / "index.md"] = _render_subsystem_index(
                fam, sub_dir.name, sub_dir, sub_recs
            )

    return outputs


# ---------------------------------------------------------------------------
# Directives (`--directives <dir>`) scanning & rendering
# ---------------------------------------------------------------------------


def _scan_directives(directives_root: Path, today: date) -> list[DirectiveRecord]:
    cm_root = directives_root / "context_modules"
    if not cm_root.is_dir():
        return []

    records: list[DirectiveRecord] = []
    for md_file in sorted(cm_root.rglob("*.md"), key=lambda p: p.as_posix()):
        rel_cm = md_file.relative_to(cm_root)
        if any(part.startswith(".") for part in rel_cm.parts):
            continue
        if md_file.name.lower() in _SKIP_FILENAMES:
            continue

        raw_text = md_file.read_text(encoding="utf-8")
        fm, body = mc.parse_frontmatter(raw_text)

        rel_from_directives = md_file.relative_to(directives_root).as_posix()
        record_id = str(fm.get("cdr_ref") or fm.get("id") or md_file.stem).strip()
        doc_type = str(fm.get("type") or "Rule").strip()
        title = str(fm.get("title") or _extract_first_heading(body) or md_file.stem).strip()
        description = str(fm.get("description") or title).strip()
        use_when = str(fm.get("x-adlc-use-when") or fm.get("use_when") or "").strip()

        generated = fm.get("generated")
        gen_raw = generated.get("at") if isinstance(generated, dict) else generated
        generated_date = _format_date(gen_raw)

        latest_v = _latest_verified_dt(fm)
        verified_date = latest_v.date().isoformat() if latest_v is not None else "—"

        raw_status = str(fm.get("status") or "stable").strip()
        is_archived = raw_status.lower() in _ARCHIVED_STATUSES or bool(fm.get("superseded_by"))
        is_stale = (not is_archived) and _is_record_stale(fm, today)
        trust_tier = mc.compute_trust_tier(fm)

        records.append(
            DirectiveRecord(
                record_id=record_id,
                rel_path=rel_from_directives,
                doc_type=doc_type,
                title=title,
                description=description,
                generated_date=generated_date,
                verified_date=verified_date,
                status=raw_status,
                is_stale=is_stale,
                is_archived=is_archived,
                trust_tier=trust_tier,
                use_when=use_when,
                path=md_file,
            )
        )

    records.sort(key=lambda r: (_sort_key_id(r.record_id), r.rel_path))
    return records


def _render_directives_cdr_md(records: list[DirectiveRecord]) -> str:
    """Render `<directives>/CDR.md` with derived `stale` badge and NO static `Age` column."""
    active = [r for r in records if not r.is_archived]
    archived = [r for r in records if r.is_archived]

    lines: list[str] = [
        "# Context Directive Records (Derived Index)",
        "",
        "> Auto-generated by `memory-index`. Do not edit manually.",
        "> Source of truth: `context_modules/` module frontmatter.",
        "",
        "## CDR Index",
        "",
    ]

    if not active:
        lines.append("_No active directives._")
    else:
        lines.append(
            "| ID | Path | Type | Description | Generated | Verified | Status | Trust | Use When |"
        )
        lines.append(
            "|----|------|------|-------------|-----------|----------|--------|-------|----------|"
        )
        for rec in active:
            status_cell = f"{rec.status} `stale`" if rec.is_stale else rec.status
            lines.append(
                f"| {_escape_cell(rec.record_id)} | {_escape_cell(rec.rel_path)} "
                f"| {_escape_cell(rec.doc_type)} | {_escape_cell(rec.description)} "
                f"| {_escape_cell(rec.generated_date)} | {_escape_cell(rec.verified_date)} "
                f"| {_escape_cell(status_cell)} | {_escape_cell(rec.trust_tier)} "
                f"| {_escape_cell(rec.use_when)} |"
            )

    if archived:
        lines.extend(["", "## Archived / Deprecated", ""])
        lines.append("| ID | Path | Type | Description | Status |")
        lines.append("|----|------|------|-------------|--------|")
        for rec in archived:
            lines.append(
                f"| {_escape_cell(rec.record_id)} | {_escape_cell(rec.rel_path)} "
                f"| {_escape_cell(rec.doc_type)} | {_escape_cell(rec.description)} "
                f"| {_escape_cell(rec.status)} |"
            )

    return "\n".join(lines) + "\n"


def _humanize_dir_name(name: str) -> str:
    return " ".join(part.capitalize() for part in re.split(r"[-_]+", name) if part)


def _plan_directives_outputs(
    directives_root: Path,
    today: date,
) -> dict[Path, str]:
    outputs: dict[Path, str] = {}
    cm_root = directives_root / "context_modules"
    if not cm_root.is_dir():
        return outputs

    records = _scan_directives(directives_root, today)
    outputs[directives_root / "CDR.md"] = _render_directives_cdr_md(records)

    # Index records by parent directory for deterministic context_modules/**/index.md
    records_by_dir: dict[Path, list[DirectiveRecord]] = {}
    for rec in records:
        if not rec.is_archived:
            records_by_dir.setdefault(rec.path.parent, []).append(rec)

    # Collect all non-hidden directories under context_modules/
    all_dirs: list[Path] = [cm_root]
    for d in sorted(cm_root.rglob("*"), key=lambda p: p.as_posix()):
        if d.is_dir() and not any(
            part.startswith(".") for part in d.relative_to(cm_root).parts
        ):
            all_dirs.append(d)

    for cur_dir in all_dirs:
        child_dirs = sorted(
            [
                c
                for c in cur_dir.iterdir()
                if c.is_dir() and not c.name.startswith(".")
            ],
            key=lambda p: (p.name.lower(), p.name),
        )
        dir_records = sorted(
            records_by_dir.get(cur_dir, []),
            key=lambda r: (r.title.lower(), r.path.name),
        )

        is_cm_root = cur_dir == cm_root
        prefix_fm = ""
        heading = "Context Modules" if is_cm_root else _humanize_dir_name(cur_dir.name)
        if is_cm_root:
            idx_file = cur_dir / "index.md"
            if idx_file.is_file():
                existing = idx_file.read_text(encoding="utf-8")
                raw_fm = _extract_raw_frontmatter(existing)
                parsed_fm, _ = mc.parse_frontmatter(existing)
                if raw_fm and parsed_fm.get("okf_version"):
                    prefix_fm = raw_fm + "\n"
                if parsed_fm.get("title"):
                    heading = str(parsed_fm["title"]).strip()

        lines: list[str] = [f"# {heading}", ""]
        for cdir in child_dirs:
            lines.append(f"* [{_humanize_dir_name(cdir.name)}]({cdir.name}/index.md)")
        for rec in dir_records:
            summary = rec.description or rec.use_when
            if summary and summary.lower() != rec.title.lower():
                lines.append(f"* [{rec.title}]({rec.path.name}) - {summary}")
            else:
                lines.append(f"* [{rec.title}]({rec.path.name})")
        if not child_dirs and not dir_records:
            lines.append("_No active modules._")

        outputs[cur_dir / "index.md"] = prefix_fm + "\n".join(lines) + "\n"

    return outputs


# ---------------------------------------------------------------------------
# CLI entry point
# ---------------------------------------------------------------------------


def compile_indexes(
    *,
    root: Path | None = None,
    directives: Path | None = None,
    family: str = "all",
    check: bool = False,
    today: date | None = None,
) -> tuple[int, list[Path]]:
    """Compile or check indexes. Returns `(exit_code, changed_paths)`."""
    if family not in ALL_FAMILY_CHOICES:
        raise ValueError(f"Unsupported family: {family}")

    effective_today = today or datetime.now(timezone.utc).date()
    planned: dict[Path, str] = {}

    need_bundle = family != "org"
    need_directives = directives is not None and family in ("all", "org", "cdr")

    if family == "org" and directives is None:
        print("error: --family org requires --directives <dir>", file=sys.stderr)
        return 2, []

    bundle_root: Path | None = None
    if need_bundle:
        if root is not None:
            bundle_root = Path(root).resolve()
        else:
            resolved, _kind = mc.resolve_memory_root(Path.cwd())
            bundle_root = resolved

        if bundle_root is not None:
            if not bundle_root.is_dir():
                print(f"error: memory root does not exist: {bundle_root}", file=sys.stderr)
                return 2, []
            planned.update(_plan_bundle_outputs(bundle_root, family))
        elif not need_directives:
            print(
                "error: could not resolve memory root (pass --root <dir>)",
                file=sys.stderr,
            )
            return 2, []

    if need_directives and directives is not None:
        dir_root = Path(directives).resolve()
        if not dir_root.is_dir():
            print(f"error: directives root does not exist: {dir_root}", file=sys.stderr)
            return 2, []
        planned.update(_plan_directives_outputs(dir_root, effective_today))

    changed: list[Path] = []
    for target_path in sorted(planned.keys(), key=lambda p: p.as_posix()):
        desired_bytes = planned[target_path].encode("utf-8")
        current_bytes = target_path.read_bytes() if target_path.is_file() else None
        if current_bytes != desired_bytes:
            changed.append(target_path)
            if not check:
                _atomic_write_text(target_path, planned[target_path])
        elif not check and target_path.is_file() and (target_path.stat().st_mode & 0o777) == 0o600:
            os.chmod(target_path, 0o644)

    if check and changed:
        for path in changed:
            print(f"stale: {path}", file=sys.stderr)
        return 1, changed

    return 0, changed


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="memory-index",
        description="Deterministic OKF v0.3 index compiler for ADLC memory bundles and directives.",
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=None,
        help="Memory bundle root directory (defaults to resolve_memory_root(cwd)).",
    )
    parser.add_argument(
        "--directives",
        type=Path,
        default=None,
        help="Team AI directives repository root for compiling CDR.md and context_modules/**/index.md.",
    )
    parser.add_argument(
        "--family",
        choices=ALL_FAMILY_CHOICES,
        default="all",
        help="Memory family to compile (default: all).",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="Check whether all generated indexes are up to date; exit 1 if any differ without writing.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    code, _changed = compile_indexes(
        root=args.root,
        directives=args.directives,
        family=args.family,
        check=args.check,
    )
    return code


if __name__ == "__main__":
    raise SystemExit(main())
