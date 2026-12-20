"""OKF v0.3 core library for ADLC memory-tools.

Zero third-party dependencies: Python 3.10+ standard library only.
Zero skills -> adlc-cli coupling.
"""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
import re
import subprocess
from typing import Any

_DECISION_FAMILIES = ("adr", "pdr", "chdr")
_CANONICAL_FAMILIES = ("adr", "pdr", "chdr", "cdr")
_EXTERNAL_SCHEMES = ("http://", "https://", "mailto:", "ftp://", "tel:")


# ---------------------------------------------------------------------------
# Memory-root resolution
# ---------------------------------------------------------------------------


def _memory_dir_has_marker(mem_dir: Path, kind: str) -> bool:
    """Return True if *mem_dir* carries a valid memory store marker."""
    if not mem_dir.is_dir():
        return False
    if (mem_dir / "index.md").is_file():
        return True
    if kind == "canonical" and (mem_dir / "subsystems.yml").is_file():
        return True
    families = _CANONICAL_FAMILIES if kind == "canonical" else _DECISION_FAMILIES
    for fam in families:
        if (
            (mem_dir / fam).is_dir()
            or (mem_dir / f"{fam}.md").is_file()
            or (mem_dir / fam / f"{fam}.md").is_file()
        ):
            return True
    return False


def _find_memory_dir(root: Path) -> tuple[Path, str] | None:
    """Check *root* for canonical -> transition -> legacy memory stores."""
    candidates = (
        (root / "docs" / "memory", "canonical"),
        (root / "docs" / "adlc" / "memory", "transition"),
        (root / ".adlc" / "memory", "legacy"),
    )
    for mem_dir, kind in candidates:
        if _memory_dir_has_marker(mem_dir, kind):
            return mem_dir, kind
    return None


def _is_workspace_root(directory: Path) -> bool:
    return (directory / ".gitmodules").is_file() or (
        directory / ".adlc" / "workspace.yml"
    ).is_file()


def _workspace_root_above(directory: Path) -> bool:
    parent = directory.parent
    while parent != directory:
        if _is_workspace_root(parent):
            return True
        directory = parent
        parent = directory.parent
    return False


def _find_git_toplevel(start: Path) -> Path | None:
    """Return git toplevel for *start*, falling back to nearest `.git` entry."""
    try:
        proc = subprocess.run(
            ["git", "-C", str(start), "rev-parse", "--show-toplevel"],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            return Path(proc.stdout.strip()).resolve()
    except (OSError, subprocess.SubprocessError):
        pass

    cur = start
    while True:
        if (cur / ".git").exists():
            return cur
        if cur.parent == cur:
            return None
        cur = cur.parent


def resolve_memory_root(cwd: Path) -> tuple[Path | None, str]:
    """Resolve the memory store root for *cwd* via one bounded walk-up.

    Returns ``(root, kind)`` where ``kind`` is one of:
      - ``"canonical"``  -> ``<ancestor>/docs/memory``
      - ``"transition"`` -> ``<ancestor>/docs/adlc/memory``
      - ``"legacy"``     -> ``<ancestor>/.adlc/memory``
      - ``"none"``       -> ``(None, "none")``

    Walk semantics honor ADR-514:
      1. Nearest ancestor with a memory store marker wins (canonical > transition > legacy).
      2. Stops at the nearest workspace root (``.gitmodules`` or ``.adlc/workspace.yml``).
      3. Stops at the standalone git toplevel unless a workspace root sits above it.
    """
    cur = Path(cwd).resolve()
    toplevel = _find_git_toplevel(cur)

    while True:
        found = _find_memory_dir(cur)
        if found is not None:
            return found

        if _is_workspace_root(cur):
            return None, "none"

        if toplevel is not None and cur == toplevel and not _workspace_root_above(cur):
            return None, "none"

        if cur.parent == cur:
            return None, "none"
        cur = cur.parent


# ---------------------------------------------------------------------------
# Minimal YAML 1.2 parser (stdlib only, OKF v0.3 frontmatter & subsystems.yml)
# ---------------------------------------------------------------------------


def _strip_comment(line: str) -> str:
    """Strip an unquoted trailing YAML comment from *line*."""
    in_single = False
    in_double = False
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if ch == "\\" and in_double:
            i += 2
            continue
        if ch == "'" and not in_double:
            if in_single and i + 1 < n and line[i + 1] == "'":
                i += 2
                continue
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            if i == 0 or line[i - 1] in (" ", "\t"):
                return line[:i].rstrip()
        i += 1
    return line.rstrip()


def _split_top_level(text: str, sep: str) -> list[str]:
    """Split *text* on *sep* only outside quotes and nested brackets/braces."""
    parts: list[str] = []
    buf: list[str] = []
    in_single = False
    in_double = False
    depth_brace = 0
    depth_bracket = 0
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "\\" and in_double and i + 1 < n:
            buf.append(ch)
            buf.append(text[i + 1])
            i += 2
            continue
        if ch == "'" and not in_double:
            if in_single and i + 1 < n and text[i + 1] == "'":
                buf.append("''")
                i += 2
                continue
            in_single = not in_single
            buf.append(ch)
        elif ch == '"' and not in_single:
            in_double = not in_double
            buf.append(ch)
        elif not in_single and not in_double:
            if ch == "{":
                depth_brace += 1
                buf.append(ch)
            elif ch == "}":
                depth_brace = max(0, depth_brace - 1)
                buf.append(ch)
            elif ch == "[":
                depth_bracket += 1
                buf.append(ch)
            elif ch == "]":
                depth_bracket = max(0, depth_bracket - 1)
                buf.append(ch)
            elif ch == sep and depth_brace == 0 and depth_bracket == 0:
                parts.append("".join(buf))
                buf = []
            else:
                buf.append(ch)
        else:
            buf.append(ch)
        i += 1
    parts.append("".join(buf))
    return parts


def _find_key_colon(text: str) -> int:
    """Find the index of the mapping `:` separator outside quotes/brackets."""
    in_single = False
    in_double = False
    depth_brace = 0
    depth_bracket = 0
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if ch == "\\" and in_double:
            i += 2
            continue
        if ch == "'" and not in_double:
            if in_single and i + 1 < n and text[i + 1] == "'":
                i += 2
                continue
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif not in_single and not in_double:
            if ch == "{":
                depth_brace += 1
            elif ch == "}":
                depth_brace = max(0, depth_brace - 1)
            elif ch == "[":
                depth_bracket += 1
            elif ch == "]":
                depth_bracket = max(0, depth_bracket - 1)
            elif (
                ch == ":"
                and depth_brace == 0
                and depth_bracket == 0
                and (i + 1 == n or text[i + 1] in (" ", "\t"))
            ):
                return i
        i += 1
    return -1


def _unescape_double_quoted(raw: str) -> str:
    escapes = {
        '"': '"',
        "\\": "\\",
        "n": "\n",
        "r": "\r",
        "t": "\t",
        "/": "/",
    }
    out: list[str] = []
    i = 0
    n = len(raw)
    while i < n:
        if raw[i] == "\\" and i + 1 < n:
            nxt = raw[i + 1]
            out.append(escapes.get(nxt, "\\" + nxt))
            i += 2
        else:
            out.append(raw[i])
            i += 1
    return "".join(out)


def _parse_scalar_or_flow(raw: str) -> Any:
    """Parse a YAML 1.2 scalar, flow mapping ``{...}``, or flow sequence ``[...]``.

    Quoted strings are NEVER coerced to numeric, boolean, or null types.
    """
    val = raw.strip()
    if not val:
        return None

    # Double-quoted string -> always str
    if len(val) >= 2 and val[0] == '"' and val[-1] == '"':
        return _unescape_double_quoted(val[1:-1])

    # Single-quoted string -> always str
    if len(val) >= 2 and val[0] == "'" and val[-1] == "'":
        return val[1:-1].replace("''", "'")

    # Flow mapping { k: v, ... }
    if val.startswith("{") and val.endswith("}"):
        inner = val[1:-1].strip()
        if not inner:
            return {}
        result: dict[str, Any] = {}
        for entry in _split_top_level(inner, ","):
            entry = entry.strip()
            if not entry:
                continue
            colon_idx = _find_key_colon(entry)
            if colon_idx == -1:
                # Fallback for compact `{k:v}` without space after colon
                colon_idx = entry.find(":")
            if colon_idx == -1:
                continue
            k_raw = entry[:colon_idx].strip()
            v_raw = entry[colon_idx + 1 :].strip()
            key = str(_parse_scalar_or_flow(k_raw))
            result[key] = _parse_scalar_or_flow(v_raw)
        return result

    # Flow sequence [ a, b, ... ]
    if val.startswith("[") and val.endswith("]"):
        inner = val[1:-1].strip()
        if not inner:
            return []
        items: list[Any] = []
        for entry in _split_top_level(inner, ","):
            entry = entry.strip()
            if entry:
                items.append(_parse_scalar_or_flow(entry))
        return items

    # Unquoted YAML 1.2 core schema scalars
    if val in ("null", "Null", "NULL", "~"):
        return None
    if val in ("true", "True", "TRUE"):
        return True
    if val in ("false", "False", "FALSE"):
        return False
    if re.fullmatch(r"-?[0-9]+", val):
        return int(val)
    if re.fullmatch(r"-?[0-9]+\.[0-9]+", val):
        return float(val)

    return val


def _indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def _skip_blank_and_comments(lines: list[str], idx: int) -> int:
    n = len(lines)
    while idx < n:
        stripped = _strip_comment(lines[idx]).strip()
        if stripped:
            return idx
        idx += 1
    return n


def _parse_yaml_node(lines: list[str], idx: int, min_indent: int) -> tuple[Any, int]:
    idx = _skip_blank_and_comments(lines, idx)
    if idx >= len(lines):
        return None, idx

    cur_indent = _indent_of(lines[idx])
    if cur_indent < min_indent:
        return None, idx

    stripped = _strip_comment(lines[idx]).lstrip(" ")
    if stripped == "-" or stripped.startswith("- "):
        return _parse_yaml_list(lines, idx, cur_indent)
    if _find_key_colon(stripped) != -1:
        return _parse_yaml_map(lines, idx, cur_indent)
    return _parse_scalar_or_flow(stripped), idx + 1


def _parse_yaml_list(
    lines: list[str], idx: int, list_indent: int
) -> tuple[list[Any], int]:
    items: list[Any] = []
    n = len(lines)
    while True:
        idx = _skip_blank_and_comments(lines, idx)
        if idx >= n:
            break
        cur_indent = _indent_of(lines[idx])
        if cur_indent < list_indent:
            break
        if cur_indent > list_indent:
            break
        raw_line = _strip_comment(lines[idx])
        stripped = raw_line[cur_indent:]
        if not (stripped == "-" or stripped.startswith("- ")):
            break

        after_dash = stripped[1:].lstrip(" ")
        if not after_dash:
            val, idx = _parse_yaml_node(lines, idx + 1, list_indent + 1)
            items.append(val)
            continue

        # Check if inline mapping item inside block list: `- key: value`
        # (but not a flow map `- { ... }` or quoted string `- "a: b"`).
        colon_idx = _find_key_colon(after_dash)
        if (
            colon_idx != -1
            and not after_dash.startswith("{")
            and not after_dash.startswith("[")
        ):
            item_indent = cur_indent + len(stripped) - len(after_dash)
            # Synthesize a virtual line for the first key-value pair
            virtual_lines = list(lines)
            virtual_lines[idx] = (" " * item_indent) + after_dash
            val, idx = _parse_yaml_map(virtual_lines, idx, item_indent)
            items.append(val)
        else:
            items.append(_parse_scalar_or_flow(after_dash))
            idx += 1

    return items, idx


def _parse_yaml_map(
    lines: list[str], idx: int, map_indent: int
) -> tuple[dict[str, Any], int]:
    mapping: dict[str, Any] = {}
    n = len(lines)
    while True:
        idx = _skip_blank_and_comments(lines, idx)
        if idx >= n:
            break
        cur_indent = _indent_of(lines[idx])
        if cur_indent < map_indent:
            break
        if cur_indent > map_indent:
            break
        raw_line = _strip_comment(lines[idx])
        stripped = raw_line[cur_indent:]
        if stripped == "-" or stripped.startswith("- "):
            break

        colon_idx = _find_key_colon(stripped)
        if colon_idx == -1:
            break

        key_raw = stripped[:colon_idx].strip()
        key = str(_parse_scalar_or_flow(key_raw))
        val_raw = stripped[colon_idx + 1 :].strip()

        if val_raw in ("|", ">", "|-", ">-"):
            block_lines: list[str] = []
            idx += 1
            block_indent: int | None = None
            while idx < n:
                line = lines[idx]
                if not line.strip():
                    block_lines.append("")
                    idx += 1
                    continue
                ind = _indent_of(line)
                if ind <= map_indent:
                    break
                if block_indent is None:
                    block_indent = ind
                block_lines.append(line[block_indent:])
                idx += 1
            text_val = "\n".join(block_lines)
            if val_raw.startswith(">"):
                text_val = " ".join(part.strip() for part in block_lines).strip()
            mapping[key] = text_val
        elif val_raw:
            mapping[key] = _parse_scalar_or_flow(val_raw)
            idx += 1
        else:
            next_idx = _skip_blank_and_comments(lines, idx + 1)
            if next_idx < n:
                next_indent = _indent_of(lines[next_idx])
                next_stripped = _strip_comment(lines[next_idx]).lstrip(" ")
                if next_indent > map_indent:
                    val, idx = _parse_yaml_node(lines, next_idx, next_indent)
                    mapping[key] = val
                elif next_indent == map_indent and (
                    next_stripped == "-" or next_stripped.startswith("- ")
                ):
                    # Sequence indented at same level as parent key (valid YAML)
                    val, idx = _parse_yaml_list(lines, next_idx, next_indent)
                    mapping[key] = val
                else:
                    mapping[key] = None
                    idx += 1
            else:
                mapping[key] = None
                idx += 1

    return mapping, idx


def _parse_yaml(yaml_text: str) -> Any:
    lines = yaml_text.splitlines()
    val, _ = _parse_yaml_node(lines, 0, 0)
    return val


def parse_frontmatter(text: str) -> tuple[dict[str, Any], str]:
    """Parse OKF v0.3 YAML 1.2 frontmatter and return ``(frontmatter, body)``.

    If *text* does not begin with a valid ``---`` frontmatter block, returns
    ``({}, text)``. Quoted strings such as ``okf_version: "0.3"`` are always
    preserved as ``str``.
    """
    if not text:
        return {}, ""

    cleaned = text.lstrip("\ufeff")
    match_open = re.match(r"^---[ \t]*\r?\n", cleaned)
    if not match_open:
        return {}, text

    rest = cleaned[match_open.end() :]
    match_close = re.search(r"^(?:---|\.\.\.)[ \t]*(?:\r?\n|$)", rest, re.MULTILINE)
    if not match_close:
        return {}, text

    yaml_block = rest[: match_close.start()]
    body = rest[match_close.end() :]

    parsed = _parse_yaml(yaml_block)
    if not isinstance(parsed, dict):
        return {}, body
    return parsed, body


# ---------------------------------------------------------------------------
# OKF v0.3 §5.3 Trust tier computation
# ---------------------------------------------------------------------------


def _parse_iso_timestamp(value: Any) -> datetime | None:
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


def compute_trust_tier(fm: dict[str, Any]) -> str:
    """Compute OKF v0.3 §5.3 trust tier from parsed frontmatter.

    Returns ``"human-reviewed"``, ``"machine-confirmed"``, or ``"unverified"``.

    Rules:
      - Only ``verified`` entries with ``at >= generated.at`` count (or all
        entries when ``generated`` / ``generated.at`` is absent).
      - Only ``human:<id>`` grants ``"human-reviewed"``.
      - ``process:<id>`` grants ``"machine-confirmed"``.
      - ``team:<id>`` never grants ``"human-reviewed"``.
    """
    if not isinstance(fm, dict):
        return "unverified"

    generated = fm.get("generated")
    gen_at: datetime | None = None
    if isinstance(generated, dict) and generated.get("at") is not None:
        gen_at = _parse_iso_timestamp(generated.get("at"))
        if gen_at is None:
            return "unverified"

    verified = fm.get("verified")
    if not isinstance(verified, list):
        return "unverified"

    has_human = False
    has_process = False

    for entry in verified:
        if not isinstance(entry, dict):
            continue
        actor = entry.get("by")
        if not isinstance(actor, str):
            continue
        actor = actor.strip()

        if gen_at is not None:
            v_at = _parse_iso_timestamp(entry.get("at"))
            if v_at is None or v_at < gen_at:
                continue

        if actor.startswith("human:") and len(actor) > len("human:"):
            has_human = True
        elif actor.startswith("process:") and len(actor) > len("process:"):
            has_process = True

    if has_human:
        return "human-reviewed"
    if has_process:
        return "machine-confirmed"
    return "unverified"


# ---------------------------------------------------------------------------
# OKF v0.3 §6.2 + §12.1 Path resolution
# ---------------------------------------------------------------------------


def _within_bundle(candidate: Path, bundle_resolved: Path) -> bool:
    try:
        candidate.resolve().relative_to(bundle_resolved)
        return True
    except ValueError:
        return False


def resolve_okf_path(
    ref: str,
    source_file: Path,
    bundle_root: Path,
    okf_version: str | None,
) -> Path | None:
    """Resolve an OKF v0.3 link reference to an existing file inside *bundle_root*.

    Implements OKF v0.3 §6.2 + §12.1 fallback + ``[[wikilink]]`` normalization:
      - Leading ``/`` resolves from ``bundle_root``.
      - Bare relative paths resolve from ``source_file.parent``.
      - ``[[path]]`` normalizes to bundle-root ``.md`` (or exact extension if present).
      - For ``okf_version`` in ``("0.2", "0.1", None)``, unresolved bare relative
        paths retry from ``bundle_root`` (§12.1).
    """
    if not isinstance(ref, str):
        return None
    raw = ref.strip()
    if not raw or raw.startswith("#") or raw.startswith(_EXTERNAL_SCHEMES):
        return None

    bundle_res = Path(bundle_root).resolve()

    # Wikilink [[target]] or [[target|alias]] or [[target#heading]]
    if raw.startswith("[[") and raw.endswith("]]"):
        inner = raw[2:-2].strip()
        inner = inner.split("|", 1)[0].strip()
        inner = inner.split("#", 1)[0].strip()
        inner = inner.lstrip("/")
        if not inner:
            return None
        candidate = (bundle_res / inner).resolve()
        if _within_bundle(candidate, bundle_res) and candidate.is_file():
            return candidate
        if not inner.endswith(".md"):
            md_candidate = (bundle_res / f"{inner}.md").resolve()
            if _within_bundle(md_candidate, bundle_res) and md_candidate.is_file():
                return md_candidate
        return None

    # Standard markdown/path reference
    clean = raw.split("#", 1)[0].split("?", 1)[0].strip()
    if not clean:
        return None

    if clean.startswith("/"):
        candidate = (bundle_res / clean.lstrip("/")).resolve()
        if _within_bundle(candidate, bundle_res) and candidate.is_file():
            return candidate
        return None

    # Bare relative: resolve from source_file.parent first
    src_parent = Path(source_file).resolve().parent
    candidate = (src_parent / clean).resolve()
    if _within_bundle(candidate, bundle_res) and candidate.is_file():
        return candidate

    # OKF v0.3 §12.1 compatibility fallback for 0.2 / 0.1 / unversioned bundles
    if okf_version in ("0.2", "0.1", None):
        fallback = (bundle_res / clean).resolve()
        if _within_bundle(fallback, bundle_res) and fallback.is_file():
            return fallback

    return None


# ---------------------------------------------------------------------------
# Subsystems loader
# ---------------------------------------------------------------------------


def load_subsystems(bundle_root: Path) -> list[str]:
    """Load canonical sub-system names from ``<bundle_root>/subsystems.yml``."""
    subsystems_file = Path(bundle_root) / "subsystems.yml"
    if not subsystems_file.is_file():
        return []

    parsed = _parse_yaml(subsystems_file.read_text(encoding="utf-8"))
    if parsed is None:
        return []

    raw_items: Any = parsed
    if isinstance(parsed, dict):
        if "subsystems" in parsed:
            raw_items = parsed["subsystems"]
        else:
            raw_items = list(parsed.keys())

    names: list[str] = []
    seen: set[str] = set()

    def _add(name: Any) -> None:
        if isinstance(name, str):
            clean = name.strip()
            if clean and clean not in seen:
                seen.add(clean)
                names.append(clean)

    if isinstance(raw_items, list):
        for item in raw_items:
            if isinstance(item, str):
                _add(item)
            elif isinstance(item, dict):
                for key in ("name", "slug", "id"):
                    if key in item:
                        _add(item[key])
                        break
    elif isinstance(raw_items, dict):
        for key in raw_items:
            _add(key)

    return names
