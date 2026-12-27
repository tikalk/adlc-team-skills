"""Unit tests for dual Org + Project CDR injection in team-boot and memory-stats parity.

Covers both Bash (boot.sh / memory-stats.sh) and PowerShell (boot.ps1 / memory-stats.ps1):
- Dual ## CDR Index (Org CDRs) + ## Project CDR Index (Project CDRs)
- Memory-root fallback order: docs/adlc/memory/ -> docs/adlc/memory/ -> .adlc/memory/ + workspace walk-up
- Stopping before ## Archived / Deprecated (and skipping ## Sub-System Topic Map)
- Stripping leading "Use when " / "use when: " on Project CDR triggers and restoring escaped pipes
- Project CDR shadowing Org CDR on matching ID/stem without dropping unrelated Org CDRs
- Open-only .adlc/drafts/cdr/ counting (excluding cdr.md, index.md, log.md, MEMORY.md, and
  accepted/rejected/deferred/archived files locally and on retired adlc:drafts/cdr/)
- 100% parity across boot.sh (inline + wired memory-stats), boot.ps1 (inline + wired memory-stats),
  and memory-stats.{sh,ps1} JSON output.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
BOOT_SH = ROOT / "skills/team/team-boot/scripts/bash/boot.sh"
BOOT_PS1 = ROOT / "skills/team/team-boot/scripts/powershell/boot.ps1"
STATS_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-stats.sh"
STATS_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-stats.ps1"
SKILL_MD = ROOT / "skills/team/team-boot/SKILL.md"


def _clean_env(extra: dict[str, str] | None = None) -> dict[str, str]:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("ADLC_EVENT", "ADLC_MEMORY_STATS", "DOCS_MEMORY", "DOCS_ADLC_MEMORY")
    }
    if extra:
        env.update(extra)
    return env


def _run_boot(twin: str, cwd: Path, *, use_stats: bool = False) -> str:
    extra: dict[str, str] = {}
    if twin == "sh":
        if use_stats:
            extra["ADLC_MEMORY_STATS"] = str(STATS_SH)
        r = subprocess.run(
            ["bash", str(BOOT_SH)],
            cwd=cwd,
            capture_output=True,
            text=True,
            timeout=20,
            env=_clean_env(extra),
        )
        assert r.returncode == 0, f"boot.sh failed:\n{r.stderr}"
        return r.stdout

    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    if use_stats:
        extra["ADLC_MEMORY_STATS"] = str(STATS_PS1)
    r = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(BOOT_PS1)],
        cwd=cwd,
        capture_output=True,
        text=True,
        timeout=30,
        env=_clean_env(extra),
    )
    assert r.returncode == 0, f"boot.ps1 failed:\n{r.stderr}"
    return r.stdout


def _run_stats(twin: str, cwd: Path, directives: Path | None = None) -> dict:
    cmd = (
        ["bash", str(STATS_SH), "--cwd", str(cwd)]
        if twin == "sh"
        else ["pwsh", "-NoProfile", "-File", str(STATS_PS1), "--cwd", str(cwd)]
    )
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    if directives is not None:
        cmd.extend(["--directives", str(directives)])
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=30, env=_clean_env())
    assert r.returncode == 0, f"memory-stats ({twin}) failed:\n{r.stderr}"
    return json.loads(r.stdout)


def _git(cwd: Path, *args: str) -> None:
    r = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, timeout=15)
    assert r.returncode == 0, f"git {' '.join(args)} failed:\n{r.stderr}"


def _section_lines(out: str, heading: str) -> list[str]:
    lines = out.splitlines()
    idx = lines.index(heading)
    end = next(
        (k for k in range(idx + 1, len(lines)) if not lines[k].strip() or lines[k].startswith("## ")),
        len(lines),
    )
    return lines[idx + 1 : end]


def _make_directives(td: Path, cdr_md: str) -> Path:
    (td / "context_modules").mkdir(parents=True, exist_ok=True)
    (td / "context_modules/constitution.md").write_text(
        "# Constitution\n1. **Human Oversight Is Mandatory**\n", encoding="utf-8"
    )
    (td / "CDR.md").write_text(cdr_md, encoding="utf-8")
    (td / ".skills.json").write_text(json.dumps({"default": [], "external": {}}), encoding="utf-8")
    (td / ".mcp.json").write_text(json.dumps({"mcpServers": {}}), encoding="utf-8")
    return td


def _init_project(project: Path, directives: Path, *, git: bool = True) -> Path:
    project.mkdir(parents=True, exist_ok=True)
    if git:
        (project / ".git").mkdir(exist_ok=True)
    (project / ".adlc").mkdir(exist_ok=True)
    (project / ".adlc/init-options.json").write_text(
        json.dumps({"team_ai_directives": str(directives)}), encoding="utf-8"
    )
    return project


@pytest.mark.parametrize("use_stats", [False, True], ids=["inline", "memory-stats"])
@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_team_boot_project_cdrs_and_pending_filter(tmp_path, twin, use_stats):
    td = _make_directives(
        tmp_path / "directives",
        "# CDR\n| ID | Target Module | Type | Status | Verified | Use When |\n"
        "|---|---|---|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/process/foo.md | Rule | stable | 2026-12-01 | Use when testing org CDR |\n",
    )
    project = _init_project(tmp_path / "project", td)
    (project / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/cdr.md").write_text(
        "# CDR\n## Active\n| ID | Sub-System | Title | Status | Trust | Use When |\n"
        "|---|---|---|---|---|---|\n"
        "| [CDR-local-rule](/cdr/knowledge-plane/CDR-local-rule.md) | knowledge-plane | Local Rule | stable | human-reviewed | Use when editing local project memory |\n",
        encoding="utf-8",
    )
    drafts = project / ".adlc/drafts/cdr"
    drafts.mkdir(parents=True)
    (drafts / "cdr.md").write_text("# index\n", encoding="utf-8")
    (drafts / "index.md").write_text("# index\nstatus: draft\n", encoding="utf-8")
    (drafts / "CDR-open.md").write_text("---\ntype: CDR\nstatus: proposed\n---\n", encoding="utf-8")
    (drafts / "CDR-done.md").write_text("---\ntype: CDR\nstatus: accepted\n---\n", encoding="utf-8")
    (drafts / "CDR-rej.md").write_text("---\ntype: CDR\nstatus: rejected\n---\n", encoding="utf-8")

    out = _run_boot(twin, project, use_stats=use_stats)
    assert "## CDR Index" in out
    assert "## Project CDR Index" in out
    proj_lines = _section_lines(out, "## Project CDR Index")
    assert "CDR-local-rule" in "\n".join(proj_lines)
    assert "editing local project memory" in "\n".join(proj_lines)
    assert "Use when editing" not in "\n".join(proj_lines)
    assert "1 CDR draft(s)" in out
    assert "1 project CDRs" in out

    stats = _run_stats(twin, project, td)
    assert stats["project_cdrs"] == 1
    assert stats["pending_drafts"]["cdr"] == 1


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_project_cdrs_stop_before_archived_and_skip_topic_map(tmp_path, twin):
    td = _make_directives(
        tmp_path / "directives",
        "# CDR\n| ID | Path | Type | Use When |\n|---|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/process/foo.md | Rule | Use when testing org CDR |\n",
    )
    project = _init_project(tmp_path / "project", td)
    (project / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/control-plane").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/cdr.md").write_text(
        "# Context Directive Records (CDR)\n\n"
        "## Sub-System Topic Map\n\n"
        "| Sub-System | Active | Archived | Index |\n"
        "|------------|--------|----------|-------|\n"
        "| control-plane | 1 | 0 | [control-plane/index.md](control-plane/index.md) |\n"
        "| knowledge-plane | 1 | 2 | [knowledge-plane/index.md](knowledge-plane/index.md) |\n\n"
        "## Active\n\n"
        "| ID | Sub-System | Title | Status | Trust | Use When |\n"
        "|----|------------|-------|--------|-------|----------|\n"
        "| [CDR-local-rule](knowledge-plane/CDR-local-rule.md) | knowledge-plane | Local Rule | stable | human-reviewed | Use when editing local \\| project memory |\n"
        "| [CDR-gate-policy](control-plane/CDR-gate-policy.md) | control-plane | Gate Policy | stable | human-reviewed | use when: checking release gates |\n\n"
        "## Archived / Deprecated\n\n"
        "| ID | Sub-System | Title | Status | Superseded By |\n"
        "|----|------------|-------|--------|---------------|\n"
        "| [CDR-retired-rule](knowledge-plane/CDR-retired-rule.md) | knowledge-plane | Retired Rule | deprecated | CDR-local-rule |\n"
        "| [CDR-superseded-rule](knowledge-plane/CDR-superseded-rule.md) | knowledge-plane | Superseded Rule | superseded | CDR-local-rule |\n",
        encoding="utf-8",
    )

    out = _run_boot(twin, project)
    proj_lines = _section_lines(out, "## Project CDR Index")
    joined = "\n".join(proj_lines)
    assert "_Total: 2 project CDRs available" in proj_lines[0]
    assert "- control-plane:" in proj_lines
    assert "  - CDR-gate-policy: checking release gates" in proj_lines
    assert "- knowledge-plane:" in proj_lines
    assert "  - CDR-local-rule: editing local | project memory" in proj_lines
    assert proj_lines.index("- control-plane:") < proj_lines.index("- knowledge-plane:")
    assert "Use when" not in joined and "use when:" not in joined
    assert "CDR-retired-rule" not in out
    assert "CDR-superseded-rule" not in out
    assert "Sub-System Topic Map" not in out

    stats = _run_stats(twin, project, td)
    assert stats["project_cdrs"] == 2

    # Empty ## Active + populated ## Archived / Deprecated must NOT emit ## Project CDR Index
    (project / "docs/adlc/memory/cdr/cdr.md").write_text(
        "# Context Directive Records (CDR)\n\n"
        "## Active\n\n"
        "_No active records._\n\n"
        "## Archived / Deprecated\n\n"
        "| ID | Sub-System | Title | Status | Superseded By |\n"
        "|----|------------|-------|--------|---------------|\n"
        "| [CDR-retired-rule](knowledge-plane/CDR-retired-rule.md) | knowledge-plane | Retired Rule | deprecated | — |\n",
        encoding="utf-8",
    )
    out_empty = _run_boot(twin, project)
    assert "## Project CDR Index" not in out_empty
    assert "CDR-retired-rule" not in out_empty
    assert _run_stats(twin, project, td)["project_cdrs"] == 0


def test_project_cdr_shadows_org_cdr_without_dropping_unrelated_and_twin_parity(tmp_path):
    td = _make_directives(
        tmp_path / "directives",
        "# CDR\n| ID | Path | Type | Status | Verified | Use When |\n"
        "|---|---|---|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/process/shared_rule.md | Rule | stable | 2026-12-01 | Use when old org shared rule |\n"
        "| CDR-2026-002 | context_modules/rules/process/keep_org_rule.md | Rule | stable | 2026-12-01 | Use when unrelated org process rule |\n"
        "| CDR-slug-overlap | context_modules/rules/security/CDR-slug-overlap.md | Rule | stable | 2026-12-01 | Use when old org slug rule |\n",
    )
    project = _init_project(tmp_path / "project", td)
    (project / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/safety").mkdir(parents=True)
    (project / "docs/adlc/memory/cdr/cdr.md").write_text(
        "# Context Directive Records (CDR)\n\n"
        "## Active\n\n"
        "| ID | Sub-System | Title | Status | Trust | Use When |\n"
        "|----|------------|-------|--------|-------|----------|\n"
        "| [CDR-2026-001](knowledge-plane/CDR-2026-001.md) | knowledge-plane | Local Override | stable | human-reviewed | Use when local project override for shared rule |\n"
        "| [CDR-slug-overlap](safety/CDR-slug-overlap.md) | safety | Local Security | stable | human-reviewed | Use when local security override |\n"
        "| [CDR-only-local](knowledge-plane/CDR-only-local.md) | knowledge-plane | Only Local | stable | human-reviewed | Use when local-only project workflow |\n",
        encoding="utf-8",
    )

    out_sh = _run_boot("sh", project)
    for out in [out_sh] + ([_run_boot("ps1", project)] if shutil.which("pwsh") else []):
        org_lines = _section_lines(out, "## CDR Index")
        proj_lines = _section_lines(out, "## Project CDR Index")
        org_text = "\n".join(org_lines)
        proj_text = "\n".join(proj_lines)

        # Unrelated Org CDR survives untouched
        assert "  - keep_org_rule (CDR-2026-002): unrelated org process rule" in org_lines
        # Shadowed Org CDRs are annotated and their stale triggers are suppressed
        assert "  - shared_rule (CDR-2026-001) [shadowed by project CDR]" in org_lines
        assert "CDR-slug-overlap [shadowed by project CDR]" in org_text
        assert "old org shared rule" not in org_text
        assert "old org slug rule" not in org_text

        # Project CDR Index notes shadowing and marks overriding items
        assert "local shadows global on matching ID" in proj_lines[0]
        assert "  - CDR-2026-001 [shadows org]: local project override for shared rule" in proj_lines
        assert "  - CDR-slug-overlap [shadows org]: local security override" in proj_lines
        assert "  - CDR-only-local: local-only project workflow" in proj_lines
        assert "CDR-only-local [shadows org]" not in proj_text

    if shutil.which("pwsh"):
        out_ps = _run_boot("ps1", project)
        assert _section_lines(out_ps, "## CDR Index") == _section_lines(out_sh, "## CDR Index")
        assert _section_lines(out_ps, "## Project CDR Index") == _section_lines(
            out_sh, "## Project CDR Index"
        )
        sh_scope = next(ln for ln in out_sh.splitlines() if "_Scope:" in ln)
        ps_scope = next(ln for ln in out_ps.splitlines() if "_Scope:" in ln)
        assert ps_scope == sh_scope, "boot.sh and boot.ps1 _Scope: line diverged"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_project_cdr_memory_root_fallback_order_and_workspace_walkup(tmp_path, twin):
    td = _make_directives(
        tmp_path / "directives",
        "# CDR\n| ID | Path | Type | Use When |\n|---|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/process/foo.md | Rule | Use when org rule |\n",
    )
    project = _init_project(tmp_path / "project", td)

    def _write_cdr(mem_dir: Path, cid: str, trigger: str) -> None:
        (mem_dir / "cdr/core").mkdir(parents=True, exist_ok=True)
        (mem_dir / "cdr/cdr.md").write_text(
            "# CDR\n## Active\n| ID | Sub-System | Title | Status | Trust | Use When |\n"
            "|---|---|---|---|---|---|\n"
            f"| [{cid}](core/{cid}.md) | core | T | stable | human-reviewed | Use when {trigger} |\n",
            encoding="utf-8",
        )

    # 1. Legacy .adlc/memory/cdr/cdr.md
    _write_cdr(project / ".adlc/memory", "CDR-from-legacy", "using legacy cdr store")
    out_leg = _run_boot(twin, project)
    assert "CDR-from-legacy: using legacy cdr store" in out_leg
    assert ".adlc/memory/cdr/" in out_leg
    assert _run_stats(twin, project, td)["project_cdrs"] == 1

    # 2. Transition docs/adlc/memory/cdr/cdr.md shadows legacy
    _write_cdr(project / "docs/adlc/memory", "CDR-from-transition", "using transition cdr store")
    out_trans = _run_boot(twin, project)
    assert "CDR-from-transition: using transition cdr store" in out_trans
    assert "CDR-from-legacy" not in out_trans
    assert "docs/adlc/memory/cdr/" in out_trans
    assert _run_stats(twin, project, td)["project_cdrs"] == 1

    # 3. Canonical docs/adlc/memory/cdr/cdr.md shadows transition and legacy
    _write_cdr(project / "docs/adlc/memory", "CDR-from-canonical", "using canonical cdr store")
    out_canon = _run_boot(twin, project)
    assert "CDR-from-canonical: using canonical cdr store" in out_canon
    assert "CDR-from-transition" not in out_canon
    assert "CDR-from-legacy" not in out_canon
    assert "docs/adlc/memory/cdr/" in out_canon
    assert _run_stats(twin, project, td)["project_cdrs"] == 1

    # 4. Workspace walk-up from a child repo with no local memory
    ws = tmp_path / "workspace"
    (ws / ".git").mkdir(parents=True)
    (ws / ".gitmodules").write_text('[submodule "child"]\n', encoding="utf-8")
    _write_cdr(ws / "docs/adlc/memory", "CDR-from-workspace", "working inside child repo")
    child = _init_project(ws / "child", td)
    out_ws = _run_boot(twin, child)
    assert "## Project CDR Index" in out_ws
    assert "CDR-from-workspace: working inside child repo" in out_ws
    assert _run_stats(twin, child, td)["project_cdrs"] == 1


@pytest.mark.parametrize("use_stats", [False, True], ids=["inline", "memory-stats"])
@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_pending_cdr_filtering_excludes_retired_branch_and_closed_local_drafts(
    tmp_path, twin, use_stats
):
    td = _make_directives(
        tmp_path / "directives",
        "# CDR\n| ID | Path | Type | Use When |\n|---|---|---|---|\n"
        "| CDR-2026-001 | context_modules/rules/process/foo.md | Rule | Use when org rule |\n",
    )
    # Create an adlc branch containing ONLY retired/closed files + index file
    _git(td, "init")
    _git(td, "config", "user.name", "Test User")
    _git(td, "config", "user.email", "test@example.com")
    _git(td, "config", "commit.gpgsign", "false")
    _git(td, "add", "CDR.md")
    _git(td, "commit", "-m", "init")
    _git(td, "checkout", "-b", "adlc")
    bcdr = td / "drafts/cdr"
    bcdr.mkdir(parents=True)
    (bcdr / "CDR-002.md").write_text("---\nstatus: accepted\n---\n# accepted\n", encoding="utf-8")
    (bcdr / "CDR-003.md").write_text("---\nstatus: rejected\n---\n# rejected\n", encoding="utf-8")
    (bcdr / "CDR-031.md").write_text("status: deferred\n# deferred\n", encoding="utf-8")
    (bcdr / "cdr.md").write_text("# index\n", encoding="utf-8")
    _git(td, "add", "drafts/cdr")
    _git(td, "commit", "-m", "retired branch cdr drafts")

    project = _init_project(tmp_path / "project", td)
    drafts = project / ".adlc/drafts/cdr"
    drafts.mkdir(parents=True)
    # Index/meta files must never count even if they have status: draft or no status
    (drafts / "cdr.md").write_text("# Context Directive Records\n", encoding="utf-8")
    (drafts / "index.md").write_text("# Index\nstatus: draft\n", encoding="utf-8")
    (drafts / "log.md").write_text("# Log\n", encoding="utf-8")
    (drafts / "MEMORY.md").write_text("# Memory\n", encoding="utf-8")
    # Closed local files must never count
    (drafts / "CDR-done-fm.md").write_text("---\ntype: CDR\nstatus: accepted\n---\n", encoding="utf-8")
    (drafts / "CDR-done-bold.md").write_text("## CDR\n### Status: **Accepted**\n", encoding="utf-8")
    (drafts / "CDR-rejected.md").write_text("---\ntype: CDR\nstatus: rejected\n---\n", encoding="utf-8")
    (drafts / "CDR-deferred.md").write_text("status: deferred\n# deferred\n", encoding="utf-8")
    (drafts / "CDR-archived.md").write_text("status: archived\n# archived\n", encoding="utf-8")
    # Open local files (must count: exactly 2)
    (drafts / "CDR-open-proposed.md").write_text(
        "---\ntype: CDR\nstatus: proposed\n---\nBody mentions status: accepted in prose.\n",
        encoding="utf-8",
    )
    (drafts / "CDR-open-draft.md").write_text(
        "---\ntype: CDR\nstatus: draft\n---\n# Draft rule\n", encoding="utf-8"
    )

    out = _run_boot(twin, project, use_stats=use_stats)
    m = re.search(r"\|\s*—\s*\|\s*(\d+)\s+CDR draft\(s\)", out)
    assert m, f"expected 2 CDR draft(s) row in output:\n{out[-2000:]}"
    assert int(m.group(1)) == 2, f"expected exactly 2 open CDR drafts, got {m.group(1)}"

    stats = _run_stats(twin, project, td)
    assert stats["pending_drafts"]["cdr"] == 2


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_org_cdr_stops_before_archived_section(tmp_path, twin):
    td = _make_directives(
        tmp_path / "directives",
        "# Context Directive Records (Derived Index)\n\n"
        "## CDR Index\n\n"
        "| ID | Path | Type | Description | Generated | Verified | Status | Trust | Use When |\n"
        "|----|------|------|-------------|-----------|----------|--------|-------|----------|\n"
        "| CDR-2026-001 | context_modules/rules/process/active_rule.md | Rule | d | — | — | stable | human-reviewed | Use when active org rule |\n\n"
        "## Archived / Deprecated\n\n"
        "| ID | Path | Type | Description | Status |\n"
        "|----|------|------|-------------|--------|\n"
        "| CDR-2026-099 | context_modules/rules/process/retired_org.md | Rule | d | deprecated |\n",
    )
    project = _init_project(tmp_path / "project", td)
    out = _run_boot(twin, project)
    assert "_Total: 1 CDRs available._" in out
    assert "active_rule (CDR-2026-001): active org rule" in out
    assert "retired_org" not in out
    assert "CDR-2026-099" not in out

    stats = _run_stats(twin, project, td)
    assert stats["org_cdrs"] == 1


def test_team_boot_skill_md_documents_dual_cdr_and_open_pending_filter():
    text = SKILL_MD.read_text(encoding="utf-8")
    assert "Project CDR Index" in text
    assert "docs/adlc/memory/cdr/cdr.md" in text
    assert "Archived / Deprecated" in text
    assert "shadow" in text.lower()
