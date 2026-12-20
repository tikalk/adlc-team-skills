"""Idempotent One-Time Workspace Migration & Repair Tool (docs/adlc/memory -> docs/memory OKF v0.3).

Zero third-party dependencies: Python 3.10+ standard library only.
Zero skills -> adlc-cli coupling.

Capabilities:
  - Maps all drifted `sub-system:` / `feature-area:` values into the 8 canonical
    `docs/memory/subsystems.yml` folders (preserving specifics in `tags:`).
  - Renames boilerplate slugs (`lightweight-*-draft*`, `promoted-from-*`,
    `placeholder-*`, double `-amendment`, >60-char slugs) from H1/title and fixes
    prefix casing (`ADR-`, `PDR-`, `ChDR-`, `CDR-`).
  - Normalizes frontmatter to OKF v0.3 (`type`, `status: draft|stable|deprecated`,
    `x-adlc-sub-system`, `x-adlc-status`, `superseded_by` snake_case, `verified`).
  - Rewrites inbound record->record links to bundle-root `/family/sub-system/file.md`
    (and `/constitution.md`), and converts out-of-bundle relative file links to
    inline repo-path code spans so OKF v0.3 bundle link checks pass without altering
    decision prose.
  - Appends every moved/renamed path to `docs/memory/MIGRATION.md`.
  - Creates `docs/memory/subsystems.yml`, `docs/memory/index.md` (`okf_version: "0.3"`),
    and `docs/memory/MEMORY.md` (if absent), migrates `constitution.md`, and removes
    stale `docs/adlc/memory/` and `.adlc/memory/` remnants via `git mv` / `git rm`
    when inside a git repository.
"""

from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
import re
import shutil
import subprocess
import sys
from typing import Any

_LIB_DIR = Path(__file__).resolve().parent
if str(_LIB_DIR) not in sys.path:
    sys.path.insert(0, str(_LIB_DIR))

import memory_core as mc  # noqa: E402
import memory_index as mi  # noqa: E402

CANONICAL_SUBSYSTEMS: tuple[str, ...] = (
    "execution-harness",
    "control-plane",
    "knowledge-plane",
    "spec-harness",
    "factory-dashboard",
    "observability-plane",
    "safety",
    "system",
)

_CANONICAL_SET = frozenset(CANONICAL_SUBSYSTEMS)

_FAMILY_TYPES: dict[str, str] = {
    "adr": "ADR",
    "pdr": "PDR",
    "chdr": "ChDR",
    "cdr": "CDR",
}

_FAMILY_PREFIXES: dict[str, str] = {
    "adr": "ADR-",
    "pdr": "PDR-",
    "chdr": "ChDR-",
    "cdr": "CDR-",
}

_SKIP_FILENAMES = frozenset({"index.md", "log.md", "memory.md", "migration.md", "readme.md"})
_EXTERNAL_SCHEMES = ("http://", "https://", "mailto:", "ftp://", "tel:")
_MAX_SLUG_LENGTH = 60

_BOILERPLATE_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("lightweight-*-draft*", re.compile(r"lightweight-[a-z0-9-]*draft", re.IGNORECASE)),
    ("promoted-from-*", re.compile(r"promoted-from-", re.IGNORECASE)),
    ("placeholder-*", re.compile(r"placeholder-", re.IGNORECASE)),
    ("double -amendment", re.compile(r"-amendment.*-amendment", re.IGNORECASE)),
)

# Exact + prefix/keyword canonical taxonomy rules (evaluated in order)
_EXACT_SUBSYSTEM_MAP: dict[str, str] = {
    "execution-harness": "execution-harness",
    "control-plane": "control-plane",
    "knowledge-plane": "knowledge-plane",
    "spec-harness": "spec-harness",
    "factory-dashboard": "factory-dashboard",
    "observability-plane": "observability-plane",
    "safety": "safety",
    "system": "system",
    "core": "system",
    "platform": "system",
    "factory": "system",
    "factory-lifecycle": "system",
    "adlc-cli": "execution-harness",
    "deployment-plane": "execution-harness",
    "agent-configuration": "execution-harness",
    "adlc-team-skills": "knowledge-plane",
    "learning-loop": "knowledge-plane",
    "knowledge-context": "knowledge-plane",
    "great-filter": "control-plane",
    "intake-surfaces": "control-plane",
    "factory-release": "control-plane",
    "outer-loop-critique": "control-plane",
    "notifications": "control-plane",
    "hitl": "control-plane",
    "collaboration": "control-plane",
    "evals-taste": "observability-plane",
    "factory-cost": "observability-plane",
    "demo-facilitation": "spec-harness",
    "security": "safety",
    "guardrails": "safety",
}

# Ordered keyword rules for compound / parenthetical / drifted sub-system strings
_KEYWORD_SUBSYSTEM_RULES: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\b(safety|security|guardrail|redaction|trust|autonomy-policy|secret)\b", re.I), "safety"),
    (re.compile(r"\bfactory-dashboard\b|\bdashboard\b", re.I), "factory-dashboard"),
    (re.compile(r"\bobservability-plane\b|\bobservability\b|\bfinops\b|\btelemetry\b|\bevals-taste\b|\bfactory-cost\b", re.I), "observability-plane"),
    (re.compile(r"\bknowledge-plane\b|\bteam-boot\b|\blearning-loop\b|\bdirectives\b|\bmemory\b|\bgraphify\b|\bsmart-router\b|\bheadroom\b", re.I), "knowledge-plane"),
    (re.compile(r"\bspec-harness\b|\bmission-sdd\b|\bdemo-facilitation\b|\bproduct-plan\b", re.I), "spec-harness"),
    (
        re.compile(
            r"\bcontrol-plane\b|\btracker-integration\b|\bintake\b|\btriage\b|\bqueue\b|"
            r"\breview\b|\bgreat-filter\b|\brelease\b|\bintent\b|\borchestrator\b|\bdispatch\b|"
            r"\bnotification\b|\bhitl\b|\bgate\b|\bslack\b|\bwebhooks?\b|\bpr\s+lifecycle\b",
            re.I,
        ),
        "control-plane",
    ),
    (
        re.compile(
            r"\bexecution-harness\b|\bexecutor\b|\bdeployment-plane\b|\badlc-cli\b|"
            r"\bagentic\s+container\b|\bcontainer\b|\bremote-lane\b|\bremote\s+lane\b|"
            r"\bworktree\b|\bargo\b|\bcoder\b|\bhost-side\b|\bsandbox\b|\bruntime\b|\bprovider\b",
            re.I,
        ),
        "execution-harness",
    ),
    (re.compile(r"\bsystem\b|\bfactory\b|\bcore\b|\bplatform\b|\ball\b|\bmaintenance\b|\bbootstrap\b", re.I), "system"),
)


@dataclass(frozen=True)
class PlannedMove:
    family: str
    old_rel: str  # relative to repo root, e.g. docs/adlc/memory/adr/ADR-foo.md
    new_rel: str  # relative to docs/memory, e.g. adr/control-plane/ADR-foo.md
    old_name: str
    new_name: str
    sub_system: str
    raw_sub_system: str
    extra_tags: tuple[str, ...]
    renamed_reason: str | None


def _slugify(text: str) -> str:
    s = text.lower()
    s = s.replace("`", "").replace("'", "").replace('"', "")
    s = re.sub(r"[^a-z0-9]+", "-", s)
    s = re.sub(r"-{2,}", "-", s).strip("-")
    return s


def _truncate_slug(slug: str, max_len: int = _MAX_SLUG_LENGTH) -> str:
    if len(slug) <= max_len:
        return slug
    cut = slug[:max_len]
    if "-" in cut:
        # Prefer trimming at a word boundary if it keeps at least 60% of max_len
        boundary = cut.rsplit("-", 1)[0]
        if len(boundary) >= int(max_len * 0.6):
            return boundary.rstrip("-")
    return cut.rstrip("-")


def _extract_heading(body: str) -> str:
    for line in body.splitlines():
        m = re.match(r"^#{1,2}\s+(.+?)\s*$", line)
        if m:
            return m.group(1).strip()
    return ""


def _extract_legacy_section_value(body: str, heading: str) -> str | None:
    pattern = re.compile(
        rf"^###\s+{re.escape(heading)}\s*$\n+([^\n#]+)",
        re.IGNORECASE | re.MULTILINE,
    )
    m = pattern.search(body)
    if not m:
        return None
    val = m.group(1).strip()
    val = re.sub(r"^\*\*(.+?)\*\*$", r"\1", val).strip()
    return val or None


def _clean_title(raw_title: str) -> str:
    """Strip leading ID / boilerplate prefix from a heading or title."""
    t = raw_title.strip()
    # Strip leading markdown ID prefix like "ADR-foo: Title" or "PDR-046: Title" or "ADR-foo Amendment 1: Title"
    m_amend = re.match(
        r"^(?:ADR|PDR|ChDR|CHDR|CDR)-[A-Za-z0-9_-]+\s+(Amendment(?:\s+\d+)?)\s*[:—–-]\s*(.+)$",
        t,
        re.IGNORECASE,
    )
    if m_amend:
        return f"{m_amend.group(1)}: {m_amend.group(2).strip()}"

    m_pref = re.match(
        r"^(?:ADR|PDR|ChDR|CHDR|CDR)-[A-Za-z0-9_-]+\s*[:—–]\s*(.+)$",
        t,
        re.IGNORECASE,
    )
    if m_pref:
        return m_pref.group(1).strip()

    return t


def map_subsystem(
    raw_value: str | None,
    *,
    fallback_text: str = "",
) -> tuple[str | None, list[str]]:
    """Map a drifted sub-system / feature-area string to one of the 8 canonical sub-systems.

    Returns ``(canonical_subsystem, extra_tags)``. Preserves non-canonical specifics
    as slugified tags.
    """
    extra_tags: list[str] = []
    raw = (raw_value or "").strip()

    if raw:
        low = raw.lower().strip()
        if low in _EXACT_SUBSYSTEM_MAP:
            canon = _EXACT_SUBSYSTEM_MAP[low]
            if low != canon:
                tag = _slugify(low)
                if tag and tag != canon:
                    extra_tags.append(tag)
            return canon, extra_tags

        # Check primary token before comma / slash / paren if it's an exact canonical subsystem
        first_part = re.split(r"[,/(]", low, maxsplit=1)[0].strip()
        if first_part in _CANONICAL_SET:
            # Preserve the rest as tags
            rest = raw[len(first_part) :].strip(" ,/()")
            if rest:
                for tok in re.split(r"[,/+]", rest):
                    tag = _slugify(tok)
                    if tag and tag != first_part and tag not in extra_tags:
                        extra_tags.append(tag)
            return first_part, extra_tags

        # Handle "Factory (...)" by inspecting the primary parenthetical token first so
        # "Factory (review)" -> control-plane, "Factory (executor / tracker-integration)" -> execution-harness
        m_factory = re.match(r"^factory\s*\((.+)\)$", raw, re.IGNORECASE)
        if m_factory:
            inner = m_factory.group(1).strip()
            parts = [p.strip() for p in re.split(r"[,/+]", inner) if p.strip()]
            candidates = (parts[:1] + [inner]) if parts else [inner]
            for cand in candidates:
                for pat, target in _KEYWORD_SUBSYSTEM_RULES:
                    if pat.search(cand):
                        for tok in parts:
                            tag = _slugify(f"factory-{tok}")
                            if tag and tag != target and tag not in extra_tags:
                                extra_tags.append(tag)
                        return target, extra_tags

        # General keyword rules on raw value
        for pat, target in _KEYWORD_SUBSYSTEM_RULES:
            if pat.search(raw):
                for tok in re.split(r"[,/+()]+", raw):
                    tag = _slugify(tok)
                    if tag and tag != target and tag not in extra_tags:
                        extra_tags.append(tag)
                return target, extra_tags

    # Fallback: classify from filename + title when frontmatter omitted sub-system
    if fallback_text:
        for pat, target in _KEYWORD_SUBSYSTEM_RULES:
            if pat.search(fallback_text):
                return target, extra_tags
        return "system", extra_tags

    return None, extra_tags


def _needs_slug_rename(filename: str, family: str) -> str | None:
    stem = Path(filename).stem
    prefix = _FAMILY_PREFIXES[family]
    slug = stem[len(prefix) :] if stem.lower().startswith(prefix.lower()) else stem

    for label, pattern in _BOILERPLATE_PATTERNS:
        if pattern.search(stem):
            return label

    if len(slug) > _MAX_SLUG_LENGTH:
        return f"length>{_MAX_SLUG_LENGTH}"

    if filename.lower().startswith(prefix.lower()) and not filename.startswith(prefix):
        return "prefix-casing"

    return None


def _derive_new_filename(
    old_name: str,
    family: str,
    fm: dict[str, Any],
    body: str,
    reason: str,
    used_stems: set[str],
) -> str:
    prefix = _FAMILY_PREFIXES[family]
    old_stem = Path(old_name).stem

    if reason == "prefix-casing":
        base_slug = old_stem[len(prefix) :]
    elif reason == f"length>{_MAX_SLUG_LENGTH}":
        # Preserve existing slug semantics, trimming cleanly to <= 60 chars
        old_slug = old_stem[len(prefix) :] if old_stem.lower().startswith(prefix.lower()) else old_stem
        # Strip trailing numeric collision suffix before truncating if present
        m_num = re.match(r"^(.+)-(\d+)$", old_slug)
        if m_num:
            base_slug = _truncate_slug(m_num.group(1), _MAX_SLUG_LENGTH - len(m_num.group(2)) - 1)
            candidate_slug = f"{base_slug}-{m_num.group(2)}"
            candidate_stem = f"{prefix}{candidate_slug}"
            if candidate_stem.lower() not in used_stems and not any(
                p.search(candidate_stem) for _, p in _BOILERPLATE_PATTERNS
            ):
                return f"{candidate_stem}.md"
        base_slug = _truncate_slug(old_slug, _MAX_SLUG_LENGTH)
    else:
        raw_title = str(fm.get("title") or "").strip() or _extract_heading(body) or old_stem
        cleaned = _clean_title(raw_title)
        slug = _slugify(cleaned)

        # Ensure double-amendment filenames never retain a trailing "-amendment(-N)?"
        slug = re.sub(r"-amendment(?:-\d+)?$", "", slug)
        if reason == "double -amendment" and not slug.startswith("amendment"):
            m_am = re.match(r"^(?:adr|pdr|chdr|cdr)-(amendment(?:-\d+)?)-", old_stem, re.IGNORECASE)
            if m_am:
                slug = f"{m_am.group(1).lower()}-{slug}"

        # Guard against derived slug still matching a boilerplate pattern
        slug = re.sub(r"lightweight-[a-z0-9-]*draft-?", "", slug)
        slug = re.sub(r"promoted-from-", "", slug)
        slug = re.sub(r"placeholder-", "", slug)
        slug = re.sub(r"-{2,}", "-", slug).strip("-")
        if not slug:
            slug = _slugify(old_stem) or "record"
        base_slug = _truncate_slug(slug, _MAX_SLUG_LENGTH)

    candidate_stem = f"{prefix}{base_slug}"
    if candidate_stem.lower() not in used_stems:
        return f"{candidate_stem}.md"

    idx = 2
    while True:
        suffix = f"-{idx}"
        trimmed = _truncate_slug(base_slug, _MAX_SLUG_LENGTH - len(suffix))
        candidate_stem = f"{prefix}{trimmed}{suffix}"
        if candidate_stem.lower() not in used_stems:
            return f"{candidate_stem}.md"
        idx += 1


def _normalize_status(raw_status: str | None) -> tuple[str, str | None, str | None]:
    """Normalize legacy status -> (okf_status, x_adlc_status, extracted_superseded_by)."""
    raw = (raw_status or "").strip()
    if not raw:
        return "stable", None, None

    low = raw.lower()
    # Handle "Accepted (merged into PDR-...)"
    m_merged = re.search(r"merged\s+into\s+((?:ADR|PDR|ChDR|CDR)-[A-Za-z0-9_-]+)", raw, re.IGNORECASE)
    if m_merged:
        return "deprecated", raw, m_merged.group(1)

    if low in ("draft", "proposed", "in-review"):
        return "draft", (low if low != "draft" else None), None

    if low in ("deprecated", "superseded", "archived", "rejected", "obsolete", "withdrawn", "retired"):
        return "deprecated", (low if low != "deprecated" else None), None

    if low in ("stable", "active", "accepted", "completed", "living"):
        return "stable", (low if low != "stable" else None), None

    if low.startswith("accepted"):
        return "stable", raw, None
    if low.startswith("superseded") or low.startswith("deprecated"):
        return "deprecated", raw, None

    return "stable", raw, None


def _yaml_quote(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    return f'"{escaped}"'


def _format_yaml_scalar(value: Any) -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    s = str(value)
    if not s:
        return '""'
    # Quote if string has YAML-special characters, leading/trailing whitespace, or looks like a bool/num
    needs_quote = (
        s != s.strip()
        or any(ch in s for ch in (":", "#", "[", "]", "{", "}", ",", "&", "*", "!", "|", ">", "'", '"', "%", "@", "`", "\n"))
        or s.lower() in ("true", "false", "null", "yes", "no", "on", "off", "~")
        or bool(re.fullmatch(r"-?[0-9]+(?:\.[0-9]+)?", s))
    )
    return _yaml_quote(s) if needs_quote else s


def _format_yaml_value(value: Any, indent: int = 0) -> list[str]:
    pad = " " * indent
    if isinstance(value, list):
        if not value:
            return [f"{pad}[]"]
        if all(isinstance(v, (str, int, float, bool)) or v is None for v in value):
            inline = ", ".join(_format_yaml_scalar(v) for v in value)
            if len(inline) <= 90:
                return [f"[{inline}]"]
        lines: list[str] = []
        for item in value:
            if isinstance(item, dict):
                inline_pairs = ", ".join(
                    f"{k}: {_format_yaml_scalar(v)}" for k, v in item.items()
                )
                lines.append(f"{pad}- {{ {inline_pairs} }}")
            else:
                lines.append(f"{pad}- {_format_yaml_scalar(item)}")
        return lines
    if isinstance(value, dict):
        if not value:
            return ["{}"]
        inline_pairs = ", ".join(
            f"{k}: {_format_yaml_scalar(v)}" for k, v in value.items()
        )
        return [f"{{ {inline_pairs} }}"]
    return [_format_yaml_scalar(value)]


def _render_frontmatter(fm: dict[str, Any]) -> str:
    lines: list[str] = ["---"]
    for key, val in fm.items():
        if val is None:
            continue
        if isinstance(val, list) and val and not (
            all(isinstance(v, (str, int, float, bool)) or v is None for v in val)
            and len(", ".join(_format_yaml_scalar(v) for v in val)) <= 90
        ):
            lines.append(f"{key}:")
            lines.extend(_format_yaml_value(val, indent=2))
        else:
            rendered = _format_yaml_value(val, indent=0)[0]
            lines.append(f"{key}: {rendered}")
    lines.append("---")
    return "\n".join(lines) + "\n"


_SUPERSEDED_BY_ALIASES: dict[str, str] = {
    "adr-amendment-mission-brief-skill-removed-format-contract-retain-amendment-2": "adr-amendment-2-mission-brief-restored-as-lane-carrying.md",
    "adr-amendment-no-factory-yml-file-outer-loop-is-a-workflow-id-fa-amendment-5": "adr-amendment-5-gate-packet-fold-pr-native-packets.md",
    "pdr-push-re-review-is-chart-dispatched-chart-self-heal-escalatio-amendment-2": "pdr-amendment-2-push-re-review-is-chart-dispatched.md",
}


def _resolve_superseded_by(
    raw_sup: str,
    target_map: dict[str, str],
) -> tuple[str, str | None]:
    """Resolve a legacy `superseded-by` value to an OKF v0.3 bundle-root path.

    Returns ``(resolved_path_or_raw, optional_note)``.
    """
    val = raw_sup.strip()
    if not val:
        return "", None
    if val.startswith("/") and val.endswith(".md"):
        return val, None

    low = val.lower()
    if low in _SUPERSEDED_BY_ALIASES:
        aliased = _SUPERSEDED_BY_ALIASES[low]
        if aliased in target_map:
            return target_map[aliased], None

    direct_key = low if low.endswith(".md") else f"{low}.md"
    if direct_key in target_map:
        return target_map[direct_key], None

    # Extract any embedded ADR-/PDR-/ChDR-/CDR- identifier from prose notes
    for m in re.finditer(r"(?:ADR|PDR|ChDR|CHDR|CDR)-[A-Za-z0-9-]+", val):
        cand = m.group(0).lower()
        cand_key = _SUPERSEDED_BY_ALIASES.get(cand, f"{cand}.md")
        if cand_key in target_map:
            note = val if val != m.group(0) else None
            return target_map[cand_key], note

    return val, None


def _normalize_frontmatter(
    fm: dict[str, Any],
    body: str,
    family: str,
    sub_system: str,
    new_stem: str,
    extra_tags: tuple[str, ...],
    target_map: dict[str, str],
) -> dict[str, Any]:
    out: dict[str, Any] = {}
    fam_type = _FAMILY_TYPES[family]

    # Legacy metadata fallback when YAML frontmatter is absent
    legacy_status = _extract_legacy_section_value(body, "Status") if not fm else None
    legacy_date = _extract_legacy_section_value(body, "Date") if not fm else None
    legacy_owner = _extract_legacy_section_value(body, "Owner") if not fm else None
    legacy_category = _extract_legacy_section_value(body, "Category") if not fm else None
    legacy_feature_area = _extract_legacy_section_value(body, "Feature-Area") if not fm else None

    raw_title = str(fm.get("title") or "").strip() or _extract_heading(body) or new_stem
    title = _clean_title(raw_title)

    raw_status = str(fm.get("status") or legacy_status or "").strip()
    okf_status, x_adlc_status, merged_target = _normalize_status(raw_status)

    raw_sup = str(fm.get("superseded_by") or fm.get("superseded-by") or merged_target or "").strip()
    resolved_sup, sup_note = _resolve_superseded_by(raw_sup, target_map)
    if okf_status == "deprecated" and not resolved_sup:
        resolved_sup = "unspecified"

    # Build ordered OKF v0.3 core fields first
    out["type"] = fam_type
    out["title"] = title
    out["status"] = okf_status
    if x_adlc_status:
        out["x-adlc-status"] = x_adlc_status
    out["x-adlc-sub-system"] = sub_system

    # Preserve date
    rec_date = fm.get("date") or legacy_date
    if rec_date is not None and str(rec_date).strip():
        out["date"] = str(rec_date).strip()

    if resolved_sup:
        out["superseded_by"] = resolved_sup
    if sup_note:
        out["x-adlc-superseded-note"] = sup_note

    # Preserve non-family `type` values (e.g. ChDR `abandoned`, ADR `amendment`/`constraint`)
    old_type = str(fm.get("type") or "").strip()
    if old_type and old_type.lower() not in (fam_type.lower(), "decision", "product"):
        out["x-adlc-kind"] = old_type

    # Merge tags
    tags: list[str] = []
    existing_tags = fm.get("tags")
    if isinstance(existing_tags, list):
        for t in existing_tags:
            ts = str(t).strip()
            if ts and ts not in tags:
                tags.append(ts)
    elif isinstance(existing_tags, str) and existing_tags.strip():
        tags.append(existing_tags.strip())
    for t in extra_tags:
        if t and t not in tags:
            tags.append(t)
    if tags:
        out["tags"] = tags

    # Copy remaining preserved frontmatter keys (skipping replaced/normalized keys)
    skip_keys = {
        "type",
        "title",
        "status",
        "x-adlc-status",
        "x-adlc-sub-system",
        "sub-system",
        "sub_system",
        "subsystem",
        "date",
        "superseded_by",
        "superseded-by",
        "tags",
        "id",
    }
    for k, v in fm.items():
        if k in skip_keys or v is None:
            continue
        if isinstance(v, str) and not v.strip():
            continue
        out[k] = v

    # Preserve legacy extracted fields when frontmatter was missing
    if not fm:
        if legacy_owner:
            out["owner"] = legacy_owner
        if legacy_category:
            out["category"] = legacy_category
        if legacy_feature_area:
            out["feature-area"] = legacy_feature_area

    return out


def _rewrite_links_in_body(
    body: str,
    target_map: dict[str, str],
) -> tuple[str, int]:
    """Rewrite markdown link targets outside fenced code blocks and inline code.

    ``target_map`` maps lowercase filename (e.g. ``adr-foo.md``) or stem -> bundle-root
    target (e.g. ``/adr/control-plane/ADR-foo.md``).
    Never alters prose outside link targets.
    """
    lines = body.splitlines(keepends=True)
    out_lines: list[str] = []
    in_fence = False
    fence_marker = ""
    rewrites = 0

    # Match either an inline code span containing a link (preserved verbatim)
    # or a real markdown link (whose label may itself contain backticks).
    token_re = re.compile(
        r"(?P<code>`[^`\n]+`(?![^\[]*\]\([^)\n]+\)))"
        r"|(?P<link>(?<!!)\[(?P<label>[^\]]*)\]\((?P<target>[^)\n]+)\))"
    )

    def _replace_token(m: re.Match[str]) -> str:
        nonlocal rewrites
        if m.group("code") is not None:
            return m.group(0)
        label = m.group("label")
        raw_inner = m.group("target")
        stripped_inner = raw_inner.strip()

        # Preserve optional title part if any
        title_part = ""
        target = stripped_inner
        if target.startswith("<") and ">" in target:
            end_angle = target.index(">")
            title_part = target[end_angle + 1 :]
            target = target[1:end_angle].strip()
        else:
            m_title = re.match(r'^(\S+)(\s+["\'].*)$', target)
            if m_title:
                target = m_title.group(1)
                title_part = m_title.group(2)

        if not target or target.startswith("#") or target.startswith(_EXTERNAL_SCHEMES):
            return m.group(0)

        anchor = ""
        clean = target
        if "#" in clean:
            clean, frag = clean.split("#", 1)
            anchor = "#" + frag

        basename = Path(clean).name.lower()
        if basename in target_map:
            new_target = target_map[basename] + anchor
            if new_target != target:
                rewrites += 1
                return f"[{label}]({new_target}{title_part})"
            return m.group(0)

        if basename == "constitution.md":
            new_target = "/constitution.md" + anchor
            if new_target != target:
                rewrites += 1
                return f"[{label}]({new_target}{title_part})"
            return m.group(0)

        # Out-of-bundle relative links (e.g. ../../adlc-argo-wf/..., ../../../../docs/adlc/...)
        # fail OKF v0.3 bundle link resolution; convert to inline code reference keeping
        # the exact label and repo-relative path without touching surrounding prose.
        if clean.startswith("../") and not clean.startswith("../adr/") and not clean.startswith("../pdr/") and not clean.startswith("../chdr/"):
            repo_rel = re.sub(r"^(?:\.\./)+", "", clean)
            rewrites += 1
            if label and label != repo_rel:
                return f"{label} (`{repo_rel}{anchor}`)"
            return f"`{repo_rel}{anchor}`"

        return m.group(0)

    for line in lines:
        stripped = line.lstrip()
        if not in_fence:
            if stripped.startswith("```"):
                in_fence = True
                fence_marker = "```"
                out_lines.append(line)
                continue
            if stripped.startswith("~~~"):
                in_fence = True
                fence_marker = "~~~"
                out_lines.append(line)
                continue

            out_lines.append(token_re.sub(_replace_token, line))
        else:
            if stripped.startswith(fence_marker):
                in_fence = False
                fence_marker = ""
            out_lines.append(line)

    return "".join(out_lines), rewrites


def plan_migration(repo_root: Path) -> dict[str, Any]:
    """Compute a complete, deterministic migration plan without modifying disk."""
    repo = Path(repo_root).resolve()
    old_root = repo / "docs" / "adlc" / "memory"
    new_root = repo / "docs" / "memory"

    moves: list[PlannedMove] = []
    renames: dict[str, str] = {}
    unmapped_subsystems: list[tuple[str, str]] = []
    collisions: list[str] = []

    if not old_root.is_dir():
        return {
            "repo_root": str(repo),
            "old_root": str(old_root),
            "new_root": str(new_root),
            "moves": [],
            "renames": {},
            "unmapped_subsystems": [],
            "collisions": [],
            "counts_by_family": {},
            "counts_by_subsystem": {},
        }

    for family in ("adr", "pdr", "chdr", "cdr"):
        fam_dir = old_root / family
        if not fam_dir.is_dir():
            continue

        skip_names = set(_SKIP_FILENAMES) | {f"{family}.md"}
        fam_files = [
            f
            for f in sorted(fam_dir.rglob("*.md"), key=lambda p: p.as_posix())
            if not any(part.startswith(".") for part in f.relative_to(fam_dir).parts)
            and f.name.lower() not in skip_names
        ]

        # Seed used_stems with already-migrated files (if any) and non-renamed files in this family
        used_stems: set[str] = set()
        new_fam_dir = new_root / family
        if new_fam_dir.is_dir():
            for existing in new_fam_dir.rglob("*.md"):
                if existing.name.lower() not in skip_names:
                    used_stems.add(existing.stem.lower())

        parsed_entries: list[tuple[Path, dict[str, Any], str, str | None]] = []
        for f in fam_files:
            raw_text = f.read_text(encoding="utf-8")
            fm, body = mc.parse_frontmatter(raw_text)
            reason = _needs_slug_rename(f.name, family)
            if reason is None:
                used_stems.add(f.stem.lower())
            parsed_entries.append((f, fm, body, reason))

        seen_targets: set[str] = set()
        for f, fm, body, reason in parsed_entries:
            raw_sub = (
                fm.get("x-adlc-sub-system")
                or fm.get("sub-system")
                or fm.get("sub_system")
                or fm.get("subsystem")
                or fm.get("feature-area")
            )
            if not raw_sub and not fm:
                raw_sub = _extract_legacy_section_value(body, "Feature-Area")
            raw_sub_str = str(raw_sub).strip() if raw_sub is not None else ""

            fallback_text = f"{f.stem} {fm.get('title') or _extract_heading(body)}"
            canon_sub, extra_tags = map_subsystem(raw_sub_str or None, fallback_text=fallback_text)
            if canon_sub is None or canon_sub not in _CANONICAL_SET:
                unmapped_subsystems.append((f.relative_to(repo).as_posix(), raw_sub_str))
                canon_sub = "system"

            if reason is not None:
                new_name = _derive_new_filename(f.name, family, fm, body, reason, used_stems)
                used_stems.add(Path(new_name).stem.lower())
            else:
                new_name = f.name

            new_rel = f"{family}/{canon_sub}/{new_name}"
            if new_rel.lower() in seen_targets:
                collisions.append(new_rel)
            seen_targets.add(new_rel.lower())

            moves.append(
                PlannedMove(
                    family=family,
                    old_rel=f.relative_to(repo).as_posix(),
                    new_rel=new_rel,
                    old_name=f.name,
                    new_name=new_name,
                    sub_system=canon_sub,
                    raw_sub_system=raw_sub_str,
                    extra_tags=tuple(extra_tags),
                    renamed_reason=reason,
                )
            )
            renames[f.name] = new_rel

    fam_counts = Counter(m.family for m in moves)
    sub_counts = Counter(m.sub_system for m in moves)

    return {
        "repo_root": str(repo),
        "old_root": str(old_root),
        "new_root": str(new_root),
        "moves": moves,
        "renames": renames,
        "unmapped_subsystems": unmapped_subsystems,
        "collisions": collisions,
        "counts_by_family": dict(fam_counts),
        "counts_by_subsystem": dict(sub_counts),
    }


def _is_git_repo(repo_root: Path) -> bool:
    return (repo_root / ".git").exists()


def _git_mv_or_move(repo_root: Path, src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    if _is_git_repo(repo_root):
        proc = subprocess.run(
            ["git", "-C", str(repo_root), "mv", "-f", str(src), str(dst)],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0:
            return
    shutil.move(str(src), str(dst))


def _git_rm_or_unlink(repo_root: Path, path: Path) -> None:
    if not path.exists():
        return
    if _is_git_repo(repo_root):
        proc = subprocess.run(
            ["git", "-C", str(repo_root), "rm", "-rf", "--quiet", str(path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0:
            return
    if path.is_dir():
        shutil.rmtree(path)
    else:
        path.unlink(missing_ok=True)


def _render_subsystems_yml() -> str:
    lines = [
        "# Canonical ADLC memory sub-systems (OKF v0.3)",
        "subsystems:",
    ]
    for sub in CANONICAL_SUBSYSTEMS:
        lines.append(f"  - {sub}")
    return "\n".join(lines) + "\n"


def _ensure_bundle_root_files(new_root: Path, *, has_constitution: bool = False) -> None:
    new_root.mkdir(parents=True, exist_ok=True)

    sub_yml = new_root / "subsystems.yml"
    if not sub_yml.is_file():
        mi._atomic_write_text(sub_yml, _render_subsystems_yml())

    root_idx = new_root / "index.md"
    if not root_idx.is_file():
        mi._atomic_write_text(
            root_idx,
            (
                "---\n"
                'okf_version: "0.3"\n'
                'title: "ADLC Workspace Memory"\n'
                'description: "Canonical OKF v0.3 decision memory bundle organized by sub-system"\n'
                "---\n\n"
                "# ADLC Workspace Memory\n\n"
                "## Families\n"
            ),
        )

    memory_md = new_root / "MEMORY.md"
    if not memory_md.is_file():
        const_note = (
            ", and\n[constitution.md](constitution.md) for workspace principles.\n\n"
            if has_constitution
            else ".\n\n"
        )
        mi._atomic_write_text(
            memory_md,
            (
                "# Workspace Memory\n\n"
                "Canonical OKF v0.3 decision memory store (`docs/memory/`).\n"
                "See [subsystems.yml](subsystems.yml) for the 8 canonical sub-system folders,\n"
                "[MIGRATION.md](MIGRATION.md) for the historical ID/path mapping"
                + const_note
                + "## Index\n"
            ),
        )


def _append_migration_log(
    new_root: Path,
    moves: list[PlannedMove],
) -> None:
    mig_path = new_root / "MIGRATION.md"
    existing = mig_path.read_text(encoding="utf-8") if mig_path.is_file() else "# Migration Map\n"

    section_header = "## OKF v0.3 Consolidation (`docs/adlc/memory/` -> `docs/memory/`)"
    if section_header in existing:
        # Idempotent: avoid duplicating section
        return

    lines: list[str] = [
        existing.rstrip("\n"),
        "",
        section_header,
        "",
        "| Family | Old Path | New Path | Note |",
        "|--------|----------|----------|------|",
    ]
    for m in moves:
        note = f"renamed ({m.renamed_reason})" if m.renamed_reason else "moved"
        lines.append(
            f"| {m.family.upper()} | `{m.old_rel}` | `docs/memory/{m.new_rel}` | {note} |"
        )
    mi._atomic_write_text(mig_path, "\n".join(lines) + "\n")


def apply_migration(repo_root: Path, plan: dict[str, Any] | None = None) -> dict[str, Any]:
    """Execute the migration plan on *repo_root*."""
    repo = Path(repo_root).resolve()
    if plan is None:
        plan = plan_migration(repo)

    old_root = repo / "docs" / "adlc" / "memory"
    new_root = repo / "docs" / "memory"
    moves: list[PlannedMove] = plan["moves"]

    has_const = (old_root / "constitution.md").is_file() or (new_root / "constitution.md").is_file()
    _ensure_bundle_root_files(new_root, has_constitution=has_const)

    # Migrate top-level MIGRATION.md and constitution.md if present in old_root
    for top_file in ("MIGRATION.md", "constitution.md"):
        old_top = old_root / top_file
        new_top = new_root / top_file
        if old_top.is_file():
            if not new_top.is_file():
                _git_mv_or_move(repo, old_top, new_top)
            else:
                _git_rm_or_unlink(repo, old_top)

    # Update constitution.md resource path if migrated
    const_path = new_root / "constitution.md"
    if const_path.is_file():
        const_text = const_path.read_text(encoding="utf-8")
        updated_const = const_text.replace(
            "resource: ./docs/adlc/memory/constitution.md",
            "resource: ./docs/memory/constitution.md",
        )
        if updated_const != const_text:
            mi._atomic_write_text(const_path, updated_const)

    # Build lookup maps for link rewriting & superseded_by updates
    target_map: dict[str, str] = {}
    stem_rename_map: dict[str, str] = {}
    for m in moves:
        bundle_target = f"/{m.new_rel}"
        target_map[m.old_name.lower()] = bundle_target
        target_map[m.new_name.lower()] = bundle_target
        old_stem = Path(m.old_name).stem
        new_stem = Path(m.new_name).stem
        if old_stem != new_stem:
            stem_rename_map[old_stem] = new_stem

    total_link_rewrites = 0
    files_with_rewritten_links = 0

    for m in moves:
        src = repo / m.old_rel
        dst = new_root / m.new_rel
        if not src.is_file():
            continue

        raw_text = src.read_text(encoding="utf-8")
        fm, body = mc.parse_frontmatter(raw_text)

        new_fm = _normalize_frontmatter(
            fm,
            body,
            m.family,
            m.sub_system,
            Path(m.new_name).stem,
            m.extra_tags,
            target_map,
        )
        new_body, rewrites = _rewrite_links_in_body(body, target_map)
        if rewrites > 0:
            total_link_rewrites += rewrites
            files_with_rewritten_links += 1

        # Preserve single leading blank line between frontmatter and body
        body_clean = new_body.lstrip("\r\n")
        rendered = _render_frontmatter(new_fm) + "\n" + body_clean
        if not rendered.endswith("\n"):
            rendered += "\n"

        _git_mv_or_move(repo, src, dst)
        mi._atomic_write_text(dst, rendered)

    if moves:
        _append_migration_log(new_root, moves)

    # Remove stale legacy index files & empty docs/adlc/memory/ + .adlc/memory/ remnants
    for stale_rel in (
        "docs/adlc/memory/adr.md",
        "docs/adlc/memory/pdr.md",
        "docs/adlc/memory/chdr.md",
        "docs/adlc/memory/adr/adr.md",
        "docs/adlc/memory/pdr/pdr.md",
        "docs/adlc/memory/chdr/chdr.md",
    ):
        stale_path = repo / stale_rel
        if stale_path.is_file():
            _git_rm_or_unlink(repo, stale_path)

    # Clean up empty directories under docs/adlc/memory/ and .adlc/memory/
    for legacy_dir in (repo / "docs" / "adlc" / "memory", repo / ".adlc" / "memory"):
        if legacy_dir.is_dir():
            for d in sorted(legacy_dir.rglob("*"), key=lambda p: len(p.parts), reverse=True):
                if d.is_dir():
                    try:
                        d.rmdir()
                    except OSError:
                        pass
            try:
                legacy_dir.rmdir()
            except OSError:
                pass

    return {
        "migrated_records": len(moves),
        "renamed_records": sum(1 for m in moves if m.renamed_reason is not None),
        "total_link_rewrites": total_link_rewrites,
        "files_with_rewritten_links": files_with_rewritten_links,
        "counts_by_family": plan["counts_by_family"],
        "counts_by_subsystem": plan["counts_by_subsystem"],
    }


def _print_dry_run_report(plan: dict[str, Any]) -> None:
    moves: list[PlannedMove] = plan["moves"]
    renamed = [m for m in moves if m.renamed_reason is not None]

    print(f"Migration dry-run for: {plan['repo_root']}")
    print(f"  Records to migrate: {len(moves)}")
    print(f"  By family: {plan['counts_by_family']}")
    print(f"  By canonical sub-system: {plan['counts_by_subsystem']}")
    print(f"  Slugs to rename: {len(renamed)}")
    print(f"  Unmapped sub-systems: {len(plan['unmapped_subsystems'])}")
    print(f"  Slug collisions: {len(plan['collisions'])}")

    if plan["unmapped_subsystems"]:
        print("\nUnmapped sub-systems:")
        for rel, val in plan["unmapped_subsystems"]:
            print(f"  - {rel}: {val!r}")

    if plan["collisions"]:
        print("\nSlug collisions:")
        for col in plan["collisions"]:
            print(f"  - {col}")

    if renamed:
        print("\nPlanned slug renames:")
        for m in renamed:
            print(f"  [{m.renamed_reason}] {m.old_name} -> {m.new_rel}")


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="memory-migrate",
        description="One-time idempotent migrator from docs/adlc/memory/ to OKF v0.3 docs/memory/.",
    )
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path("."),
        help="Repository root directory (default: current directory).",
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--dry-run", action="store_true", help="Print migration plan without modifying files.")
    mode.add_argument("--apply", action="store_true", help="Execute migration and write docs/memory/.")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    plan = plan_migration(args.repo)

    if args.dry_run:
        _print_dry_run_report(plan)
        if plan["unmapped_subsystems"] or plan["collisions"]:
            return 1
        return 0

    if plan["unmapped_subsystems"] or plan["collisions"]:
        _print_dry_run_report(plan)
        print("error: aborting --apply due to unmapped sub-systems or collisions", file=sys.stderr)
        return 1

    summary = apply_migration(args.repo, plan)
    print(
        f"Migrated {summary['migrated_records']} records "
        f"({summary['renamed_records']} renamed, "
        f"{summary['total_link_rewrites']} link rewrites across {summary['files_with_rewritten_links']} files)."
    )
    print(f"By family: {summary['counts_by_family']}")
    print(f"By sub-system: {summary['counts_by_subsystem']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
