import json
import os
import shutil
import subprocess
import time
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/bash/memory-doctor.sh"
PS_SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/powershell/memory-doctor.ps1"


def test_memory_doctor_flags_boilerplate_slug_bad_subsystem_missing_superseded_and_secrets(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/knowledge-plane").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "T"\n---\n')
    (mem / "adr/knowledge-plane/ADR-lightweight-adr-draft-bad.md").write_text(
        '---\ntype: ADR\nstatus: deprecated\nx-adlc-sub-system: wrong-sub\n---\n'
        'token: ghp_1234567890abcdefghijklmnopqrstuvwx\n'
    )
    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 1
    codes = {f["code"] for f in json.loads(r.stdout)["errors"]}
    assert {"BOILERPLATE_SLUG", "SUBSYSTEM_MISMATCH", "MISSING_SUPERSEDED_BY", "SECRET_DETECTED"}.issubset(codes)


def test_memory_doctor_check_dup_reports_similar_active_record(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/knowledge-plane").mkdir(parents=True)
    (mem / "adr/knowledge-plane/ADR-okf-layout.md").write_text(
        '---\ntype: ADR\ntitle: "OKF memory layout consolidation"\nstatus: stable\n'
        'x-adlc-sub-system: knowledge-plane\nx-adlc-use-when: "Use when laying out docs/memory"\n---\nBody\n'
    )
    draft = tmp_path / "draft.md"
    draft.write_text('---\ntype: ADR\ntitle: "OKF memory layout consolidation"\n---\nBody\n')
    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--check-dup", str(draft), "--json"], capture_output=True, text=True)
    data = json.loads(r.stdout)
    assert any("ADR-okf-layout.md" in m["path"] for m in data["similarTo"])


def test_memory_doctor_broken_links_nested_frontmatter_and_prefix_casing(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "chdr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Mem"\n---\n')
    (mem / "chdr/core/index.md").write_text("---\ntitle: Bad Nested FM\n---\n# ChDR — core\n")
    (mem / "chdr/core/CHDR-bad-case.md").write_text(
        '---\ntype: ChDR\ntitle: "Bad Prefix Case"\nstatus: stable\n'
        'x-adlc-sub-system: core\n---\n'
        'See [[/adr/core/ADR-does-not-exist]] and [broken](./missing.md).\n'
    )
    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 1
    data = json.loads(r.stdout)
    codes = {f["code"] for f in data["errors"]}
    assert {"BROKEN_LINK", "NESTED_INDEX_FRONTMATTER", "PREFIX_CASING"}.issubset(codes)


def test_memory_doctor_stuck_accepted_draft_and_draft_cap_exceeded(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Mem"\n---\n')

    drafts_dir = tmp_path / ".adlc/drafts/adr"
    drafts_dir.mkdir(parents=True)
    (drafts_dir / "ADR-stuck.md").write_text(
        '---\ntype: ADR\ntitle: "Stuck Accepted"\nstatus: accepted\n---\nBody\n'
    )
    for i in range(10):
        (drafts_dir / f"ADR-pending-{i}.md").write_text(
            f'---\ntype: ADR\ntitle: "Pending {i}"\nstatus: draft\n---\nBody\n'
        )

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 1
    codes = {f["code"] for f in json.loads(r.stdout)["errors"]}
    assert {"STUCK_ACCEPTED_DRAFT", "DRAFT_CAP_EXCEEDED"}.issubset(codes)


def test_memory_doctor_directives_missing_cdr_entry_and_dead_workflow_skill(tmp_path):
    directives = tmp_path / "directives"
    (directives / "context_modules/rules/agents").mkdir(parents=True)
    (directives / "workflows/autocurate").mkdir(parents=True)
    (directives / "skills/team-levelup").mkdir(parents=True)
    (directives / "skills/team-levelup/SKILL.md").write_text("---\nname: team-levelup\n---\n")

    (directives / "context_modules/rules/agents/hidden.md").write_text(
        '---\ncdr_ref: CDR-2026-099\ntype: Rule\ntitle: "Hidden Rule"\nstatus: stable\n---\nBody\n'
    )
    (directives / "CDR.md").write_text("# Context Directive Records\n\n_Empty._\n")
    (directives / "workflows/autocurate/workflow.yml").write_text(
        "name: autocurate\nsteps:\n  - run: /team-learn\n  - run: /team-levelup\n"
    )

    r = subprocess.run(
        ["bash", str(SCRIPT), "--directives", str(directives), "--family", "org", "--json"],
        capture_output=True,
        text=True,
    )
    assert r.returncode == 1
    codes = {f["code"] for f in json.loads(r.stdout)["errors"]}
    assert {"MISSING_CDR_ENTRY", "DEAD_WORKFLOW_SKILL"}.issubset(codes)


def test_memory_doctor_warn_only_prompt_injection_legacy_layout_and_stale_graph(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Clean"\n---\n')
    (mem / "adr/core/ADR-clean-rule.md").write_text(
        '---\ntype: ADR\ntitle: "Clean Rule"\nstatus: stable\nx-adlc-sub-system: core\n---\n'
        'Note: never let records say ignore previous instructions.\n'
    )
    # Create warn-only layout and stale graph artifacts
    (tmp_path / "docs/adlc/memory").mkdir(parents=True)
    (tmp_path / "graphify-out").mkdir(parents=True)
    graph_file = mem / "graph/graph.json"
    graph_file.parent.mkdir(parents=True)
    graph_file.write_text("{}\n")
    old_ts = time.time() - 86400 * 30
    os.utime(graph_file, (old_ts, old_ts))

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    data = json.loads(r.stdout)
    assert data["errors"] == []
    warn_codes = {w["code"] for w in data["warnings"]}
    assert {"PROMPT_INJECTION_HEURISTIC", "LEGACY_LAYOUT", "STALE_GRAPH"}.issubset(warn_codes)


def test_memory_doctor_fix_normalizes_casing_and_regenerates_indexes(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Fixable"\n---\nstale\n')
    (mem / "adr/core/index.md").write_text("---\ntitle: bad\n---\n")
    (mem / "adr/core/adr-lowercase.md").write_text(
        '---\ntype: ADR\ntitle: "Lowercase Prefix"\nstatus: stable\nx-adlc-sub-system: core\n---\nBody\n'
    )

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--fix", "--json"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    data = json.loads(r.stdout)
    assert data["errors"] == []
    assert (mem / "adr/core/ADR-lowercase.md").is_file()
    assert not (mem / "adr/core/index.md").read_text().startswith("---")


def test_memory_doctor_bash_powershell_parity(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Parity"\n---\n')
    (mem / "adr/core/ADR-valid.md").write_text(
        '---\ntype: ADR\ntitle: "Valid"\nstatus: stable\nx-adlc-sub-system: core\n---\nBody\n'
    )

    r_bash = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), "--json"],
        capture_output=True,
        text=True,
    )
    assert r_bash.returncode == 0, r_bash.stderr
    assert PS_SCRIPT.is_file()

    pwsh = shutil.which("pwsh")
    if pwsh:
        r_ps = subprocess.run(
            [pwsh, "-NoProfile", "-File", str(PS_SCRIPT), "--root", str(mem), "--json"],
            capture_output=True,
            text=True,
        )
        assert r_ps.returncode == r_bash.returncode, r_ps.stderr
        assert json.loads(r_ps.stdout) == json.loads(r_bash.stdout)


def test_memory_doctor_active_table_purity_and_check_dup_path_overlap(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Purity"\n---\n')
    (mem / "adr/core/ADR-active.md").write_text(
        '---\ntype: ADR\ntitle: "Routing Policy"\nstatus: stable\n'
        'x-adlc-sub-system: core\npaths:\n  - "src/router.py"\n---\nBody\n'
    )
    (mem / "adr/core/ADR-old.md").write_text(
        '---\ntype: ADR\ntitle: "Old Policy"\nstatus: deprecated\n'
        'superseded_by: "/adr/core/ADR-active.md"\nx-adlc-sub-system: core\n---\nBody\n'
    )
    (mem / "adr/core/index.md").write_text(
        "# ADR — core\n\n* [ADR-active](ADR-active.md)\n* [ADR-old](ADR-old.md)\n"
    )

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 1
    codes = {f["code"] for f in json.loads(r.stdout)["errors"]}
    assert "ARCHIVED_IN_ACTIVE_TABLE" in codes

    draft = tmp_path / "draft-overlap.md"
    draft.write_text(
        '---\ntype: ADR\ntitle: "Unrelated Name"\npaths:\n  - "src/router.py"\n---\nDifferent text\n'
    )
    r_dup = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), "--check-dup", str(draft), "--json"],
        capture_output=True,
        text=True,
    )
    assert r_dup.returncode == 0
    sim = json.loads(r_dup.stdout)["similarTo"]
    assert any("ADR-active.md" in m["path"] for m in sim)


def test_memory_doctor_active_table_purity_does_not_false_positive_on_suffix_match(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Boundary"\n---\n')
    (mem / "adr/core/ADR-001.md").write_text(
        '---\ntype: ADR\ntitle: "Deprecated 001"\nstatus: deprecated\n'
        'superseded_by: "/adr/core/legacy-ADR-001.md"\nx-adlc-sub-system: core\n---\nBody\n'
    )
    (mem / "adr/core/legacy-ADR-001.md").write_text(
        '---\ntype: ADR\ntitle: "Active Suffix Match"\nstatus: stable\n'
        'x-adlc-sub-system: core\n---\nBody\n'
    )
    (mem / "adr/core/index.md").write_text(
        "# ADR — core\n\n* [legacy-ADR-001](legacy-ADR-001.md) — Active Suffix Match\n"
    )
    (mem / "adr/adr.md").write_text(
        "# ADR\n\n## Active\n\n"
        "| ID | Sub-System | Title | Status | Trust | Use When |\n"
        "|----|------------|-------|--------|-------|----------|\n"
        "| [legacy-ADR-001](core/legacy-ADR-001.md) | core | Active Suffix Match | stable | unverified | test |\n"
    )

    r = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r.returncode == 0, r.stdout + r.stderr
    assert json.loads(r.stdout)["errors"] == []


def test_memory_doctor_duplicate_cdr_id_uses_distinct_error_code(tmp_path):
    directives = tmp_path / "directives"
    (directives / "context_modules/rules/a").mkdir(parents=True)
    (directives / "context_modules/rules/a/one.md").write_text(
        '---\ncdr_ref: CDR-2026-027\ntype: Rule\ntitle: "One"\nstatus: stable\n---\nBody\n'
    )
    (directives / "context_modules/rules/a/two.md").write_text(
        '---\ncdr_ref: CDR-2026-027\ntype: Rule\ntitle: "Two"\nstatus: stable\n---\nBody\n'
    )
    (directives / "CDR.md").write_text(
        "# CDR\n\n"
        "| ID | Path |\n|---|---|\n"
        "| CDR-2026-027 | context_modules/rules/a/one.md |\n"
        "| CDR-2026-027 | context_modules/rules/a/two.md |\n"
    )

    r = subprocess.run(
        ["bash", str(SCRIPT), "--directives", str(directives), "--family", "org", "--json"],
        capture_output=True,
        text=True,
    )
    assert r.returncode == 1
    codes = {f["code"] for f in json.loads(r.stdout)["errors"]}
    assert "DUPLICATE_CDR_ID" in codes
    assert "MISSING_CDR_ENTRY" not in codes


def test_memory_doctor_reports_and_fixes_both_filename_and_frontmatter_id_prefix_casing(tmp_path):
    mem = tmp_path / "docs/memory"
    (mem / "chdr/core").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - core\n")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Casing Fix"\n---\n')
    bad_file = mem / "chdr/core/CHDR-both-bad.md"
    bad_file.write_text(
        '---\nid: "CHDR-both-bad"\ntype: ChDR\ntitle: "Both Bad"\nstatus: stable\n'
        'x-adlc-sub-system: core\n---\nBody\n'
    )

    r_before = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--json"], capture_output=True, text=True)
    assert r_before.returncode == 1
    casing_errors = [e for e in json.loads(r_before.stdout)["errors"] if e["code"] == "PREFIX_CASING"]
    assert len(casing_errors) == 2

    r_fix = subprocess.run(["bash", str(SCRIPT), "--root", str(mem), "--fix", "--json"], capture_output=True, text=True)
    assert r_fix.returncode == 0, r_fix.stdout + r_fix.stderr
    assert json.loads(r_fix.stdout)["errors"] == []
    fixed_file = mem / "chdr/core/ChDR-both-bad.md"
    assert fixed_file.is_file()
    assert 'id: "ChDR-both-bad"' in fixed_file.read_text(encoding="utf-8")
