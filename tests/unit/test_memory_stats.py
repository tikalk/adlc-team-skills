"""Unit tests for memory-stats.{sh,ps1}, memory_stats.py, and team-boot wiring."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-stats.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-stats.ps1"
BOOT_SH = ROOT / "skills/team/team-boot/scripts/bash/boot.sh"
BOOT_PS1 = ROOT / "skills/team/team-boot/scripts/powershell/boot.ps1"


def test_memory_stats_and_boot_chdr_counts(tmp_path):
    (tmp_path / ".git").mkdir()
    # Single canonical root: flat legacy-case ChDR filename still counts
    (tmp_path / "docs/adlc/memory/chdr").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/chdr/CHDR-legacy-case.md").write_text(
        "---\ntype: ChDR\nstatus: accepted\n---\n"
    )
    r1 = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(tmp_path)], capture_output=True, text=True
    )
    assert r1.returncode == 0
    assert json.loads(r1.stdout)["chdrs"] == 1

    # Sub-system folder record added — both counted under the one root
    (tmp_path / "docs/adlc/memory/chdr/system").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/chdr/system/ChDR-new-okf.md").write_text(
        "---\ntype: ChDR\nstatus: stable\nx-adlc-sub-system: system\n---\n"
    )
    (tmp_path / "docs/adlc/memory/adr/knowledge-plane").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/adr/knowledge-plane/ADR-one.md").write_text(
        "---\ntype: ADR\nstatus: stable\nx-adlc-sub-system: knowledge-plane\n---\n"
    )
    r2 = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(tmp_path)], capture_output=True, text=True
    )
    data = json.loads(r2.stdout)
    assert data["layout"] == "canonical"
    assert data["chdrs"] == 2 and data["adrs"] == 1


def test_memory_stats_schema_none_and_legacy(tmp_path):
    (tmp_path / ".git").mkdir()
    r_none = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(tmp_path)], capture_output=True, text=True
    )
    assert r_none.returncode == 0
    d_none = json.loads(r_none.stdout)
    assert d_none == {
        "memory_root": "",
        "layout": "none",
        "org_cdrs": 0,
        "project_cdrs": 0,
        "adrs": 0,
        "pdrs": 0,
        "chdrs": 0,
        "evals": 0,
        "pending_drafts": {
            "adr": 0,
            "pdr": 0,
            "chdr": 0,
            "cdr": 0,
            "evals": 0,
        },
    }

    # Legacy layout with index-only ChDR (mixed case) and evals
    (tmp_path / ".adlc/memory/chdr").mkdir(parents=True)
    (tmp_path / ".adlc/memory/chdr/chdr.md").write_text(
        "# ChDR\n\n| ID | Title |\n|---|---|\n| CHDR-001 | Upper |\n| ChDR-002 | Mixed |\n"
    )
    (tmp_path / ".adlc/memory/pdr").mkdir(parents=True)
    (tmp_path / ".adlc/memory/pdr/PDR-001.md").write_text("# PDR 1\n")
    (tmp_path / ".adlc/memory/evals").mkdir(parents=True)
    (tmp_path / ".adlc/memory/evals/EVAL-001.md").write_text("# Eval 1\n")

    r_leg = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(tmp_path)], capture_output=True, text=True
    )
    assert r_leg.returncode == 0
    d_leg = json.loads(r_leg.stdout)
    assert d_leg["layout"] == "legacy"
    assert d_leg["memory_root"] == str((tmp_path / ".adlc/memory").resolve())
    assert d_leg["pdrs"] == 1
    assert d_leg["chdrs"] == 2
    assert d_leg["evals"] == 1


def test_memory_stats_directives_project_cdrs_and_pending_drafts(tmp_path):
    project = tmp_path / "project"
    (project / ".git").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/platform").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/platform/CDR-local-rule.md").write_text("# Local CDR\n")

    # Pending drafts
    (project / ".adlc/drafts/adr").mkdir(parents=True)
    (project / ".adlc/drafts/adr/ADR-1.md").write_text("---\nstatus: proposed\n---\n")
    (project / ".adlc/drafts/adr/ADR-2.md").write_text("# no status line\n")
    (project / ".adlc/drafts/pdr").mkdir(parents=True)
    (project / ".adlc/drafts/pdr/PDR-1.md").write_text("- **Status:** Clarified\n")
    (project / ".adlc/drafts/chdr").mkdir(parents=True)
    (project / ".adlc/drafts/chdr/ChDR-1.md").write_text("status: discovered\n")
    (project / ".adlc/drafts/evals").mkdir(parents=True)
    (project / ".adlc/drafts/evals/EVAL-1.md").write_text("status: draft\n")
    (project / ".adlc/drafts/cdr").mkdir(parents=True)
    (project / ".adlc/drafts/cdr/CDR-1.md").write_text("# raw unreviewed\n")
    (project / ".adlc/drafts/cdr/CDR-2.md").write_text("status: accepted\n")

    # Org directives repo
    directives = tmp_path / "directives"
    directives.mkdir()
    (directives / "CDR.md").write_text(
        "# CDR\n\n| ID | Path | Type |\n|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/a.md | Rule |\n"
        "| CDR-2026-002 | context_modules/rules/b.md | Rule |\n"
    )

    r = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(project), "--directives", str(directives)],
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0
    data = json.loads(r.stdout)
    assert data["layout"] == "canonical"
    assert data["org_cdrs"] == 2
    assert data["project_cdrs"] == 1
    assert data["pending_drafts"] == {
        "adr": 1,
        "pdr": 1,
        "chdr": 1,
        "cdr": 1,
        "evals": 1,
    }


def test_memory_stats_ps1_parity(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    (tmp_path / ".git").mkdir()
    (tmp_path / "docs/adlc/memory/chdr/system").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/chdr/system/CHDR-upper.md").write_text("# CHDR\n")
    (tmp_path / "docs/adlc/memory/adr/core").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/adr/core/ADR-001.md").write_text("# ADR\n")

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(tmp_path)], capture_output=True, text=True
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--cwd", str(tmp_path)],
        capture_output=True,
        text=True,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert json.loads(r_ps.stdout) == json.loads(r_sh.stdout)


def _setup_boot_project(tmp_path: Path) -> Path:
    directives = tmp_path / "directives"
    (directives / "context_modules").mkdir(parents=True)
    (directives / "context_modules/constitution.md").write_text("1. **Principle One**\n")
    (directives / "CDR.md").write_text(
        "# CDR\n\n| ID | Path | Type |\n|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/a.md | Rule |\n"
    )
    (directives / ".skills.json").write_text(json.dumps({"default": ["s1"], "external": {}}))
    (directives / ".mcp.json").write_text(json.dumps({"mcpServers": {}}))

    project = tmp_path / "project"
    (project / ".git").mkdir(parents=True)
    (project / ".adlc").mkdir(parents=True)
    (project / ".adlc/init-options.json").write_text(
        json.dumps({"team_ai_directives": str(directives)})
    )
    # Legacy-root CHDR (docs/memory must be shadowed by canonical docs/adlc/memory/)
    (project / "docs/memory/chdr").mkdir(parents=True)
    (project / "docs/memory/chdr/CHDR-old.md").write_text("# old\n")
    # Canonical docs/adlc/memory/ with sub-system folders + uppercase CHDR
    (project / "docs/adlc/memory/chdr/system").mkdir(parents=True)
    (project / "docs/adlc/memory/chdr/system/CHDR-new-upper.md").write_text("# new upper\n")
    (project / "docs/adlc/memory/chdr/system/ChDR-new-mixed.md").write_text("# new mixed\n")
    (project / "docs/adlc/memory/adr/core").mkdir(parents=True)
    (project / "docs/adlc/memory/adr/core/ADR-001.md").write_text("# adr\n")
    return project


def test_boot_sh_canonical_and_fallback_without_memory_tools(tmp_path):
    project = _setup_boot_project(tmp_path)

    # 1. With sibling memory-stats.sh available (repo layout)
    r_wired = subprocess.run(
        ["bash", str(BOOT_SH)], cwd=project, capture_output=True, text=True, timeout=15
    )
    assert r_wired.returncode == 0, r_wired.stderr
    assert "_Scope: 1 CDRs · 1 ADRs · 0 PDRs · 2 ChDRs · 0 evals · 1 skills" in r_wired.stdout

    # 2. Isolated copy of boot.sh with NO memory-tools anywhere -> inline fallback
    isolated_boot = tmp_path / "isolated" / "boot.sh"
    isolated_boot.parent.mkdir(parents=True)
    shutil.copy2(BOOT_SH, isolated_boot)
    r_fallback = subprocess.run(
        ["bash", str(isolated_boot)], cwd=project, capture_output=True, text=True, timeout=15
    )
    assert r_fallback.returncode == 0, r_fallback.stderr
    assert "_Scope: 1 CDRs · 1 ADRs · 0 PDRs · 2 ChDRs · 0 evals · 1 skills" in r_fallback.stdout


def test_boot_ps1_canonical_and_fallback_without_memory_tools(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    project = _setup_boot_project(tmp_path)

    # 1. With sibling memory-stats.ps1 available
    r_wired = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(BOOT_PS1)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert r_wired.returncode == 0, r_wired.stderr
    assert "_Scope: 1 CDRs · 1 ADRs · 0 PDRs · 2 ChDRs · 0 evals · 1 skills" in r_wired.stdout

    # 2. Isolated copy of boot.ps1 with NO memory-tools -> inline fallback
    isolated_boot = tmp_path / "isolated" / "boot.ps1"
    isolated_boot.parent.mkdir(parents=True)
    shutil.copy2(BOOT_PS1, isolated_boot)
    r_fallback = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(isolated_boot)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert r_fallback.returncode == 0, r_fallback.stderr
    assert "_Scope: 1 CDRs · 1 ADRs · 0 PDRs · 2 ChDRs · 0 evals · 1 skills" in r_fallback.stdout


def test_memory_stats_skips_family_index_files_in_drafts(tmp_path):
    project = tmp_path / "proj"
    (project / ".git").mkdir(parents=True)
    drafts = project / ".adlc/drafts"
    for family, idx_name in [
        ("adr", "adr.md"),
        ("pdr", "pdr.md"),
        ("chdr", "chdr.md"),
        ("cdr", "cdr.md"),
        ("evals", "evals.md"),
    ]:
        (drafts / family).mkdir(parents=True)
        # Index files must be ignored even if they contain status: draft or lack status: accepted
        (drafts / family / idx_name).write_text("# Index\nstatus: draft\n")
        (drafts / family / "index.md").write_text("# Index\nstatus: draft\n")
        (drafts / family / "log.md").write_text("# Log\nstatus: draft\n")
        (drafts / family / "MEMORY.md").write_text("# Memory\nstatus: draft\n")

    # Add 1 genuine open draft in adr and 1 in cdr
    (drafts / "adr/ADR-real-draft.md").write_text("---\nstatus: draft\n---\n")
    (drafts / "cdr/CDR-real-draft.md").write_text("---\nstatus: draft\n---\n")

    r = subprocess.run(
        ["bash", str(SCRIPT), "--cwd", str(project)],
        capture_output=True,
        text=True,
        timeout=15,
    )
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    assert data["pending_drafts"] == {"adr": 1, "pdr": 0, "chdr": 0, "cdr": 1, "evals": 0}
