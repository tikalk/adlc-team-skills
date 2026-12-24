"""Unit tests for the memory-boot class boot (Layer 3)."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).parents[2]
SKILL_MD = ROOT / "skills/memory/memory-boot/SKILL.md"
TEAM_BOOT_MD = ROOT / "skills/team/team-boot/SKILL.md"


def _frontmatter(text: str) -> str:
    m = re.match(r"^---\n(.*?)\n---\n", text, re.DOTALL)
    return m.group(1) if m else ""


def test_memory_boot_skill_exists_with_frontmatter():
    assert SKILL_MD.exists(), "skills/memory/memory-boot/SKILL.md missing"
    fm = _frontmatter(SKILL_MD.read_text(encoding="utf-8"))
    assert re.search(r"^name: memory-boot$", fm, re.MULTILINE)
    assert re.search(r"^description: ", fm, re.MULTILINE)


def test_memory_boot_description_lists_triggers_and_catalog_reference():
    fm = _frontmatter(SKILL_MD.read_text(encoding="utf-8"))
    desc = fm.split("description:", 1)[1]
    for trigger in [
        "codebase orientation",
        "cross-repo",
        "file-scoped",
        "resume",
    ]:
        assert trigger in desc, f"description lacks trigger: {trigger}"
    assert "team-boot" in desc, "description must reference team-boot's Class Boots catalog"


def test_memory_boot_output_contract_has_three_sections():
    """Output contract defines Facts vs Policy vs Handoff sections."""
    text = SKILL_MD.read_text(encoding="utf-8")
    for section in ["Codebase Facts", "Governing Policy", "Working-State Anchor"]:
        assert section in text, f"output contract lacks section: {section}"


def test_memory_boot_is_read_only_no_capture():
    text = SKILL_MD.read_text(encoding="utf-8")
    assert "read-only" in text.lower()
    assert "no script" in text.lower() or "delegates" in text.lower()


def test_memory_boot_delegates_to_memory_context():
    text = SKILL_MD.read_text(encoding="utf-8")
    assert "memory-context" in text


def test_memory_boot_absent_context_fallback():
    text = SKILL_MD.read_text(encoding="utf-8")
    m = re.search(r"(?i)##\s*Absent Context", text)
    assert m, "SKILL.md must define an Absent Context fallback"
    tail = text[m.start():]
    assert "never" in tail.lower(), "fallback line must say never to fabricate"


def test_team_boot_class_boots_table_has_memory_boot():
    """team-boot's Class Boots table carries the memory-boot row with the
    read-only capture column."""
    text = TEAM_BOOT_MD.read_text(encoding="utf-8")
    row = re.search(r"^\|\s*`?memory-boot`?.*$", text, re.MULTILINE)
    assert row, "team-boot Class Boots table lacks a memory-boot row"
    assert "read-only" in row.group(0).lower()
    assert "memory-context" in row.group(0).lower()
