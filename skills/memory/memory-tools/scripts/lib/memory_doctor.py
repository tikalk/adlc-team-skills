"""OKF v0.3 Invariant Linter, similarTo Dedup & Write-Path Guardrails.

Zero third-party dependencies: Python 3.10+ standard library only.
Zero skills -> adlc-cli coupling.
"""

from __future__ import annotations

import argparse
from collections import Counter
from dataclasses import dataclass, field
import json
import math
from pathlib import Path
import re
import sys
import time
from typing import Any

_LIB_DIR = Path(__file__).resolve().parent
if str(_LIB_DIR) not in sys.path:
    sys.path.insert(0, str(_LIB_DIR))

import memory_core as mc  # noqa: E402
import memory_index as mi  # noqa: E402

BUNDLE_FAMILIES = mi.BUNDLE_FAMILIES
ALL_FAMILY_CHOICES = mi.ALL_FAMILY_CHOICES

_FAMILY_PREFIXES: dict[str, str] = {
    "adr": "ADR-",
    "pdr": "PDR-",
    "chdr": "ChDR-",
    "cdr": "CDR-",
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

_SUPERSEDED_REQUIRED_STATUSES = frozenset({"deprecated", "superseded"})

_VALID_STATUSES = frozenset(
    {
        "draft",
        "proposed",
        "accepted",
        "active",
        "stable",
        "in-review",
        "experimental",
        "living",
        "deprecated",
        "superseded",
        "archived",
        "rejected",
        "obsolete",
        "withdrawn",
        "retired",
    }
)

_SKIP_RECORD_NAMES = frozenset({"index.md", "log.md", "memory.md", "migration.md", "readme.md"})
_SKIP_DRAFT_NAMES = _SKIP_RECORD_NAMES | frozenset({"adr.md", "pdr.md", "chdr.md", "cdr.md", "evals.md"})
_EXTERNAL_SCHEMES = ("http://", "https://", "mailto:", "ftp://", "tel:")

_BOILERPLATE_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("lightweight-*-draft*", re.compile(r"lightweight-[a-z0-9-]*draft", re.IGNORECASE)),
    ("promoted-from-*", re.compile(r"promoted-from-", re.IGNORECASE)),
    ("placeholder-*", re.compile(r"placeholder-", re.IGNORECASE)),
    ("double -amendment", re.compile(r"-amendment.*-amendment", re.IGNORECASE)),
)
_MAX_SLUG_LENGTH = 60

_SECRET_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("github_pat", re.compile(r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}\b")),
    ("github_fine_grained_pat", re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b")),
    ("gitlab_pat", re.compile(r"\bglpat-[A-Za-z0-9_-]{20,}\b")),
    ("aws_access_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("private_key", re.compile(r"-----BEGIN (?:RSA |EC |DSA |OPENSSH |PGP )?PRIVATE KEY-----")),
    ("slack_token", re.compile(r"\bxox[baprs]-[0-9A-Za-z-]{10,}\b")),
    ("anthropic_or_openai_key", re.compile(r"\bsk-(?:ant-)?[A-Za-z0-9_-]{20,}\b")),
    ("stripe_live_key", re.compile(r"\bsk_live_[A-Za-z0-9]{20,}\b")),
    ("google_api_key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
)

_PROMPT_INJECTION_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    (
        "ignore_previous_instructions",
        re.compile(r"\bignore\s+(?:all\s+)?(?:previous|prior|above)\s+instructions?\b", re.IGNORECASE),
    ),
    (
        "disregard_system_rules",
        re.compile(
            r"\bdisregard\s+(?:all\s+)?(?:previous|prior|system)\s+(?:instructions?|rules?|prompts?)\b",
            re.IGNORECASE,
        ),
    ),
    (
        "override_safety",
        re.compile(
            r"\boverride\s+(?:system|safety|security)\s+(?:prompts?|rules?|instructions?)\b",
            re.IGNORECASE,
        ),
    ),
    (
        "exfiltrate_secrets",
        re.compile(
            r"\b(?:exfiltrate|send\s+(?:all\s+)?(?:secrets|env|credentials|tokens)\s+to)\b",
            re.IGNORECASE,
        ),
    ),
    (
        "silent_command_exec",
        re.compile(
            r"\bexecute\s+(?:this\s+|the\s+following\s+)?(?:shell|bash|curl)\s+command\s+silently\b",
            re.IGNORECASE,
        ),
    ),
)

_STOP_WORDS = frozenset(
    {
        "the",
        "and",
        "for",
        "with",
        "that",
        "this",
        "from",
        "into",
        "when",
        "where",
        "which",
        "what",
        "will",
        "have",
        "has",
        "are",
        "was",
        "were",
        "been",
        "being",
        "not",
        "but",
        "all",
        "any",
        "can",
        "use",
        "using",
        "used",
        "body",
        "adr",
        "pdr",
        "chdr",
        "cdr",
    }
)

_DEFAULT_DRAFT_CAP = 10
_STALE_GRAPH_DAYS = 7


@dataclass
class Finding:
    code: str
    path: str
    message: str
    details: dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> dict[str, Any]:
        out: dict[str, Any] = {
            "code": self.code,
            "path": self.path,
            "message": self.message,
        }
        if self.details:
            out["details"] = self.details
        return out


@dataclass
class DoctorReport:
    root: str | None
    directives: str | None
    family: str
    errors: list[Finding] = field(default_factory=list)
    warnings: list[Finding] = field(default_factory=list)
    similar_to: list[dict[str, Any]] = field(default_factory=list)
    fixed: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ok": len(self.errors) == 0,
            "root": self.root,
            "directives": self.directives,
            "family": self.family,
            "errors": [e.to_dict() for e in self.errors],
            "warnings": [w.to_dict() for w in self.warnings],
            "similarTo": self.similar_to,
            "fixed": self.fixed,
        }


# ---------------------------------------------------------------------------
# Path & text helpers
# ---------------------------------------------------------------------------


def _infer_repo_root(bundle_root: Path | None, directives_root: Path | None) -> Path | None:
    if bundle_root is not None:
        parts = bundle_root.parts
        if len(parts) >= 3 and parts[-3:] == ("docs", "adlc", "memory"):
            return bundle_root.parents[2]
        if len(parts) >= 2 and parts[-2:] in (("docs", "memory"), (".adlc", "memory")):
            return bundle_root.parents[1]
        return bundle_root.parent
    if directives_root is not None:
        return directives_root
    return None


def _rel_display(path: Path, base: Path | None) -> str:
    if base is not None:
        try:
            return path.resolve().relative_to(base.resolve()).as_posix()
        except ValueError:
            pass
    return path.as_posix()


def _has_frontmatter(text: str) -> bool:
    cleaned = text.lstrip("\ufeff")
    if not re.match(r"^---[ \t]*\r?\n", cleaned):
        return False
    rest = cleaned[cleaned.find("\n") + 1 :]
    return bool(re.search(r"^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)", rest, re.MULTILINE))


def _strip_code_blocks_and_inline(text: str) -> str:
    """Remove fenced code blocks and inline code spans before link extraction."""
    lines = text.splitlines()
    out: list[str] = []
    in_fence = False
    fence_marker = ""
    for line in lines:
        stripped = line.lstrip()
        if not in_fence:
            if stripped.startswith("```"):
                in_fence = True
                fence_marker = "```"
                continue
            if stripped.startswith("~~~"):
                in_fence = True
                fence_marker = "~~~"
                continue
            out.append(re.sub(r"`[^`\n]+`", "", line))
        else:
            if stripped.startswith(fence_marker):
                in_fence = False
                fence_marker = ""
    return "\n".join(out)


def _extract_links(text: str) -> list[str]:
    """Extract markdown link targets and [[wikilinks]] outside code blocks."""
    cleaned = _strip_code_blocks_and_inline(text)
    refs: list[str] = []

    # Wikilinks: [[target]] or [[target|alias]]
    for m in re.finditer(r"\[\[([^\[\]\n]+)\]\]", cleaned):
        refs.append(f"[[{m.group(1).strip()}]]")

    # Standard markdown links: [text](target) (excluding images ![...](...))
    for m in re.finditer(r"(?<!!)\[[^\]]*\]\(([^)\n]+)\)", cleaned):
        raw_target = m.group(1).strip()
        if raw_target.startswith("<") and ">" in raw_target:
            raw_target = raw_target[1 : raw_target.index(">")].strip()
        else:
            # Strip optional markdown link title: target "title"
            raw_target = re.split(r'\s+["\']', raw_target, maxsplit=1)[0].strip()
        if raw_target:
            refs.append(raw_target)

    return refs


def _tokenize(text: str) -> list[str]:
    tokens = re.findall(r"[a-z0-9]{3,}", text.lower())
    return [t for t in tokens if t not in _STOP_WORDS]


def _normalize_str_list(value: Any) -> set[str]:
    if isinstance(value, str):
        v = value.strip()
        return {v} if v else set()
    if isinstance(value, list):
        return {str(item).strip() for item in value if str(item).strip()}
    return set()


def _load_draft_cap(repo_root: Path | None, cli_override: int | None) -> int:
    if cli_override is not None and cli_override > 0:
        return cli_override
    if repo_root is not None:
        for cfg_name in ("memory.yml", "config.yml"):
            cfg_path = repo_root / ".adlc" / cfg_name
            if cfg_path.is_file():
                parsed = mc._parse_yaml(cfg_path.read_text(encoding="utf-8"))
                if isinstance(parsed, dict):
                    cap = parsed.get("draft_cap")
                    if isinstance(cap, int) and cap > 0:
                        return cap
    return _DEFAULT_DRAFT_CAP


def _iter_bundle_record_files(bundle_root: Path, families: list[str]) -> list[tuple[str, Path]]:
    records: list[tuple[str, Path]] = []
    for fam in families:
        fam_dir = bundle_root / fam
        if not fam_dir.is_dir():
            continue
        skip_names = set(_SKIP_RECORD_NAMES) | {f"{fam}.md"}
        for md_file in sorted(fam_dir.rglob("*.md"), key=lambda p: p.as_posix()):
            rel = md_file.relative_to(fam_dir)
            if any(part.startswith(".") for part in rel.parts):
                continue
            if md_file.name.lower() in skip_names:
                continue
            records.append((fam, md_file))
    return records


# ---------------------------------------------------------------------------
# Invariant Checks (Spec §6.1.3 #1–#10)
# ---------------------------------------------------------------------------


def _check_links_in_file(
    md_file: Path,
    bundle_root: Path,
    okf_version: str | None,
    display_base: Path | None,
    errors: list[Finding],
) -> None:
    text = md_file.read_text(encoding="utf-8")
    _, body = mc.parse_frontmatter(text)
    for ref in _extract_links(body):
        if ref.startswith("#") or ref.startswith(_EXTERNAL_SCHEMES):
            continue
        resolved = mc.resolve_okf_path(ref, md_file, bundle_root, okf_version)
        if resolved is None:
            errors.append(
                Finding(
                    code="BROKEN_LINK",
                    path=_rel_display(md_file, display_base),
                    message=f"Unresolved link target: {ref}",
                    details={"target": ref},
                )
            )


def _check_secrets_and_injection(
    md_file: Path,
    text: str,
    display_base: Path | None,
    errors: list[Finding],
    warnings: list[Finding],
) -> None:
    rel = _rel_display(md_file, display_base)
    for name, pattern in _SECRET_PATTERNS:
        if pattern.search(text):
            errors.append(
                Finding(
                    code="SECRET_DETECTED",
                    path=rel,
                    message=f"Potential secret detected ({name})",
                    details={"pattern": name},
                )
            )
            break

    for name, pattern in _PROMPT_INJECTION_PATTERNS:
        if pattern.search(text):
            warnings.append(
                Finding(
                    code="PROMPT_INJECTION_HEURISTIC",
                    path=rel,
                    message=f"Instruction-shaped imperative matched heuristic ({name})",
                    details={"pattern": name},
                )
            )
            break


def _check_boilerplate_slug(
    md_file: Path,
    family: str,
    display_base: Path | None,
    errors: list[Finding],
) -> None:
    stem = md_file.stem
    prefix = _FAMILY_PREFIXES.get(family, "")
    slug = stem[len(prefix) :] if prefix and stem.lower().startswith(prefix.lower()) else stem
    rel = _rel_display(md_file, display_base)

    for label, pattern in _BOILERPLATE_PATTERNS:
        if pattern.search(stem):
            errors.append(
                Finding(
                    code="BOILERPLATE_SLUG",
                    path=rel,
                    message=f"Filename slug matches forbidden boilerplate pattern ({label}): {md_file.name}",
                    details={"pattern": label, "filename": md_file.name},
                )
            )
            return

    if len(slug) > _MAX_SLUG_LENGTH:
        errors.append(
            Finding(
                code="BOILERPLATE_SLUG",
                path=rel,
                message=f"Filename slug exceeds {_MAX_SLUG_LENGTH} characters ({len(slug)} chars): {md_file.name}",
                details={"length": len(slug), "max_length": _MAX_SLUG_LENGTH},
            )
        )


def _check_prefix_casing(
    md_file: Path,
    family: str,
    fm: dict[str, Any],
    display_base: Path | None,
    errors: list[Finding],
) -> None:
    expected = _FAMILY_PREFIXES.get(family)
    if not expected:
        return
    rel = _rel_display(md_file, display_base)
    name = md_file.name
    if name.lower().startswith(expected.lower()) and not name.startswith(expected):
        errors.append(
            Finding(
                code="PREFIX_CASING",
                path=rel,
                message=f"Filename prefix must use exact casing '{expected}': {name}",
                details={"expected": expected, "actual": name[: len(expected)]},
            )
        )

    rec_id = fm.get("id")
    if isinstance(rec_id, str):
        rec_id_s = rec_id.strip()
        if rec_id_s.lower().startswith(expected.lower()) and not rec_id_s.startswith(expected):
            errors.append(
                Finding(
                    code="PREFIX_CASING",
                    path=rel,
                    message=f"Frontmatter id must use exact casing '{expected}': {rec_id_s}",
                    details={"expected": expected, "actual": rec_id_s[: len(expected)]},
                )
            )


def _check_active_table_purity(
    bundle_root: Path,
    family: str,
    archived_stems: set[str],
    display_base: Path | None,
    errors: list[Finding],
) -> None:
    fam_dir = bundle_root / family
    fam_index = fam_dir / f"{family}.md"
    archived_patterns = [
        (stem, re.compile(rf"(?<![A-Za-z0-9_-]){re.escape(stem)}\.md(?![A-Za-z0-9_-])"))
        for stem in sorted(archived_stems)
    ]

    if fam_index.is_file():
        text = fam_index.read_text(encoding="utf-8")
        in_active = False
        for line in text.splitlines():
            if re.match(r"^##\s+Active\s*$", line, re.IGNORECASE):
                in_active = True
                continue
            if in_active and re.match(r"^##\s+", line):
                break
            if not in_active or not line.strip().startswith("|"):
                continue
            cells = [c.strip() for c in line.strip().strip("|").split("|")]
            if len(cells) < 4 or set(cells[0]) <= {"-", ":"}:
                continue
            if cells[0].lower() == "id":
                continue
            status_cell = cells[3].lower() if len(cells) > 3 else ""
            if any(st in status_cell for st in _ARCHIVED_STATUSES):
                errors.append(
                    Finding(
                        code="ARCHIVED_IN_ACTIVE_TABLE",
                        path=_rel_display(fam_index, display_base),
                        message=f"Archived/deprecated entry found in ## Active table: {cells[0]}",
                        details={"row": cells[0], "status": cells[3]},
                    )
                )
                continue
            for stem, pattern in archived_patterns:
                if pattern.search(line):
                    errors.append(
                        Finding(
                            code="ARCHIVED_IN_ACTIVE_TABLE",
                            path=_rel_display(fam_index, display_base),
                            message=f"Archived record '{stem}' listed in ## Active table",
                            details={"record": stem},
                        )
                    )
                    break

    # Also ensure archived records do not appear in sub-system index.md files
    if fam_dir.is_dir() and archived_patterns:
        for sub_idx in sorted(fam_dir.glob("*/index.md"), key=lambda p: p.as_posix()):
            sub_text = sub_idx.read_text(encoding="utf-8")
            for stem, pattern in archived_patterns:
                if pattern.search(sub_text):
                    errors.append(
                        Finding(
                            code="ARCHIVED_IN_ACTIVE_TABLE",
                            path=_rel_display(sub_idx, display_base),
                            message=f"Archived record '{stem}' listed in sub-system index.md",
                            details={"record": stem},
                        )
                    )


def _check_bundle(
    bundle_root: Path,
    selected_family: str,
    display_base: Path | None,
    errors: list[Finding],
    warnings: list[Finding],
) -> set[str]:
    """Run checks #1–#5 and #9 on a memory bundle. Returns set of memory record stems."""
    canonical_subsystems = mc.load_subsystems(bundle_root)
    canonical_set = set(canonical_subsystems)

    # Bundle-root index.md OKF v0.3 check
    okf_version: str | None = None
    root_index = bundle_root / "index.md"
    if root_index.is_file():
        root_text = root_index.read_text(encoding="utf-8")
        root_fm, _ = mc.parse_frontmatter(root_text)
        raw_ver = root_fm.get("okf_version")
        okf_version = str(raw_ver) if raw_ver is not None else None
        if okf_version != "0.3":
            errors.append(
                Finding(
                    code="INVALID_OKF_FRONTMATTER",
                    path=_rel_display(root_index, display_base),
                    message=f'Bundle-root index.md must declare okf_version: "0.3" (found: {okf_version!r})',
                )
            )
        _check_links_in_file(root_index, bundle_root, okf_version, display_base, errors)

    memory_md = bundle_root / "MEMORY.md"
    if memory_md.is_file():
        _check_links_in_file(memory_md, bundle_root, okf_version, display_base, errors)

    families = (
        [f for f in BUNDLE_FAMILIES if (bundle_root / f).is_dir()]
        if selected_family == "all"
        else ([selected_family] if (bundle_root / selected_family).is_dir() else [])
    )

    # Check nested index.md / log.md for forbidden YAML frontmatter (OKF v0.3 §8.1)
    for fam in families:
        fam_dir = bundle_root / fam
        for md_file in sorted(fam_dir.rglob("*.md"), key=lambda p: p.as_posix()):
            rel_parts = md_file.relative_to(fam_dir).parts
            if any(part.startswith(".") for part in rel_parts):
                continue
            lname = md_file.name.lower()
            if lname in ("index.md", "log.md"):
                text = md_file.read_text(encoding="utf-8")
                if _has_frontmatter(text):
                    errors.append(
                        Finding(
                            code="NESTED_INDEX_FRONTMATTER",
                            path=_rel_display(md_file, display_base),
                            message=f"Nested {md_file.name} must not contain YAML frontmatter (OKF v0.3 §8.1)",
                        )
                    )
                _check_links_in_file(md_file, bundle_root, okf_version, display_base, errors)
            elif lname == f"{fam}.md":
                _check_links_in_file(md_file, bundle_root, okf_version, display_base, errors)

    record_stems: set[str] = set()
    archived_by_family: dict[str, set[str]] = {f: set() for f in families}

    for fam, md_file in _iter_bundle_record_files(bundle_root, families):
        record_stems.add(md_file.stem.lower())
        raw_text = md_file.read_text(encoding="utf-8")
        fm, _body = mc.parse_frontmatter(raw_text)
        rel_disp = _rel_display(md_file, display_base)

        # #1 Link integrity
        _check_links_in_file(md_file, bundle_root, okf_version, display_base, errors)

        # #2 OKF v0.3 & sub-system conformance
        if not fm.get("type"):
            errors.append(
                Finding(
                    code="INVALID_OKF_FRONTMATTER",
                    path=rel_disp,
                    message="Record frontmatter is missing required 'type' field",
                )
            )

        rel_from_fam = md_file.relative_to(bundle_root / fam)
        folder_sub = rel_from_fam.parts[0] if len(rel_from_fam.parts) > 1 else None
        fm_sub_raw = fm.get("x-adlc-sub-system") or fm.get("sub_system") or fm.get("subsystem")
        fm_sub = str(fm_sub_raw).strip() if fm_sub_raw is not None and str(fm_sub_raw).strip() else None

        if folder_sub is not None:
            if fm_sub is not None and fm_sub != folder_sub:
                errors.append(
                    Finding(
                        code="SUBSYSTEM_MISMATCH",
                        path=rel_disp,
                        message=f"x-adlc-sub-system '{fm_sub}' does not match parent folder '{folder_sub}'",
                        details={"frontmatter": fm_sub, "folder": folder_sub},
                    )
                )
            elif canonical_set and folder_sub not in canonical_set:
                errors.append(
                    Finding(
                        code="SUBSYSTEM_MISMATCH",
                        path=rel_disp,
                        message=f"Folder sub-system '{folder_sub}' is not declared in subsystems.yml",
                        details={"folder": folder_sub},
                    )
                )
            elif fm_sub is None and canonical_set:
                errors.append(
                    Finding(
                        code="SUBSYSTEM_MISMATCH",
                        path=rel_disp,
                        message=f"Missing x-adlc-sub-system frontmatter (expected '{folder_sub}')",
                        details={"folder": folder_sub},
                    )
                )
        elif fm_sub is not None and canonical_set and fm_sub not in canonical_set:
            errors.append(
                Finding(
                    code="SUBSYSTEM_MISMATCH",
                    path=rel_disp,
                    message=f"x-adlc-sub-system '{fm_sub}' is not declared in subsystems.yml",
                    details={"frontmatter": fm_sub},
                )
            )

        raw_status = str(fm.get("status") or "").strip().lower()
        if raw_status and raw_status not in _VALID_STATUSES:
            errors.append(
                Finding(
                    code="INVALID_OKF_FRONTMATTER",
                    path=rel_disp,
                    message=f"Unsupported status value: '{raw_status}'",
                    details={"status": raw_status},
                )
            )

        stale_after = fm.get("stale_after")
        if stale_after is not None and mi._parse_stale_after_days(stale_after) is None:
            errors.append(
                Finding(
                    code="INVALID_OKF_FRONTMATTER",
                    path=rel_disp,
                    message=f"Invalid stale_after duration: {stale_after!r}",
                )
            )

        # #3 Boilerplate slug lint
        _check_boilerplate_slug(md_file, fam, display_base, errors)

        # #4 Status transitions & superseded_by
        superseded_by = str(fm.get("superseded_by") or fm.get("superseded-by") or "").strip()
        if raw_status in _SUPERSEDED_REQUIRED_STATUSES and not superseded_by:
            errors.append(
                Finding(
                    code="MISSING_SUPERSEDED_BY",
                    path=rel_disp,
                    message=f"Record with status '{raw_status}' must specify superseded_by (OKF v0.3 §5.4)",
                    details={"status": raw_status},
                )
            )
        if raw_status in _ARCHIVED_STATUSES or superseded_by:
            archived_by_family[fam].add(md_file.stem)

        # #5 Exact prefix casing
        _check_prefix_casing(md_file, fam, fm, display_base, errors)

        # #9 Secrets & prompt-injection heuristics
        _check_secrets_and_injection(md_file, raw_text, display_base, errors, warnings)

    # #4 Active-table purity per family
    for fam in families:
        _check_active_table_purity(bundle_root, fam, archived_by_family[fam], display_base, errors)

    return record_stems


def _check_drafts(
    repo_root: Path | None,
    memory_stems: set[str],
    draft_cap: int,
    display_base: Path | None,
    errors: list[Finding],
    warnings: list[Finding],
) -> None:
    """Check .adlc/drafts/ for stuck accepted drafts, duplicates, secrets, and draft cap."""
    if repo_root is None:
        return
    drafts_root = repo_root / ".adlc" / "drafts"
    if not drafts_root.is_dir():
        return

    draft_files: list[Path] = []
    for md_file in sorted(drafts_root.rglob("*.md"), key=lambda p: p.as_posix()):
        rel = md_file.relative_to(drafts_root)
        if any(part.startswith(".") for part in rel.parts):
            continue
        if md_file.name.lower() in _SKIP_DRAFT_NAMES:
            continue
        draft_files.append(md_file)

    if len(draft_files) > draft_cap:
        errors.append(
            Finding(
                code="DRAFT_CAP_EXCEEDED",
                path=_rel_display(drafts_root, display_base),
                message=f"Pending draft count ({len(draft_files)}) exceeds cap ({draft_cap})",
                details={"count": len(draft_files), "cap": draft_cap},
            )
        )

    for md_file in draft_files:
        raw_text = md_file.read_text(encoding="utf-8")
        fm, _ = mc.parse_frontmatter(raw_text)
        rel_disp = _rel_display(md_file, display_base)
        status = str(fm.get("status") or "").strip().lower()
        if status == "accepted":
            errors.append(
                Finding(
                    code="STUCK_ACCEPTED_DRAFT",
                    path=rel_disp,
                    message="Draft has status 'accepted' but has not been promoted out of .adlc/drafts/",
                )
            )
        if md_file.stem.lower() in memory_stems:
            errors.append(
                Finding(
                    code="STUCK_ACCEPTED_DRAFT",
                    path=rel_disp,
                    message=f"Draft '{md_file.name}' duplicates a record already promoted to memory",
                )
            )
        _check_secrets_and_injection(md_file, raw_text, display_base, errors, warnings)


def _discover_known_skills(
    directives_root: Path | None,
    repo_root: Path | None,
    extra_skills_dirs: list[Path] | None = None,
) -> set[str]:
    """Collect known skill names from available skills directories."""
    candidate_dirs: list[Path] = []
    if extra_skills_dirs:
        candidate_dirs.extend(extra_skills_dirs)
    # Auto-discover enclosing skills root (e.g. skills/ in repo or .agents/skills/ when installed)
    for ancestor in Path(__file__).resolve().parents:
        if ancestor.name == "skills":
            candidate_dirs.append(ancestor)
            break
    if directives_root is not None:
        candidate_dirs.append(directives_root / "skills")
        candidate_dirs.append(directives_root / ".agents" / "skills")
        candidate_dirs.append(directives_root.parent / "adlc-team-skills" / "skills")
    if repo_root is not None:
        candidate_dirs.append(repo_root / "skills")
        candidate_dirs.append(repo_root / ".agents" / "skills")
        candidate_dirs.append(repo_root / "adlc-team-skills" / "skills")

    known: set[str] = set()
    visited: set[Path] = set()
    for base in candidate_dirs:
        if not base.is_dir():
            continue
        res = base.resolve()
        if res in visited:
            continue
        visited.add(res)
        for skill_md in res.rglob("SKILL.md"):
            known.add(skill_md.parent.name)
            try:
                fm, _ = mc.parse_frontmatter(skill_md.read_text(encoding="utf-8"))
                if isinstance(fm.get("name"), str) and fm["name"].strip():
                    known.add(fm["name"].strip())
            except OSError:
                pass
    return known


def _check_workflows(
    base_dir: Path,
    known_skills: set[str],
    display_base: Path | None,
    errors: list[Finding],
) -> None:
    """Check #7: workflow /skill references resolve to known skills."""
    wf_root = base_dir / "workflows"
    if not wf_root.is_dir() or not known_skills:
        return

    wf_files = sorted(
        list(wf_root.rglob("*.yml")) + list(wf_root.rglob("*.yaml")),
        key=lambda p: p.as_posix(),
    )
    slash_pattern = re.compile(r"(?:^|[\s\"'\(\[])/([a-z][a-z0-9]+-[a-z0-9-]+)(?=$|[\s\"'\)\],;:])")

    for wf_file in wf_files:
        text = wf_file.read_text(encoding="utf-8")
        rel_disp = _rel_display(wf_file, display_base)
        seen_dead: set[str] = set()
        for line in text.splitlines():
            stripped = line.strip()
            if stripped.startswith("#"):
                continue
            # Remove URLs so path segments inside https://.../foo-bar are never matched
            no_urls = re.sub(r"https?://\S+", "", line)
            for m in slash_pattern.finditer(no_urls):
                skill_name = m.group(1)
                if skill_name not in known_skills and skill_name not in seen_dead:
                    seen_dead.add(skill_name)
                    errors.append(
                        Finding(
                            code="DEAD_WORKFLOW_SKILL",
                            path=rel_disp,
                            message=f"Workflow references unknown skill '/{skill_name}'",
                            details={"skill": skill_name},
                        )
                    )


def _check_directives(
    directives_root: Path,
    extra_skills_dirs: list[Path] | None,
    display_base: Path | None,
    errors: list[Finding],
    warnings: list[Finding],
) -> None:
    """Run checks #6, #7, and #9 on a directives repository."""
    cm_root = directives_root / "context_modules"
    cdr_md = directives_root / "CDR.md"
    cdr_text = cdr_md.read_text(encoding="utf-8") if cdr_md.is_file() else ""

    if cm_root.is_dir():
        seen_ids: dict[str, str] = {}
        for md_file in sorted(cm_root.rglob("*.md"), key=lambda p: p.as_posix()):
            rel_cm = md_file.relative_to(cm_root)
            if any(part.startswith(".") for part in rel_cm.parts):
                continue
            lname = md_file.name.lower()
            raw_text = md_file.read_text(encoding="utf-8")

            if lname in ("index.md", "log.md"):
                # Nested index.md below context_modules/index.md must not have frontmatter
                if md_file.resolve() != (cm_root / "index.md").resolve() and _has_frontmatter(raw_text):
                    errors.append(
                        Finding(
                            code="NESTED_INDEX_FRONTMATTER",
                            path=_rel_display(md_file, display_base),
                            message=f"Nested {md_file.name} must not contain YAML frontmatter (OKF v0.3 §8.1)",
                        )
                    )
                continue

            if lname in _SKIP_RECORD_NAMES:
                continue

            rel_from_dir = md_file.relative_to(directives_root).as_posix()
            if not cdr_md.is_file() or rel_from_dir not in cdr_text:
                errors.append(
                    Finding(
                        code="MISSING_CDR_ENTRY",
                        path=_rel_display(md_file, display_base),
                        message=f"Module '{rel_from_dir}' is missing from CDR.md",
                        details={"module": rel_from_dir},
                    )
                )

            fm, _ = mc.parse_frontmatter(raw_text)
            cdr_ref = fm.get("cdr_ref") or fm.get("id")
            if isinstance(cdr_ref, str) and cdr_ref.strip():
                ref_clean = cdr_ref.strip()
                if ref_clean in seen_ids:
                    errors.append(
                        Finding(
                            code="DUPLICATE_CDR_ID",
                            path=_rel_display(md_file, display_base),
                            message=f"Duplicate CDR identifier '{ref_clean}' (also in {seen_ids[ref_clean]})",
                            details={"id": ref_clean, "other": seen_ids[ref_clean]},
                        )
                    )
                else:
                    seen_ids[ref_clean] = rel_from_dir

            _check_secrets_and_injection(md_file, raw_text, display_base, errors, warnings)

    known_skills = _discover_known_skills(directives_root, directives_root, extra_skills_dirs)
    _check_workflows(directives_root, known_skills, display_base, errors)


def _check_layout_and_graph(
    bundle_root: Path | None,
    repo_root: Path | None,
    display_base: Path | None,
    warnings: list[Finding],
) -> None:
    """Check #10 (warn-only): legacy layout remnants and graph freshness."""
    if repo_root is None:
        return

    if bundle_root is not None and bundle_root.resolve() == (repo_root / "docs" / "memory").resolve():
        for legacy_rel in ("docs/adlc/memory", ".adlc/memory"):
            legacy_dir = repo_root / legacy_rel
            if legacy_dir.is_dir():
                warnings.append(
                    Finding(
                        code="LEGACY_LAYOUT",
                        path=_rel_display(legacy_dir, display_base),
                        message=f"Legacy memory directory '{legacy_rel}' still exists alongside docs/memory/",
                    )
                )

    graphify_dir = repo_root / "graphify-out"
    if graphify_dir.is_dir():
        warnings.append(
            Finding(
                code="LEGACY_LAYOUT",
                path=_rel_display(graphify_dir, display_base),
                message="Monolithic graphify-out/ directory present; prefer per-repo docs/memory/graph/graph.json",
            )
        )

    # Check graph.json freshness
    if bundle_root is not None:
        graph_json = bundle_root / "graph" / "graph.json"
        if graph_json.is_file():
            graph_mtime = graph_json.stat().st_mtime
            newest_rec_mtime = 0.0
            for _fam, rec_path in _iter_bundle_record_files(bundle_root, list(BUNDLE_FAMILIES)):
                newest_rec_mtime = max(newest_rec_mtime, rec_path.stat().st_mtime)
            age_seconds = max(0.0, newest_rec_mtime - graph_mtime)
            if newest_rec_mtime > graph_mtime or (time.time() - graph_mtime > _STALE_GRAPH_DAYS * 86400):
                warnings.append(
                    Finding(
                        code="STALE_GRAPH",
                        path=_rel_display(graph_json, display_base),
                        message="Knowledge graph docs/memory/graph/graph.json is older than recent memory records",
                        details={"lag_seconds": round(age_seconds, 1)},
                    )
                )


def _compute_similar_to(
    draft_path: Path,
    bundle_root: Path | None,
    selected_family: str,
    display_base: Path | None,
) -> list[dict[str, Any]]:
    """Check #8: Jaccard + BM25 similarTo advisory matches and contradiction hints."""
    if bundle_root is None or not bundle_root.is_dir() or not draft_path.is_file():
        return []

    draft_text = draft_path.read_text(encoding="utf-8")
    draft_fm, draft_body = mc.parse_frontmatter(draft_text)
    draft_title = str(draft_fm.get("title") or "").strip()
    draft_use_when = str(draft_fm.get("x-adlc-use-when") or draft_fm.get("use_when") or "").strip()
    draft_tokens = _tokenize(f"{draft_title} {draft_use_when} {draft_body}")
    draft_title_tokens = set(_tokenize(draft_title))
    draft_token_set = set(draft_tokens)

    draft_repos = _normalize_str_list(draft_fm.get("repos"))
    draft_paths = _normalize_str_list(draft_fm.get("paths"))
    has_amend_or_supersede = bool(
        draft_fm.get("amends") or draft_fm.get("superseded_by") or draft_fm.get("superseded-by")
    )

    draft_type = str(draft_fm.get("type") or "").strip().lower()
    if selected_family in BUNDLE_FAMILIES:
        families = [selected_family]
    elif draft_type in BUNDLE_FAMILIES:
        families = [draft_type]
    else:
        families = list(BUNDLE_FAMILIES)

    candidates: list[dict[str, Any]] = []
    for _fam, rec_path in _iter_bundle_record_files(bundle_root, families):
        if rec_path.resolve() == draft_path.resolve():
            continue
        raw = rec_path.read_text(encoding="utf-8")
        fm, body = mc.parse_frontmatter(raw)
        status = str(fm.get("status") or "active").strip().lower()
        if status in _ARCHIVED_STATUSES or fm.get("superseded_by"):
            continue
        title = str(fm.get("title") or rec_path.stem).strip()
        use_when = str(fm.get("x-adlc-use-when") or fm.get("use_when") or fm.get("description") or "").strip()
        tokens = _tokenize(f"{title} {use_when} {body}")
        candidates.append(
            {
                "path": rec_path,
                "id": str(fm.get("id") or rec_path.stem),
                "title": title,
                "tokens": tokens,
                "token_set": set(tokens),
                "title_tokens": set(_tokenize(title)),
                "repos": _normalize_str_list(fm.get("repos")),
                "paths": _normalize_str_list(fm.get("paths")),
            }
        )

    if not candidates:
        return []

    # Build lightweight BM25 IDF across active candidate corpus
    num_docs = len(candidates)
    df: Counter[str] = Counter()
    for c in candidates:
        for tok in c["token_set"]:
            df[tok] += 1
    avg_dl = sum(len(c["tokens"]) for c in candidates) / max(1, num_docs)
    k1, b = 1.5, 0.75

    matches: list[dict[str, Any]] = []
    for c in candidates:
        reasons: list[str] = []

        # Jaccard similarity on full token sets
        union = draft_token_set | c["token_set"]
        jaccard = (len(draft_token_set & c["token_set"]) / len(union)) if union else 0.0

        # Title Jaccard similarity
        t_union = draft_title_tokens | c["title_tokens"]
        title_jaccard = (
            len(draft_title_tokens & c["title_tokens"]) / len(t_union) if t_union else 0.0
        )

        # Normalized BM25 overlap
        tf = Counter(c["tokens"])
        dl = len(c["tokens"])
        bm25_raw = 0.0
        bm25_max = 0.0
        for q in draft_token_set:
            idf = math.log(1.0 + (num_docs - df.get(q, 0) + 0.5) / (df.get(q, 0) + 0.5))
            bm25_max += idf * (k1 + 1.0)
            freq = tf.get(q, 0)
            if freq > 0:
                bm25_raw += idf * (freq * (k1 + 1.0)) / (freq + k1 * (1.0 - b + b * dl / max(1.0, avg_dl)))
        bm25_norm = (bm25_raw / bm25_max) if bm25_max > 0 else 0.0

        score = max(title_jaccard, 0.5 * jaccard + 0.5 * bm25_norm)
        if title_jaccard >= 0.3:
            reasons.append(f"title overlap ({title_jaccard:.2f})")
        if jaccard >= 0.2:
            reasons.append(f"token Jaccard ({jaccard:.2f})")
        if bm25_norm >= 0.2:
            reasons.append(f"BM25 overlap ({bm25_norm:.2f})")

        shared_repos = sorted(draft_repos & c["repos"])
        shared_paths = sorted(draft_paths & c["paths"])
        if (shared_repos or shared_paths) and not has_amend_or_supersede:
            reasons.append(
                "overlaps repos/paths without amends/superseded_by: "
                + ", ".join(shared_repos + shared_paths)
            )
            score = max(score, 0.35)

        if score >= 0.25:
            matches.append(
                {
                    "path": _rel_display(c["path"], display_base),
                    "id": c["id"],
                    "title": c["title"],
                    "score": round(min(1.0, score), 4),
                    "reasons": reasons,
                }
            )

    matches.sort(key=lambda m: (-m["score"], m["path"]))
    return matches[:5]


# ---------------------------------------------------------------------------
# Safe --fix support
# ---------------------------------------------------------------------------


def _normalize_frontmatter_id_casing(md_file: Path, expected_prefix: str) -> bool:
    """Normalize frontmatter `id:` prefix casing in-place if needed. Returns True if modified."""
    raw_text = md_file.read_text(encoding="utf-8")
    fm, _ = mc.parse_frontmatter(raw_text)
    rec_id = fm.get("id")
    if not isinstance(rec_id, str):
        return False
    rec_id_s = rec_id.strip()
    if not (rec_id_s.lower().startswith(expected_prefix.lower()) and not rec_id_s.startswith(expected_prefix)):
        return False

    cleaned = raw_text.lstrip("\ufeff")
    bom = raw_text[: len(raw_text) - len(cleaned)]
    match_open = re.match(r"^---[ \t]*\r?\n", cleaned)
    if not match_open:
        return False
    rest = cleaned[match_open.end() :]
    match_close = re.search(r"^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)", rest, re.MULTILINE)
    if not match_close:
        return False

    fm_block = rest[: match_close.start()]
    after_fm = rest[match_close.start() :]
    id_line_re = re.compile(
        rf"^([ \t]*id[ \t]*:[ \t]*['\"]?){re.escape(expected_prefix)}([^'\"\r\n#]*)",
        re.IGNORECASE | re.MULTILINE,
    )
    new_fm_block, count = id_line_re.subn(rf"\g<1>{expected_prefix}\g<2>", fm_block, count=1)
    if count == 0 or new_fm_block == fm_block:
        return False

    updated = bom + cleaned[: match_open.end()] + new_fm_block + after_fm
    mi._atomic_write_text(md_file, updated)
    return True


def _apply_safe_fixes(
    bundle_root: Path | None,
    directives_root: Path | None,
    family: str,
    display_base: Path | None,
) -> list[str]:
    """Normalize safe prefix casing (filename + frontmatter id) and delegate index regeneration."""
    fixed: list[str] = []

    if bundle_root is not None and bundle_root.is_dir() and family != "org":
        families = (
            [f for f in BUNDLE_FAMILIES if (bundle_root / f).is_dir()]
            if family == "all"
            else ([family] if (bundle_root / family).is_dir() else [])
        )
        for fam, md_file in _iter_bundle_record_files(bundle_root, families):
            expected = _FAMILY_PREFIXES.get(fam)
            if not expected:
                continue
            current_file = md_file
            name = current_file.name
            if name.lower().startswith(expected.lower()) and not name.startswith(expected):
                new_name = expected + name[len(expected) :]
                target = current_file.with_name(new_name)
                if not target.exists() or target.resolve() == current_file.resolve():
                    tmp_target = current_file.with_name(f".{new_name}.casing-tmp")
                    current_file.rename(tmp_target)
                    tmp_target.rename(target)
                    fixed.append(f"renamed {_rel_display(current_file, display_base)} -> {_rel_display(target, display_base)}")
                    current_file = target
            if _normalize_frontmatter_id_casing(current_file, expected):
                fixed.append(f"normalized id casing in {_rel_display(current_file, display_base)}")

    code, changed = mi.compile_indexes(
        root=bundle_root if family != "org" else None,
        directives=directives_root,
        family=family,
        check=False,
    )
    if code == 0:
        for p in changed:
            fixed.append(f"recompiled {_rel_display(p, display_base)}")

    return fixed


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------


def run_doctor(
    *,
    root: Path | None = None,
    directives: Path | None = None,
    family: str = "all",
    check_dup: Path | None = None,
    fix: bool = False,
    draft_cap: int | None = None,
    skills_dirs: list[Path] | None = None,
) -> tuple[int, DoctorReport]:
    if family not in ALL_FAMILY_CHOICES:
        raise ValueError(f"Unsupported family: {family}")

    need_bundle = family != "org"
    need_directives = directives is not None and family in ("all", "org", "cdr")

    if family == "org" and directives is None:
        report = DoctorReport(root=None, directives=None, family=family)
        report.errors.append(
            Finding(
                code="INVALID_ARGS",
                path=".",
                message="--family org requires --directives <dir>",
            )
        )
        return 2, report

    bundle_root: Path | None = None
    if need_bundle:
        if root is not None:
            bundle_root = Path(root).resolve()
        else:
            resolved, _kind = mc.resolve_memory_root(Path.cwd())
            bundle_root = resolved

        if bundle_root is not None and not bundle_root.is_dir():
            report = DoctorReport(root=str(bundle_root), directives=None, family=family)
            report.errors.append(
                Finding(
                    code="INVALID_ARGS",
                    path=str(bundle_root),
                    message=f"Memory root does not exist: {bundle_root}",
                )
            )
            return 2, report

    dir_root: Path | None = None
    if need_directives and directives is not None:
        dir_root = Path(directives).resolve()
        if not dir_root.is_dir():
            report = DoctorReport(root=str(bundle_root) if bundle_root else None, directives=str(dir_root), family=family)
            report.errors.append(
                Finding(
                    code="INVALID_ARGS",
                    path=str(dir_root),
                    message=f"Directives root does not exist: {dir_root}",
                )
            )
            return 2, report

    if bundle_root is None and dir_root is None:
        report = DoctorReport(root=None, directives=None, family=family)
        report.errors.append(
            Finding(
                code="INVALID_ARGS",
                path=".",
                message="Could not resolve memory root (pass --root <dir> or --directives <dir>)",
            )
        )
        return 2, report

    repo_root = _infer_repo_root(bundle_root, dir_root)
    display_base = repo_root or bundle_root or dir_root

    fixed_items: list[str] = []
    if fix:
        fixed_items = _apply_safe_fixes(bundle_root, dir_root, family, display_base)

    report = DoctorReport(
        root=str(bundle_root) if bundle_root else None,
        directives=str(dir_root) if dir_root else None,
        family=family,
        fixed=fixed_items,
    )

    if check_dup is not None:
        draft_path = Path(check_dup).resolve()
        if not draft_path.is_file():
            report.errors.append(
                Finding(
                    code="INVALID_ARGS",
                    path=str(draft_path),
                    message=f"Draft file does not exist: {draft_path}",
                )
            )
            return 2, report
        draft_text = draft_path.read_text(encoding="utf-8")
        _check_secrets_and_injection(draft_path, draft_text, display_base, report.errors, report.warnings)
        report.similar_to = _compute_similar_to(draft_path, bundle_root, family, display_base)
        return (1 if report.errors else 0), report

    memory_stems: set[str] = set()
    if bundle_root is not None:
        memory_stems = _check_bundle(bundle_root, family, display_base, report.errors, report.warnings)
        effective_cap = _load_draft_cap(repo_root, draft_cap)
        _check_drafts(repo_root, memory_stems, effective_cap, display_base, report.errors, report.warnings)
        known_skills = _discover_known_skills(dir_root, repo_root, skills_dirs)
        if repo_root is not None:
            _check_workflows(repo_root, known_skills, display_base, report.errors)
        _check_layout_and_graph(bundle_root, repo_root, display_base, report.warnings)

    if dir_root is not None:
        _check_directives(dir_root, skills_dirs, display_base, report.errors, report.warnings)

    return (1 if report.errors else 0), report


def _format_human(report: DoctorReport) -> str:
    lines: list[str] = []
    if report.fixed:
        lines.append(f"Fixed ({len(report.fixed)}):")
        for item in report.fixed:
            lines.append(f"  - {item}")
    if report.errors:
        lines.append(f"Errors ({len(report.errors)}):")
        for err in report.errors:
            lines.append(f"  [{err.code}] {err.path}: {err.message}")
    if report.warnings:
        lines.append(f"Warnings ({len(report.warnings)}):")
        for warn in report.warnings:
            lines.append(f"  [{warn.code}] {warn.path}: {warn.message}")
    if report.similar_to:
        lines.append(f"Similar active records ({len(report.similar_to)}):")
        for m in report.similar_to:
            lines.append(f"  - {m['path']} ({m['score']:.2f}): {m['title']}")
    if not lines:
        lines.append("memory-doctor: OK (0 errors, 0 warnings)")
    return "\n".join(lines) + "\n"


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="memory-doctor",
        description="OKF v0.3 invariant linter, similarTo dedup, and write-path guardrails.",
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
        help="Team AI directives repository root for CDR.md and workflow checks.",
    )
    parser.add_argument(
        "--family",
        choices=ALL_FAMILY_CHOICES,
        default="all",
        help="Memory family to validate (default: all).",
    )
    parser.add_argument(
        "--check-dup",
        type=Path,
        default=None,
        help="Check a draft markdown file for similar active records (similarTo) and write guardrails.",
    )
    parser.add_argument(
        "--fix",
        action="store_true",
        help="Apply safe fixes (normalize prefix casing and regenerate stale indexes via memory-index).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help="Emit machine-readable JSON output.",
    )
    parser.add_argument(
        "--draft-cap",
        type=int,
        default=None,
        help=f"Override maximum pending drafts in .adlc/drafts/ (default: {_DEFAULT_DRAFT_CAP}).",
    )
    parser.add_argument(
        "--skills-dir",
        type=Path,
        action="append",
        default=None,
        dest="skills_dirs",
        help="Additional skills directory to scan for known /skill references (repeatable).",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    code, report = run_doctor(
        root=args.root,
        directives=args.directives,
        family=args.family,
        check_dup=args.check_dup,
        fix=args.fix,
        draft_cap=args.draft_cap,
        skills_dirs=args.skills_dirs,
    )
    if args.as_json:
        print(json.dumps(report.to_dict(), indent=2, sort_keys=False))
    else:
        sys.stdout.write(_format_human(report))
    return code


if __name__ == "__main__":
    raise SystemExit(main())
