import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).parents[2]
LEVELUP_SH = ROOT / "skills/team/team-levelup/scripts/bash/team-levelup.sh"
LEVELUP_PS1 = ROOT / "skills/team/team-levelup/scripts/powershell/team-levelup.ps1"
HELPERS_SH = ROOT / "skills/team/team-levelup/scripts/bash/helpers.sh"
HELPERS_PS1 = ROOT / "skills/team/team-levelup/scripts/powershell/helpers.ps1"
SKILL_MD = ROOT / "skills/team/team-levelup/SKILL.md"
MEMORY_INDEX_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-index.sh"
MEMORY_INDEX_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-index.ps1"
MEMORY_DOCTOR_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-doctor.sh"

requires_pwsh = pytest.mark.skipif(
    shutil.which("pwsh") is None,
    reason="pwsh not installed",
)


def _clean_env(tmp_path: Path, extra: dict | None = None) -> dict:
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("PROJECT_ROOT", "TEAM_AI_DIRECTIVES", "ADLC_MEMORY_INDEX", "ADLC_NOW_UTC")
    }
    # Isolate HOME so tests do not accidentally pick up a user-level memory-index
    env["HOME"] = str(tmp_path / "_home")
    (tmp_path / "_home").mkdir(exist_ok=True)
    if extra:
        env.update(extra)
    return env


def test_promote_local_stage1_and_list_upstream(tmp_path):
    (tmp_path / ".git").mkdir()
    (tmp_path / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n")
    draft_dir = tmp_path / ".adlc/drafts/cdr"
    draft_dir.mkdir(parents=True)
    draft = draft_dir / "CDR-prefer-pure-shell-twins.md"
    draft.write_text(
        '---\ntype: CDR\ntitle: "Prefer pure shell twins"\nstatus: proposed\n'
        'x-adlc-use-when: "Use when adding skill scripts"\n---\nBody.\n'
    )
    r = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(draft),
         "--sub-system", "knowledge-plane", "--scope", "org-candidate",
         "--verifier", "human:lior"],
        cwd=tmp_path, capture_output=True, text=True,
    )
    assert r.returncode == 0, r.stderr
    promoted = tmp_path / "docs/adlc/memory/cdr/knowledge-plane/CDR-prefer-pure-shell-twins.md"
    assert promoted.exists() and not draft.exists()
    text = promoted.read_text()
    assert "status: stable" in text
    assert "x-adlc-sub-system: knowledge-plane" in text
    assert "x-adlc-scope: org-candidate" in text
    assert "human:lior" in text
    r2 = subprocess.run(["bash", str(LEVELUP_SH), "--list-upstream"], cwd=tmp_path, capture_output=True, text=True)
    assert r2.returncode == 0, r2.stderr
    items = json.loads(r2.stdout)
    assert any("CDR-prefer-pure-shell-twins.md" in item["path"] for item in items)


def test_setup_json_layout_priority_and_upstream_count(tmp_path):
    # 1. Legacy .adlc/memory/ layout
    legacy_repo = tmp_path / "legacy"
    (legacy_repo / ".git").mkdir(parents=True)
    (legacy_repo / ".adlc/memory/cdr/core").mkdir(parents=True)
    (legacy_repo / ".adlc/memory/cdr/core/CDR-legacy-cand.md").write_text(
        '---\ntype: CDR\ntitle: "Legacy Cand"\nstatus: stable\n'
        'x-adlc-sub-system: core\nx-adlc-scope: org-candidate\n---\nBody.\n',
        encoding="utf-8",
    )
    r_leg = subprocess.run(
        ["bash", str(LEVELUP_SH), "--setup"],
        cwd=legacy_repo, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_leg.returncode == 0, r_leg.stderr
    d_leg = json.loads(r_leg.stdout)
    assert d_leg["LOCAL_CDR_DRAFTS_DIR"] == str(legacy_repo / ".adlc/drafts/cdr")
    assert d_leg["PROJECT_CDR_DIR"] == str(legacy_repo / ".adlc/memory/cdr")
    assert d_leg["UPSTREAM_CANDIDATES"] == 1

    # 2. Transition docs/adlc/memory/ beats legacy .adlc/memory/
    (legacy_repo / "docs/adlc/memory/cdr/core").mkdir(parents=True)
    r_trans = subprocess.run(
        ["bash", str(LEVELUP_SH), "--setup"],
        cwd=legacy_repo, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_trans.returncode == 0, r_trans.stderr
    d_trans = json.loads(r_trans.stdout)
    assert d_trans["PROJECT_CDR_DIR"] == str(legacy_repo / "docs/adlc/memory/cdr")
    assert d_trans["UPSTREAM_CANDIDATES"] == 0

    # 3. Canonical docs/adlc/memory/ beats transition docs/adlc/memory/
    (legacy_repo / "docs/adlc/memory/cdr/platform").mkdir(parents=True)
    (legacy_repo / "docs/adlc/memory/cdr/platform/CDR-cand-one.md").write_text(
        '---\ntype: CDR\ntitle: "Cand One"\nstatus: stable\n'
        'x-adlc-sub-system: platform\nx-adlc-scope: org-candidate\n---\nBody.\n',
        encoding="utf-8",
    )
    (legacy_repo / "docs/adlc/memory/cdr/platform/CDR-local-only.md").write_text(
        '---\ntype: CDR\ntitle: "Local Only"\nstatus: stable\n'
        'x-adlc-sub-system: platform\nx-adlc-scope: project\n---\nBody.\n',
        encoding="utf-8",
    )
    (legacy_repo / "docs/adlc/memory/cdr/platform/CDR-already-sent.md").write_text(
        '---\ntype: CDR\ntitle: "Already Sent"\nstatus: stable\n'
        'x-adlc-sub-system: platform\nx-adlc-scope: org-candidate\n'
        'x-adlc-upstreamed: "https://example.org/pr/1"\n---\nBody.\n',
        encoding="utf-8",
    )
    r_canon = subprocess.run(
        ["bash", str(LEVELUP_SH), "--setup"],
        cwd=legacy_repo, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_canon.returncode == 0, r_canon.stderr
    d_canon = json.loads(r_canon.stdout)
    assert d_canon["PROJECT_CDR_DIR"] == str(legacy_repo / "docs/adlc/memory/cdr")
    assert d_canon["UPSTREAM_CANDIDATES"] == 1


def test_promote_local_invokes_memory_index_and_passes_doctor(tmp_path):
    (tmp_path / ".git").mkdir()
    mem = tmp_path / "docs/adlc/memory"
    (mem / "cdr/knowledge-plane").mkdir(parents=True)
    (mem / "subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n", encoding="utf-8")
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Project Memory"\n---\n', encoding="utf-8")

    draft_dir = tmp_path / ".adlc/drafts/cdr"
    draft_dir.mkdir(parents=True)
    draft = draft_dir / "CDR-prefer-pure-shell-twins.md"
    draft.write_text(
        '---\ntype: pattern\ntitle: "Prefer pure shell twins"\nstatus: proposed\n'
        'x-adlc-use-when: "Use when adding skill scripts"\n---\n\n# Prefer pure shell twins\n\nBody.\n',
        encoding="utf-8",
    )

    env = _clean_env(tmp_path, {"ADLC_MEMORY_INDEX": str(MEMORY_INDEX_SH)})
    r = subprocess.run(
        [
            "bash", str(LEVELUP_SH),
            "--promote-local", str(draft),
            "--sub-system", "knowledge-plane",
            "--scope", "project",
            "--verifier", "human:lior",
        ],
        cwd=tmp_path, env=env, capture_output=True, text=True,
    )
    assert r.returncode == 0, r.stderr
    res = json.loads(r.stdout)
    assert res["reindexed"] is True
    assert res["id"] == "CDR-prefer-pure-shell-twins"
    assert res["scope"] == "project"

    # memory-index compiled cdr.md and knowledge-plane/index.md
    cdr_idx = (mem / "cdr/cdr.md").read_text(encoding="utf-8")
    sub_idx = (mem / "cdr/knowledge-plane/index.md").read_text(encoding="utf-8")
    assert "CDR-prefer-pure-shell-twins" in cdr_idx
    assert "human-reviewed" in cdr_idx
    assert "CDR-prefer-pure-shell-twins" in sub_idx
    assert not sub_idx.startswith("---")

    # memory-doctor passes with zero errors on the promoted bundle
    r_doc = subprocess.run(
        ["bash", str(MEMORY_DOCTOR_SH), "--root", str(mem), "--json"],
        cwd=tmp_path, env=env, capture_output=True, text=True,
    )
    assert r_doc.returncode == 0, r_doc.stdout + r_doc.stderr
    assert json.loads(r_doc.stdout)["errors"] == []


def test_promote_local_skips_reindex_when_memory_index_absent(tmp_path):
    (tmp_path / ".git").mkdir()
    (tmp_path / "docs/adlc/memory/cdr/core").mkdir(parents=True)
    draft = tmp_path / ".adlc/drafts/cdr/CDR-graceful-skip.md"
    draft.parent.mkdir(parents=True)
    draft.write_text('---\ntype: CDR\ntitle: "Graceful Skip"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")

    r = subprocess.run(
        [
            "bash", str(LEVELUP_SH),
            "--promote-local", str(draft),
            "--sub-system", "core",
            "--scope", "project",
        ],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r.returncode == 0, r.stderr
    res = json.loads(r.stdout)
    assert res["reindexed"] is False
    promoted = tmp_path / "docs/adlc/memory/cdr/core/CDR-graceful-skip.md"
    assert promoted.is_file() and not draft.exists()
    content = promoted.read_text(encoding="utf-8")
    assert "process:team-levelup" in content


def test_promote_local_rejects_invalid_inputs(tmp_path):
    (tmp_path / ".git").mkdir()
    (tmp_path / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n", encoding="utf-8")
    draft_dir = tmp_path / ".adlc/drafts/cdr"
    draft_dir.mkdir(parents=True)

    # Numeric filename rejected
    num_name = "CDR-" + "001.md"
    num_draft = draft_dir / num_name
    num_draft.write_text('---\ntype: CDR\ntitle: "Numeric"\n---\nBody.\n', encoding="utf-8")
    r_num = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(num_draft),
         "--sub-system", "knowledge-plane", "--scope", "project"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_num.returncode != 0
    assert "slug" in r_num.stderr.lower() or "numeric" in r_num.stderr.lower()
    assert num_draft.exists()

    # Invalid scope rejected
    good_draft = draft_dir / "CDR-valid-slug.md"
    good_draft.write_text('---\ntype: CDR\ntitle: "Valid"\n---\nBody.\n', encoding="utf-8")
    r_scope = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(good_draft),
         "--sub-system", "knowledge-plane", "--scope", "invalid-scope"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_scope.returncode != 0
    assert "scope" in r_scope.stderr.lower()
    assert good_draft.exists()

    # Undeclared sub-system rejected
    r_sub = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(good_draft),
         "--sub-system", "undeclared-sub", "--scope", "project"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_sub.returncode != 0
    assert "sub-system" in r_sub.stderr.lower()
    assert good_draft.exists()

    # Existing destination file rejected without clobbering
    existing = tmp_path / "docs/adlc/memory/cdr/knowledge-plane/CDR-valid-slug.md"
    existing.write_text("ORIGINAL\n", encoding="utf-8")
    r_dup = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(good_draft),
         "--sub-system", "knowledge-plane", "--scope", "project"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_dup.returncode != 0
    assert "exists" in r_dup.stderr.lower()
    assert existing.read_text(encoding="utf-8") == "ORIGINAL\n"
    assert good_draft.exists()


def test_promote_local_appends_verified_and_handles_missing_frontmatter(tmp_path):
    (tmp_path / ".git").mkdir()
    (tmp_path / "docs/adlc/memory/cdr/core").mkdir(parents=True)
    draft_dir = tmp_path / ".adlc/drafts/cdr"
    draft_dir.mkdir(parents=True)

    # 1. Existing verified list gets appended
    d1 = draft_dir / "CDR-append-verified.md"
    d1.write_text(
        '---\ntype: CDR\ntitle: "Append Verified"\nstatus: proposed\n'
        'verified:\n  - { by: "process:team-init", at: "2026-12-01T00:00:00Z" }\n'
        '---\nBody 1.\n',
        encoding="utf-8",
    )
    r1 = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(d1),
         "--sub-system", "core", "--scope", "project", "--verifier", "human:lior"],
        cwd=tmp_path, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": "2026-12-21T12:00:00Z"}),
        capture_output=True, text=True,
    )
    assert r1.returncode == 0, r1.stderr
    t1 = (tmp_path / "docs/adlc/memory/cdr/core/CDR-append-verified.md").read_text(encoding="utf-8")
    assert "process:team-init" in t1
    assert 'by: "human:lior", at: "2026-12-21T12:00:00Z"' in t1

    # 2. Draft with no frontmatter gets full OKF v0.3 frontmatter synthesized
    d2 = draft_dir / "CDR-no-frontmatter.md"
    d2.write_text("# Plain Heading\n\nPlain body.\n", encoding="utf-8")
    r2 = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(d2),
         "--sub-system", "core", "--scope", "org-candidate", "--verifier", "human:lior"],
        cwd=tmp_path, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": "2026-12-21T12:00:00Z"}),
        capture_output=True, text=True,
    )
    assert r2.returncode == 0, r2.stderr
    t2 = (tmp_path / "docs/adlc/memory/cdr/core/CDR-no-frontmatter.md").read_text(encoding="utf-8")
    assert t2.startswith("---\ntype: CDR\nstatus: stable\nx-adlc-sub-system: core\nx-adlc-scope: org-candidate\n")
    assert "# Plain Heading" in t2


def test_promote_local_discovers_installed_memory_index_in_agents_dir(tmp_path):
    (tmp_path / ".git").mkdir()
    mem = tmp_path / "docs/adlc/memory"
    (mem / "cdr/core").mkdir(parents=True)
    (mem / "index.md").write_text('---\nokf_version: "0.3"\ntitle: "Installed"\n---\n', encoding="utf-8")

    # Install memory-tools under <repo>/.agents/skills/memory-tools/
    inst_dir = tmp_path / ".agents/skills/memory-tools/scripts/bash"
    inst_dir.mkdir(parents=True)
    shutil.copy2(MEMORY_INDEX_SH, inst_dir / "memory-index.sh")
    shutil.copy2(MEMORY_INDEX_SH.parent / "memory-core.sh", inst_dir / "memory-core.sh")

    draft = tmp_path / ".adlc/drafts/cdr/CDR-auto-discovered-index.md"
    draft.parent.mkdir(parents=True)
    draft.write_text('---\ntype: CDR\ntitle: "Auto Discovered"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")

    r = subprocess.run(
        ["bash", str(LEVELUP_SH), "--promote-local", str(draft),
         "--sub-system", "core", "--scope", "project"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r.returncode == 0, r.stderr
    assert json.loads(r.stdout)["reindexed"] is True
    assert "CDR-auto-discovered-index" in (mem / "cdr/cdr.md").read_text(encoding="utf-8")
    assert "CDR-auto-discovered-index" in (mem / "cdr/core/index.md").read_text(encoding="utf-8")


def test_list_upstream_filtering_and_empty(tmp_path):
    (tmp_path / ".git").mkdir()
    r_empty = subprocess.run(
        ["bash", str(LEVELUP_SH), "--list-upstream"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r_empty.returncode == 0, r_empty.stderr
    assert json.loads(r_empty.stdout) == []

    cdr_dir = tmp_path / "docs/adlc/memory/cdr/core"
    cdr_dir.mkdir(parents=True)
    # Eligible candidate
    (cdr_dir / "CDR-eligible.md").write_text(
        '---\ntype: CDR\ntitle: "Eligible Rule"\nstatus: stable\n'
        'x-adlc-sub-system: core\nx-adlc-scope: org-candidate\n'
        'x-adlc-use-when: "Use when testing"\n---\nBody.\n',
        encoding="utf-8",
    )
    # Excluded: already upstreamed
    (cdr_dir / "CDR-upstreamed.md").write_text(
        '---\ntype: CDR\ntitle: "Upstreamed"\nstatus: stable\n'
        'x-adlc-sub-system: core\nx-adlc-scope: org-candidate\n'
        'x-adlc-upstreamed: "2026-12-20"\n---\nBody.\n',
        encoding="utf-8",
    )
    # Excluded: project-scoped
    (cdr_dir / "CDR-project-only.md").write_text(
        '---\ntype: CDR\ntitle: "Project Only"\nstatus: stable\n'
        'x-adlc-sub-system: core\nx-adlc-scope: project\n---\nBody.\n',
        encoding="utf-8",
    )
    # Excluded: deprecated status
    (cdr_dir / "CDR-old-deprecated.md").write_text(
        '---\ntype: CDR\ntitle: "Old"\nstatus: deprecated\n'
        'superseded_by: "/cdr/core/CDR-eligible.md"\n'
        'x-adlc-sub-system: core\nx-adlc-scope: org-candidate\n---\nBody.\n',
        encoding="utf-8",
    )
    # Excluded: index file
    (cdr_dir / "index.md").write_text("# CDR — core\n", encoding="utf-8")

    r = subprocess.run(
        ["bash", str(LEVELUP_SH), "--list-upstream"],
        cwd=tmp_path, env=_clean_env(tmp_path), capture_output=True, text=True,
    )
    assert r.returncode == 0, r.stderr
    items = json.loads(r.stdout)
    assert len(items) == 1
    assert items[0]["id"] == "CDR-eligible"
    assert items[0]["sub_system"] == "core"
    assert items[0]["scope"] == "org-candidate"


def test_mint_cdr_slug_stage1_bounds_numeric_and_three_way_collisions(tmp_path):
    repo = tmp_path / "repo"
    (repo / ".git").mkdir(parents=True)
    directives = tmp_path / "directives"
    (directives / "context_modules/rules/shell").mkdir(parents=True)
    (repo / ".adlc").mkdir()
    (repo / ".adlc/init-options.json").write_text(
        json.dumps({"team_ai_directives": str(directives)}), encoding="utf-8"
    )

    env = _clean_env(tmp_path)

    # 1. Basic slug-only CDR-<slug>
    r1 = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", "Prefer pure shell twins"],
        cwd=repo, env=env, capture_output=True, text=True,
    )
    assert r1.returncode == 0, r1.stderr
    assert r1.stdout.strip() == "CDR-prefer-pure-shell-twins"

    # 2. Numeric inputs rejected
    for bad in ("42", "00" + "1", "CDR-" + "001", "CDR-2026-" + "005", "2026-" + "005"):
        r_bad = subprocess.run(
            ["bash", str(HELPERS_SH), "--mint-cdr", bad],
            cwd=repo, env=env, capture_output=True, text=True,
        )
        assert r_bad.returncode != 0, f"numeric title {bad!r} should be rejected"

    # 3. Length <= 60 chars even on very long title
    long_title = "Always enforce deterministic idempotent pure shell twins across every single skill repository forever"
    r_long = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", long_title],
        cwd=repo, env=env, capture_output=True, text=True,
    )
    assert r_long.returncode == 0, r_long.stderr
    slug_long = r_long.stdout.strip()
    assert slug_long.startswith("CDR-")
    assert len(slug_long) <= 60

    # 4. Collisions across .adlc/drafts/cdr/, docs/adlc/memory/cdr/, and team-ai-directives/context_modules/
    (repo / ".adlc/drafts/cdr").mkdir(parents=True)
    (repo / ".adlc/drafts/cdr/CDR-prefer-pure-shell-twins.md").write_text("# Draft\n", encoding="utf-8")
    r_c1 = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", "Prefer pure shell twins"],
        cwd=repo, env=env, capture_output=True, text=True,
    )
    assert r_c1.returncode == 0, r_c1.stderr
    assert r_c1.stdout.strip() == "CDR-prefer-pure-shell-twins-2"

    (repo / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
    (repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-prefer-pure-shell-twins-2.md").write_text("# Mem\n", encoding="utf-8")
    r_c2 = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", "Prefer pure shell twins"],
        cwd=repo, env=env, capture_output=True, text=True,
    )
    assert r_c2.returncode == 0, r_c2.stderr
    assert r_c2.stdout.strip() == "CDR-prefer-pure-shell-twins-3"

    (directives / "context_modules/rules/shell/prefer_pure_shell_twins_3.md").write_text("# Org\n", encoding="utf-8")
    r_c3 = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", "Prefer pure shell twins"],
        cwd=repo, env=env, capture_output=True, text=True,
    )
    assert r_c3.returncode == 0, r_c3.stderr
    assert r_c3.stdout.strip() == "CDR-prefer-pure-shell-twins-4"


@requires_pwsh
def test_powershell_twin_byte_parity(tmp_path):
    fixed_ts = "2026-12-21T12:00:00Z"
    sh_repo = tmp_path / "sh_repo"
    ps_repo = tmp_path / "ps_repo"

    for repo in (sh_repo, ps_repo):
        (repo / ".git").mkdir(parents=True)
        (repo / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
        (repo / "docs/adlc/memory/subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n", encoding="utf-8")
        (repo / "docs/adlc/memory/index.md").write_text('---\nokf_version: "0.3"\ntitle: "Parity"\n---\n', encoding="utf-8")
        draft_dir = repo / ".adlc/drafts/cdr"
        draft_dir.mkdir(parents=True)
        (draft_dir / "CDR-prefer-pure-shell-twins.md").write_text(
            '---\ntype: CDR\ntitle: "Prefer pure shell twins"\nstatus: proposed\n'
            'x-adlc-use-when: "Use when adding skill scripts"\n---\nBody.\n',
            encoding="utf-8",
        )

    env_sh = _clean_env(tmp_path, {"ADLC_NOW_UTC": fixed_ts, "ADLC_MEMORY_INDEX": str(MEMORY_INDEX_SH)})
    env_ps = _clean_env(tmp_path, {"ADLC_NOW_UTC": fixed_ts, "ADLC_MEMORY_INDEX": str(MEMORY_INDEX_PS1)})

    # 1. --mint-cdr parity (slug-only + numeric rejection)
    m_sh = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", "Prefer pure shell twins"],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    m_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(HELPERS_PS1), "--mint-cdr", "Prefer pure shell twins"],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert m_sh.returncode == 0 and m_ps.returncode == 0, f"sh={m_sh.stderr} ps={m_ps.stderr}"
    assert m_sh.stdout.strip() == m_ps.stdout.strip() == "CDR-prefer-pure-shell-twins-2"

    bad_num = "CDR-" + "001"
    nb_sh = subprocess.run(
        ["bash", str(HELPERS_SH), "--mint-cdr", bad_num],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    nb_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(HELPERS_PS1), "--mint-cdr", bad_num],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert nb_sh.returncode != 0 and nb_ps.returncode != 0

    # 2. --promote-local byte-identical file & index outputs
    p_sh = subprocess.run(
        [
            "bash", str(LEVELUP_SH),
            "--promote-local", str(sh_repo / ".adlc/drafts/cdr/CDR-prefer-pure-shell-twins.md"),
            "--sub-system", "knowledge-plane", "--scope", "org-candidate", "--verifier", "human:lior",
        ],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    p_ps = subprocess.run(
        [
            "pwsh", "-NoProfile", "-File", str(LEVELUP_PS1),
            "--promote-local", str(ps_repo / ".adlc/drafts/cdr/CDR-prefer-pure-shell-twins.md"),
            "--sub-system", "knowledge-plane", "--scope", "org-candidate", "--verifier", "human:lior",
        ],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert p_sh.returncode == 0, p_sh.stderr
    assert p_ps.returncode == 0, p_ps.stderr

    sh_promoted = (sh_repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-prefer-pure-shell-twins.md").read_bytes()
    ps_promoted = (ps_repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-prefer-pure-shell-twins.md").read_bytes()
    assert sh_promoted == ps_promoted

    # Compiled index files are also byte-identical
    assert (sh_repo / "docs/adlc/memory/cdr/cdr.md").read_bytes() == (ps_repo / "docs/adlc/memory/cdr/cdr.md").read_bytes()
    assert (sh_repo / "docs/adlc/memory/cdr/knowledge-plane/index.md").read_bytes() == (
        ps_repo / "docs/adlc/memory/cdr/knowledge-plane/index.md"
    ).read_bytes()

    # 3. --list-upstream byte-identical JSON (1 item, then 2 items)
    l_sh = subprocess.run(
        ["bash", str(LEVELUP_SH), "--list-upstream"],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    l_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(LEVELUP_PS1), "--list-upstream"],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert l_sh.returncode == 0 and l_ps.returncode == 0
    assert l_sh.stdout == l_ps.stdout
    assert len(json.loads(l_sh.stdout)) == 1

    for repo in (sh_repo, ps_repo):
        (repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-second-cand.md").write_text(
            '---\ntype: CDR\ntitle: "Second Cand"\nstatus: stable\n'
            'x-adlc-sub-system: knowledge-plane\nx-adlc-scope: org-candidate\n---\nBody 2.\n',
            encoding="utf-8",
        )
    l2_sh = subprocess.run(
        ["bash", str(LEVELUP_SH), "--list-upstream"],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    l2_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(LEVELUP_PS1), "--list-upstream"],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert l2_sh.returncode == 0 and l2_ps.returncode == 0
    assert l2_sh.stdout == l2_ps.stdout
    assert len(json.loads(l2_sh.stdout)) == 2

    # 4. --setup JSON parity (ignoring PID-specific ADLC_WORKTREE and repo path prefix)
    s_sh = subprocess.run(
        ["bash", str(LEVELUP_SH), "--setup"],
        cwd=sh_repo, env=env_sh, capture_output=True, text=True,
    )
    s_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(LEVELUP_PS1), "--setup"],
        cwd=ps_repo, env=env_ps, capture_output=True, text=True,
    )
    assert s_sh.returncode == 0 and s_ps.returncode == 0
    js_sh = json.loads(s_sh.stdout)
    js_ps = json.loads(s_ps.stdout)
    assert set(js_sh.keys()) == set(js_ps.keys())
    assert js_sh["UPSTREAM_CANDIDATES"] == js_ps["UPSTREAM_CANDIDATES"] == 2
    assert js_sh["LOCAL_CDR_DRAFTS_DIR"].endswith("/.adlc/drafts/cdr")
    assert js_ps["LOCAL_CDR_DRAFTS_DIR"].endswith("/.adlc/drafts/cdr")
    assert js_sh["PROJECT_CDR_DIR"].endswith("/docs/adlc/memory/cdr")
    assert js_ps["PROJECT_CDR_DIR"].endswith("/docs/adlc/memory/cdr")


def test_skill_md_documents_two_stage_okf_v03_workflow():
    text = SKILL_MD.read_text(encoding="utf-8")
    assert "--promote-local" in text
    assert "--list-upstream" in text
    assert "--upstream" in text
    assert "x-adlc-scope" in text
    assert "org-candidate" in text
    assert "x-adlc-sub-system" in text
    assert "x-adlc-upstreamed" in text
    assert "LOCAL_CDR_DRAFTS_DIR" in text
    assert "PROJECT_CDR_DIR" in text
    assert "UPSTREAM_CANDIDATES" in text
    assert "OKF v0.3" in text
    assert ".adlc/drafts/cdr/" in text


def _run_levelup(shell: str, args: list[str], cwd: Path, env: dict):
    if shell == "sh":
        cmd = ["bash", str(LEVELUP_SH), *args]
    else:
        cmd = ["pwsh", "-NoProfile", "-File", str(LEVELUP_PS1), *args]
    return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)


def test_promote_local_verifier_backslash_escaping_and_newline_rejection(tmp_path):
    shells = ["sh"] + (["ps"] if shutil.which("pwsh") else [])
    fixed_ts = "2026-12-21T12:00:00Z"
    promoted_bytes = {}

    for shell in shells:
        repo = tmp_path / f"repo_{shell}"
        (repo / ".git").mkdir(parents=True)
        (repo / "docs/adlc/memory/cdr/knowledge-plane").mkdir(parents=True)
        draft_dir = repo / ".adlc/drafts/cdr"
        draft_dir.mkdir(parents=True)

        # 1. Backslash like \n inside verifier must NOT be expanded by awk -v or unescaped
        d_bs = draft_dir / "CDR-backslash-verifier.md"
        d_bs.write_text('---\ntype: CDR\ntitle: "Backslash"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
        r_bs = _run_levelup(
            shell,
            ["--promote-local", str(d_bs), "--sub-system", "knowledge-plane",
             "--scope", "project", "--verifier", r"human:corp\nick"],
            cwd=repo, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": fixed_ts}),
        )
        assert r_bs.returncode == 0, f"{shell}: {r_bs.stderr}"
        promoted_bs = repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-backslash-verifier.md"
        raw_bs = promoted_bs.read_text(encoding="utf-8")
        promoted_bytes[shell] = promoted_bs.read_bytes()
        fm_bs = yaml.safe_load(raw_bs.split("---", 2)[1])
        assert fm_bs["verified"][0]["by"] == r"human:corp\nick"

        # 2. Double quote inside verifier must be escaped and round-trip via YAML
        d_q = draft_dir / "CDR-quote-verifier.md"
        d_q.write_text('---\ntype: CDR\ntitle: "Quote"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
        r_q = _run_levelup(
            shell,
            ["--promote-local", str(d_q), "--sub-system", "knowledge-plane",
             "--scope", "project", "--verifier", 'human:a"b'],
            cwd=repo, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": fixed_ts}),
        )
        assert r_q.returncode == 0, f"{shell}: {r_q.stderr}"
        fm_q = yaml.safe_load(
            (repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-quote-verifier.md")
            .read_text(encoding="utf-8").split("---", 2)[1]
        )
        assert fm_q["verified"][0]["by"] == 'human:a"b'

        # 3. Actual CR / LF in --verifier must be rejected BEFORE modifying files
        for label, bad_ver in [("lf", "human:ok\ninjected: true"), ("cr", "human:ok\rinjected: true")]:
            d_bad = draft_dir / f"CDR-bad-{label}.md"
            d_bad.write_text('---\ntype: CDR\ntitle: "Bad"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
            r_bad = _run_levelup(
                shell,
                ["--promote-local", str(d_bad), "--sub-system", "knowledge-plane",
                 "--scope", "project", "--verifier", bad_ver],
                cwd=repo, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": fixed_ts}),
            )
            assert r_bad.returncode != 0, f"{shell} accepted {label} in --verifier"
            assert "verifier" in r_bad.stderr.lower() or "newline" in r_bad.stderr.lower()
            assert d_bad.exists(), f"{shell} removed draft despite rejecting bad --verifier"
            assert not (repo / "docs/adlc/memory/cdr/knowledge-plane" / d_bad.name).exists()

        # 4. Actual LF / CR in ADLC_NOW_UTC must also be rejected BEFORE modifying files
        d_ts = draft_dir / "CDR-bad-ts.md"
        d_ts.write_text('---\ntype: CDR\ntitle: "Bad TS"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
        r_ts = _run_levelup(
            shell,
            ["--promote-local", str(d_ts), "--sub-system", "knowledge-plane",
             "--scope", "project", "--verifier", "human:lior"],
            cwd=repo, env=_clean_env(tmp_path, {"ADLC_NOW_UTC": "2026-12-21T12:00:00Z\ninjected: true"}),
        )
        assert r_ts.returncode != 0, f"{shell} accepted newline in ADLC_NOW_UTC"
        assert "adlc_now_utc" in r_ts.stderr.lower() or "newline" in r_ts.stderr.lower()
        assert d_ts.exists()
        assert not (repo / "docs/adlc/memory/cdr/knowledge-plane/CDR-bad-ts.md").exists()

    if "ps" in promoted_bytes:
        assert promoted_bytes["sh"] == promoted_bytes["ps"]


def test_promote_local_missing_flag_value_errors_cleanly(tmp_path):
    shells = ["sh"] + (["ps"] if shutil.which("pwsh") else [])
    (tmp_path / ".git").mkdir()
    draft = tmp_path / ".adlc/drafts/cdr/CDR-missing-flag-val.md"
    draft.parent.mkdir(parents=True)
    draft.write_text('---\ntype: CDR\ntitle: "Missing Val"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")

    cases = [
        ["--promote-local", str(draft), "--sub-system", "core", "--scope", "project", "--verifier"],
        ["--promote-local", str(draft), "--scope", "project", "--sub-system"],
        ["--promote-local", str(draft), "--sub-system", "core", "--scope"],
        ["--promote-local", "--sub-system", "core", "--scope", "project", "--draft"],
    ]

    for shell in shells:
        for args in cases:
            r = _run_levelup(shell, args, cwd=tmp_path, env=_clean_env(tmp_path))
            assert r.returncode == 2, f"{shell} {args}: expected rc=2, got {r.returncode}, stderr={r.stderr!r}"
            assert "requires a value" in r.stderr.lower(), f"{shell} {args}: expected explicit stderr, got {r.stderr!r}"
            assert draft.exists()


def test_promote_local_subsystems_yml_flow_maps(tmp_path):
    shells = ["sh"] + (["ps"] if shutil.which("pwsh") else [])

    for shell in shells:
        # 1. Block list of OKF v0.3 flow-map entries (name / slug / id)
        repo = tmp_path / f"flow_{shell}"
        (repo / ".git").mkdir(parents=True)
        (repo / "docs/adlc/memory").mkdir(parents=True)
        (repo / "docs/adlc/memory/subsystems.yml").write_text(
            'subsystems:\n'
            '  - { name: knowledge-plane, description: "KP, core" }\n'
            '  - { slug: "platform-ops", description: "Ops" }\n'
            '  - { id: runtime-core, description: "Runtime: v1" }\n',
            encoding="utf-8",
        )
        draft_dir = repo / ".adlc/drafts/cdr"
        draft_dir.mkdir(parents=True)

        for sub in ("knowledge-plane", "platform-ops", "runtime-core"):
            d = draft_dir / f"CDR-flow-{sub}.md"
            d.write_text(f'---\ntype: CDR\ntitle: "Flow {sub}"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
            r = _run_levelup(
                shell,
                ["--promote-local", str(d), "--sub-system", sub, "--scope", "project"],
                cwd=repo, env=_clean_env(tmp_path),
            )
            assert r.returncode == 0, f"{shell} rejected valid flow-map sub-system {sub}: {r.stderr}"
            assert (repo / f"docs/adlc/memory/cdr/{sub}/CDR-flow-{sub}.md").is_file()

        # Undeclared sub-system must still fail
        d_bad = draft_dir / "CDR-flow-bad.md"
        d_bad.write_text('---\ntype: CDR\ntitle: "Bad"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
        r_bad = _run_levelup(
            shell,
            ["--promote-local", str(d_bad), "--sub-system", "not-declared", "--scope", "project"],
            cwd=repo, env=_clean_env(tmp_path),
        )
        assert r_bad.returncode != 0
        assert "sub-system" in r_bad.stderr.lower()

        # 2. Inline flow list containing flow maps
        repo2 = tmp_path / f"inline_flow_{shell}"
        (repo2 / ".git").mkdir(parents=True)
        (repo2 / "docs/adlc/memory").mkdir(parents=True)
        (repo2 / "docs/adlc/memory/subsystems.yml").write_text(
            'subsystems: [ { name: knowledge-plane, description: "A, B" }, core ]\n',
            encoding="utf-8",
        )
        d2 = repo2 / ".adlc/drafts/cdr/CDR-inline-flow.md"
        d2.parent.mkdir(parents=True)
        d2.write_text('---\ntype: CDR\ntitle: "Inline Flow"\nstatus: proposed\n---\nBody.\n', encoding="utf-8")
        r2 = _run_levelup(
            shell,
            ["--promote-local", str(d2), "--sub-system", "knowledge-plane", "--scope", "project"],
            cwd=repo2, env=_clean_env(tmp_path),
        )
        assert r2.returncode == 0, f"{shell} rejected inline flow-map sub-system: {r2.stderr}"


def test_list_upstream_trailing_slash_and_dot_prefixed_ancestor_paths(tmp_path):
    # Repo sits inside a dot-prefixed ancestor directory (e.g., .adlc/worktrees/...)
    wt_repo = tmp_path / ".adlc/worktrees/wt-repo"
    (wt_repo / ".git").mkdir(parents=True)
    cdr_dir = wt_repo / "docs/adlc/memory/cdr"
    (cdr_dir / "knowledge-plane").mkdir(parents=True)
    (cdr_dir / "knowledge-plane/CDR-inside-worktree.md").write_text(
        '---\ntype: CDR\ntitle: "Inside Worktree"\nstatus: stable\n'
        'x-adlc-sub-system: knowledge-plane\nx-adlc-scope: org-candidate\n---\nBody.\n',
        encoding="utf-8",
    )
    # Truly hidden directory INSIDE cdr_dir must still be skipped
    (cdr_dir / ".hidden").mkdir(parents=True)
    (cdr_dir / ".hidden/CDR-hidden.md").write_text(
        '---\ntype: CDR\ntitle: "Hidden"\nstatus: stable\n'
        'x-adlc-sub-system: knowledge-plane\nx-adlc-scope: org-candidate\n---\nBody.\n',
        encoding="utf-8",
    )

    env_trailing_root = _clean_env(tmp_path, {"PROJECT_ROOT": f"{wt_repo}/"})

    # 1. Bash: direct calls with trailing slash, relative path, and trailing-slash PROJECT_ROOT
    for arg in (f"{cdr_dir}/", "docs/adlc/memory/cdr", "./docs/adlc/memory/cdr/"):
        r_sh = subprocess.run(
            ["bash", "-e", "-c", f'source "{HELPERS_SH}"; list_upstream_candidates "{arg}"'],
            cwd=wt_repo, env=env_trailing_root, capture_output=True, text=True,
        )
        assert r_sh.returncode == 0, r_sh.stderr
        items = json.loads(r_sh.stdout)
        assert [i["id"] for i in items] == ["CDR-inside-worktree"], f"bash arg={arg!r} got {items}"
        assert items[0]["path"] == "docs/adlc/memory/cdr/knowledge-plane/CDR-inside-worktree.md"

    # 2. Bash CLI --list-upstream inside dot-prefixed ancestor with trailing-slash PROJECT_ROOT
    r_cli_sh = _run_levelup("sh", ["--list-upstream"], cwd=wt_repo, env=env_trailing_root)
    assert r_cli_sh.returncode == 0, r_cli_sh.stderr
    assert [i["id"] for i in json.loads(r_cli_sh.stdout)] == ["CDR-inside-worktree"]

    # 3. PowerShell parity for all the same trailing-slash / relative / dot-prefixed cases
    if shutil.which("pwsh"):
        for arg in (f"{cdr_dir}/", "docs/adlc/memory/cdr", "./docs/adlc/memory/cdr/"):
            r_ps = subprocess.run(
                ["pwsh", "-NoProfile", "-Command", f'. "{HELPERS_PS1}"; Get-UpstreamCandidatesJson -CdrDir "{arg}"'],
                cwd=wt_repo, env=env_trailing_root, capture_output=True, text=True,
            )
            assert r_ps.returncode == 0, r_ps.stderr
            items = json.loads(r_ps.stdout)
            assert [i["id"] for i in items] == ["CDR-inside-worktree"], f"ps arg={arg!r} got {items}"
            assert items[0]["path"] == "docs/adlc/memory/cdr/knowledge-plane/CDR-inside-worktree.md"

        r_cli_ps = _run_levelup("ps", ["--list-upstream"], cwd=wt_repo, env=env_trailing_root)
        assert r_cli_ps.returncode == 0, r_cli_ps.stderr
        assert r_cli_ps.stdout == r_cli_sh.stdout
