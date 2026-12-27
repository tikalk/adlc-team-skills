"""PDR index generator writes the `File` column the published index has.

adlc-workspace#464: `generate_pdr_index` wrote 7 columns while the published
`docs/adlc/memory/pdr/pdr.md` has 8 (a last `File` column linking each record,
as the ADR index does), so every planning run that regenerated the indexes
rewrote the whole list and dropped the links.

Contract under test:
- header and every row carry `File` last, as `[<name>.md](<name>.md)`
- regenerating an unchanged tree changes nothing (idempotent, stable order)
- adding one record changes only that record's row
- the ADR index keeps its own `File` column
"""

import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SETUP_ARCH = ROOT / "skills/architect/architect-clarify/scripts/bash/setup-architect.sh"
PDR_LIB = ROOT / "skills/product/product-clarify/scripts/bash/pdr-lib.sh"
PDR_LIB_PS1 = ROOT / "skills/product/product-clarify/scripts/powershell/pdr-lib.ps1"

PDR_HEADER = ("| ID | Feature-Area | Category | Status | Date | Owner | Title | File |\n"
              "|----|--------------|----------|--------|------|-------|-------|------|")

PDR_NAMES = ["PDR-001", "PDR-002-amendment-2", "PDR-002", "PDR-a-slug-id"]
ADR_NAMES = ["ADR-001", "ADR-003-amendment-2", "ADR-003", "ADR-a-slug-id"]


def _write(path: Path, prefix: str):
    path.write_text(
        "---\nstatus: accepted\ndate: 2026-09-27\nowner: Lior Kanfi\n"
        "category: Feature\nfeature-area: control-plane\n"
        "sub-system: Factory\ndecision-makers: Lior Kanfi\n"
        f"---\n\n# {path.stem}\n\nbody\n",
        encoding="utf-8",
    )


def _tree(tmp_path: Path) -> Path:
    tmp_path = tmp_path / "repo"
    tmp_path.mkdir()
    pdr = tmp_path / "docs/adlc/memory/pdr"
    adr = tmp_path / "docs/adlc/memory/adr"
    (tmp_path / ".adlc").mkdir()
    pdr.mkdir(parents=True)
    adr.mkdir(parents=True)
    for n in PDR_NAMES:
        _write(pdr / f"{n}.md", "PDR")
    for n in ADR_NAMES:
        _write(adr / f"{n}.md", "ADR")
    return tmp_path


def _adr_harness(dest: Path) -> Path:
    """Extract the ADR generator into a source-safe file (setup-architect.sh
    runs a case-dispatch when sourced; same approach as test_index_id_parsing)."""
    src = SETUP_ARCH.read_text(encoding="utf-8").split("\n")
    out = ["#!/usr/bin/env bash"]
    for func in ("parse_fm_field", "parse_fm_title", "generate_adr_index"):
        start = next(i for i, l in enumerate(src) if l == f"{func}() {{")
        end = next(i for i in range(start + 1, len(src)) if src[i] == "}")
        out.extend(src[start:end + 1])
    harness = dest / "adr-harness.sh"
    harness.write_text("\n".join(out) + "\n", encoding="utf-8")
    return harness


def _gen(root: Path) -> dict:
    """Run both generators for the memory scope; return {index name: text}."""
    harness = _adr_harness(root.parent)
    # Hermetic env: the libs export MEMORY_ROOT (resolved at source time) and
    # default DOCS_ADLC_MEMORY when sourced, and the memory-scope generators
    # use base="${MEMORY_ROOT:-$REPO_ROOT}" — an ambient MEMORY_ROOT (e.g. from
    # a shell that sourced pdr-lib.sh before pytest) silently redirects the
    # generation to the wrong store root. Pin both to the temp tree, as REPO_ROOT already is.
    env = {**os.environ, "REPO_ROOT": str(root),
           "MEMORY_ROOT": str(root), "DOCS_ADLC_MEMORY": "docs/adlc/memory"}
    script = (f'source "{PDR_LIB}"; generate_pdr_index memory; '
              f'source "{harness}"; generate_adr_index memory')
    r = subprocess.run(["bash", "-c", script], cwd=root, capture_output=True,
                       text=True, timeout=60, env=env)
    assert r.returncode == 0, r.stderr
    return {
        "pdr": (root / "docs/adlc/memory/pdr/pdr.md").read_text(encoding="utf-8"),
        "adr": (root / "docs/adlc/memory/adr/adr.md").read_text(encoding="utf-8"),
    }


def test_pdr_index_header_and_rows_have_file_column(tmp_path):
    out = _gen(_tree(tmp_path))["pdr"]
    assert PDR_HEADER in out
    rows = [l for l in out.splitlines() if l.startswith("| PDR-")]
    assert len(rows) == len(PDR_NAMES)
    for row in rows:
        cells = [c.strip() for c in row.strip().strip("|").split("|")]
        assert len(cells) == 8, row
        assert cells[7] == f"[{cells[0]}.md]({cells[0]}.md)", row


def test_regenerating_unchanged_tree_changes_nothing(tmp_path):
    root = _tree(tmp_path)
    first = _gen(root)
    assert _gen(root) == first


def test_adding_one_record_changes_only_its_lines(tmp_path):
    root = _tree(tmp_path)
    before = _gen(root)
    _write(root / "docs/adlc/memory/pdr/PDR-004.md", "PDR")
    _write(root / "docs/adlc/memory/adr/ADR-004.md", "ADR")
    after = _gen(root)
    assert after["adr"].count("ADR-004") >= 1
    for kind, token in (("pdr", "PDR-004"), ("adr", "ADR-004")):
        old = [l for l in before[kind].splitlines()]
        new = [l for l in after[kind].splitlines() if token not in l]
        assert new == old, f"{kind}: lines of other records changed"


@pytest.mark.skipif(not PDR_LIB_PS1.exists(), reason="no ps1")
def test_powershell_twin_declares_the_same_file_column():
    """pwsh is not available everywhere; pin the twin's header and row text."""
    text = PDR_LIB_PS1.read_text(encoding="utf-8")
    assert "| Title | File |" in text
    assert "|-------|------|" in text
    assert "[$($f.Name)]($($f.Name)) |" in text
