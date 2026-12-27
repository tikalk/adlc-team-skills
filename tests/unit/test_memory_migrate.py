import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import memory_migrate as mm

INDEX_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-index.sh"
DOCTOR_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-doctor.sh"


def test_migration_script_dry_run_and_invariants(tmp_path):
    old = tmp_path / "docs/memory/adr"
    old.mkdir(parents=True)
    (old / "ADR-lightweight-adr-draft-foo.md").write_text(
        "---\nstatus: Accepted\ndate: 2026-10-01\nsub-system: Factory (review)\n---\n\n"
        "# ADR-lightweight-adr-draft-foo: Use strict review gates\n\nBody text stays verbatim.\n",
        encoding="utf-8",
    )
    (old / "ADR-other.md").write_text(
        "---\nstatus: Accepted\ndate: 2026-10-02\nsub-system: knowledge-plane\n---\n\n"
        "# ADR-other: Other\n\nSee [foo](ADR-lightweight-adr-draft-foo.md).\n",
        encoding="utf-8",
    )
    plan = mm.plan_migration(tmp_path)
    assert plan["renames"]["ADR-lightweight-adr-draft-foo.md"].endswith(
        "control-plane/ADR-use-strict-review-gates.md"
    )
    mm.apply_migration(tmp_path, plan)
    migrated = tmp_path / "docs/adlc/memory/adr/control-plane/ADR-use-strict-review-gates.md"
    assert migrated.exists()
    assert "Body text stays verbatim." in migrated.read_text(encoding="utf-8")
    other = (tmp_path / "docs/adlc/memory/adr/knowledge-plane/ADR-other.md").read_text(encoding="utf-8")
    assert "/adr/control-plane/ADR-use-strict-review-gates.md" in other
    assert "ADR-lightweight-adr-draft-foo.md" in (tmp_path / "docs/adlc/memory/MIGRATION.md").read_text(
        encoding="utf-8"
    )


def test_migration_rewrites_links_with_backticks_in_label_but_skips_code_spans(tmp_path):
    old = tmp_path / "docs/memory/adr"
    old.mkdir(parents=True)
    (old / "ADR-target.md").write_text(
        "---\nstatus: Accepted\ndate: 2026-10-01\nsub-system: control-plane\n---\n\n"
        "# ADR-target: Target\n\nBody.\n",
        encoding="utf-8",
    )
    (old / "ADR-source.md").write_text(
        "---\nstatus: Accepted\ndate: 2026-10-02\nsub-system: knowledge-plane\n---\n\n"
        "# ADR-source: Source\n\n"
        "See [`ADR-target` with `code`](ADR-target.md) and literal `[x](ADR-target.md)`.\n",
        encoding="utf-8",
    )
    plan = mm.plan_migration(tmp_path)
    mm.apply_migration(tmp_path, plan)
    text = (tmp_path / "docs/adlc/memory/adr/knowledge-plane/ADR-source.md").read_text(encoding="utf-8")
    assert "[`ADR-target` with `code`](/adr/control-plane/ADR-target.md)" in text
    assert "`[x](ADR-target.md)`" in text


def test_migration_normalizes_frontmatter_casing_superseded_and_doctor_passes(tmp_path):
    old_adr = tmp_path / "docs/memory/adr"
    old_chdr = tmp_path / "docs/memory/chdr"
    old_pdr = tmp_path / "docs/memory/pdr"
    old_adr.mkdir(parents=True)
    old_chdr.mkdir(parents=True)
    old_pdr.mkdir(parents=True)

    # Double -amendment + superseded-by + drifted sub-system
    (old_adr / "ADR-amendment-1-foo-bar-amendment-1.md").write_text(
        "---\n"
        "status: Superseded\n"
        "superseded-by: ADR-replacement\n"
        "date: 2026-10-05\n"
        "sub-system: Factory (executor / tracker-integration)\n"
        "---\n\n"
        "# ADR-amendment-1-foo-bar-amendment-1 Amendment 1: Clean Executor Hand-Off\n\n"
        "Original prose must not change.\n",
        encoding="utf-8",
    )
    (old_adr / "ADR-replacement.md").write_text(
        "---\nstatus: completed\ndate: 2026-10-06\nsub-system: execution-harness\n---\n\n"
        "# ADR-replacement: Replacement\n\nReplaces [old](./ADR-amendment-1-foo-bar-amendment-1.md).\n",
        encoding="utf-8",
    )
    # Uppercase CHDR prefix + boilerplate slug
    (old_chdr / "CHDR-lightweight-chdr-draft-remote-lane.md").write_text(
        "---\nstatus: accepted\ndate: 2026-10-24\ntype: abandoned\n---\n\n"
        "# CHDR-lightweight-chdr-draft-remote-lane: Skill-side remote lane abandoned\n\n"
        "Abandonment rationale stays intact.\n",
        encoding="utf-8",
    )
    # Legacy PDR without YAML frontmatter
    (old_pdr / "PDR-no-fm.md").write_text(
        "## PDR-no-fm: Comprehension Debt Tracking\n\n"
        "### Status\n\n**Accepted**\n\n"
        "### Date\n\n2026-09-02\n\n"
        "### Feature-Area\n\nobservability-plane\n\n"
        "### Context\n\nBody stays verbatim.\n",
        encoding="utf-8",
    )
    # Stale root adr.md and existing MIGRATION.md (source/legacy side)
    (tmp_path / "docs/memory/adr.md").write_text("# Old index\n", encoding="utf-8")
    (tmp_path / "docs/memory/MIGRATION.md").write_text(
        "# Migration Map: Numeric IDs to Slugs\n\n| Family | Old ID | New Path |\n|--------|--------|----------|\n",
        encoding="utf-8",
    )

    plan = mm.plan_migration(tmp_path)
    assert plan["unmapped_subsystems"] == []
    assert plan["collisions"] == []
    mm.apply_migration(tmp_path, plan)

    # Stale source-side adr.md removed
    assert not (tmp_path / "docs/memory/adr.md").exists()

    # Check OKF v0.3 frontmatter & canonical layout
    chdr_target = tmp_path / "docs/adlc/memory/chdr/execution-harness/ChDR-skill-side-remote-lane-abandoned.md"
    assert chdr_target.exists()
    chdr_fm, chdr_body = mm.parse_frontmatter(chdr_target.read_text(encoding="utf-8"))
    assert chdr_fm["type"] == "ChDR"
    assert chdr_fm["status"] == "stable"
    assert chdr_fm["x-adlc-sub-system"] == "execution-harness"
    assert "Abandonment rationale stays intact." in chdr_body

    # Check superseded record normalized to deprecated + superseded_by
    sup_rel = plan["renames"]["ADR-amendment-1-foo-bar-amendment-1.md"]
    sup_path = tmp_path / "docs/adlc/memory" / sup_rel
    assert sup_path.exists()
    sup_fm, sup_body = mm.parse_frontmatter(sup_path.read_text(encoding="utf-8"))
    assert sup_fm["status"] == "deprecated"
    assert sup_fm["x-adlc-status"] == "superseded"
    assert sup_fm["superseded_by"] == "/adr/execution-harness/ADR-replacement.md"
    assert sup_fm["x-adlc-sub-system"] == "execution-harness"
    assert "Original prose must not change." in sup_body

    # Check no-frontmatter PDR got OKF v0.3 frontmatter and landed in observability-plane
    pdr_path = tmp_path / "docs/adlc/memory/pdr/observability-plane/PDR-no-fm.md"
    assert pdr_path.exists()
    pdr_fm, pdr_body = mm.parse_frontmatter(pdr_path.read_text(encoding="utf-8"))
    assert pdr_fm["type"] == "PDR"
    assert pdr_fm["status"] == "stable"
    assert pdr_fm["x-adlc-sub-system"] == "observability-plane"
    assert "Body stays verbatim." in pdr_body

    # Compile indexes and run doctor -> must exit 0
    idx_proc = subprocess.run(
        ["bash", str(INDEX_SH), "--root", str(tmp_path / "docs/adlc/memory")],
        capture_output=True,
        text=True,
        check=False,
    )
    assert idx_proc.returncode == 0, idx_proc.stderr
    doc_proc = subprocess.run(
        ["bash", str(DOCTOR_SH), "--root", str(tmp_path / "docs/adlc/memory"), "--json"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert doc_proc.returncode == 0, doc_proc.stdout + doc_proc.stderr

    # Idempotency: planning again after migration finds 0 records to migrate
    plan2 = mm.plan_migration(tmp_path)
    assert plan2["moves"] == []


def test_migration_cli_dry_run_exits_zero(tmp_path):
    old = tmp_path / "docs/memory/adr"
    old.mkdir(parents=True)
    (old / "ADR-sample.md").write_text(
        "---\nstatus: accepted\ndate: 2026-10-01\nsub-system: spec-harness\n---\n\n"
        "# ADR-sample: Sample\n\nBody.\n",
        encoding="utf-8",
    )
    script = ROOT / "scripts/memory_migrate.py"
    proc = subprocess.run(
        [sys.executable, str(script), "--repo", str(tmp_path), "--dry-run"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, proc.stderr
    assert "spec-harness" in proc.stdout
    # Dry-run must not create the target store docs/adlc/memory/
    assert not (tmp_path / "docs/adlc/memory").exists()
