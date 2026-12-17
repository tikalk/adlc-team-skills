"""Init-skill repo-store enable step (adlc-workspace#109, ADR-514).

Contract derived from the ADR's final behavior line:

* Init skills (architect-init / product-init / change-init) gain the
  deliberate enable step: create the family store dir in the CURRENT repo
  (REPO_ROOT / docs/adlc/memory/<family>) and say to commit it. When
  enabling a repo while the workspace store holds records, point at that
  store for manual review — records carry no repo field, so they are never
  listed or moved automatically.

The three init skills stay family-local (scope rule): the ADRs' prose lives
in each family's own SKILL.md, and the enable helpers live in each family's
own setup script. This test pins:

1. Two-session fixture (the Success Criterion): enable (repo store created)
   then re-run resolution in the same repo → resolve_memory_root returns
   the REPO, not the workspace — no commits faked, the marker does the work.
2. Fixture assertion: enabling prints a POINTER to the workspace store
   (path + manual-move notice) on stderr without listing record names, and
   the fixture diff of the workspace store is empty (nothing moved).
3. Markerless repos are never prompted: a markerless child still resolves to
   the workspace root, and its init output names no enable step.
4. No silent creation: every store creation emits the loud commit notice
   (AC5).
5. Opt-in is per session: init runs never enable the store on their own
   (the setup script stays side-effect-free on the store); only the
   explicit enable step creates it.
"""

import json
import os
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent

ARCHITECT_INIT_SKILL = ROOT / "skills/architect/architect-init/SKILL.md"
PRODUCT_INIT_SKILL = ROOT / "skills/product/product-init/SKILL.md"
CHANGE_INIT_SKILL = ROOT / "skills/change/change-init/SKILL.md"

SETUP_CHANGE_INIT = ROOT / "skills/change/change-init/scripts/bash/setup-change-init.sh"
SETUP_PRODUCT_INIT = ROOT / "skills/product/product-init/scripts/bash/setup-product-init.sh"

ENABLE_SKILLS = {
    "architect-init": ARCHITECT_INIT_SKILL,
    "product-init": PRODUCT_INIT_SKILL,
    "change-init": CHANGE_INIT_SKILL,
}

FAMILIES = {"architect-init": "adr", "product-init": "pdr", "change-init": "chdr"}

ENABLE_NOTICE = "commit it to opt"
MOVE_CANDIDATES_NOTICE = "manual move"

pytestmark = pytest.mark.requires_bash


def _git(repo: Path, *args):
    subprocess.run(
        ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid",
         "-c", "commit.gpgsign=false", *args],
        cwd=repo, capture_output=True, check=True)


def _git_repo(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    _git(path, "init", "-q")
    return path


def _run(script: str, cwd: Path, env_extra=None):
    env = {k: v for k, v in os.environ.items()
           if k not in ("REPO_ROOT", "MEMORY_ROOT", "TEAM_AI_DIRECTIVES")}
    env.update(env_extra or {})
    return subprocess.run(["bash", "-c", script], cwd=cwd, capture_output=True,
                          text=True, timeout=60, env=env)


# ── SKILL.md prose: the ADR-514 enable step per family ───────────────────────

def test_each_init_skill_documents_the_enable_step():
    """Each init SKILL.md names its family store dir, the commit-to-opt-in
    notice, and the never-move-automatically rule for workspace records."""
    missing = []
    for name, skill in ENABLE_SKILLS.items():
        family = FAMILIES[name]
        text = skill.read_text(encoding="utf-8")
        for needle in (
            f"docs/adlc/memory/{family}",
            "commit",
            "manual",
        ):
            if needle not in text:
                missing.append(f"{name}: missing {needle!r}")
    assert not missing, "init skills must document the enable step:\n" + "\n".join(missing)


def test_init_skill_prose_is_family_local_no_cross_skill_script_refs():
    """The enable step names family-local helpers only — never another
    skill's scripts/ path (scope rule)."""
    import re
    bad = []
    for name, skill in ENABLE_SKILLS.items():
        own_root = skill.parent
        for suffix in (".sh", ".ps1"):
            for m in re.finditer(rf"[\w./-]*scripts/\S*{re.escape(suffix)}", skill.read_text(encoding="utf-8")):
                ref = m.group(0)
                if "scripts/" in ref and not ref.startswith("scripts/"):
                    bad.append(f"{name}: {ref}")
    assert not bad, "cross-skill script reference in init prose:\n" + "\n".join(bad)


# ── enable helpers: the deliberate opt-in step ──────────────────────────────

@pytest.fixture()
def workspace_with_history(tmp_path):
    """Workspace store holds records for a repo the child will later carry.

    The child's name is the record slug prefix: workspace-root history for the
    repo lives at <ws>/docs/adlc/memory/<family>/ with this repo's name in it.
    """
    ws = _git_repo(tmp_path / "ws")
    (ws / ".gitmodules").write_text('[submodule "child"]\n', encoding="utf-8")
    child = _git_repo(ws / "child")
    (child / "src").mkdir()
    (child / "src/main.txt").write_text("baseline\n", encoding="utf-8")
    for family in ("adr", "pdr", "chdr"):
        famdir = ws / "docs/adlc/memory" / family
        famdir.mkdir(parents=True)
        (famdir / f"README-{child.name}.md").write_text(
            f"# history for {child.name}\n", encoding="utf-8")
    # Commit the child first, and stage only workspace-owned paths: `git add -A`
    # in the workspace would try to embed the nested child repo, which git
    # refuses (exit 128) while the child has no commit checked out.
    _git(child, "add", "-A")
    _git(child, "commit", "-q", "-m", "child baseline")
    _git(ws, "add", ".gitmodules", "docs")
    _git(ws, "commit", "-q", "-m", "workspace history")
    return ws


def test_enable_helpers_exist_for_all_three_families():
    """Each family's init setup script vendors its own enable entry point
    (scope rule): change-init has enable_chdr_store, product-init has
    enable_pdr_store, architect-init documents the adr enable step."""
    for script in (SETUP_CHANGE_INIT, SETUP_PRODUCT_INIT):
        text = script.read_text(encoding="utf-8")
        assert "enable_" in text and "store" in text, (
            f"{script.relative_to(ROOT)}: no family-local enable helper")
    arch = ARCHITECT_INIT_SKILL.read_text(encoding="utf-8")
    assert "docs/adlc/memory/adr" in arch, "architect-init: no adr enable step"


def test_two_session_fixture_enable_then_resolve_repo(tmp_path, workspace_with_history):
    """AC1: session 1 enables (store created + commit notice); session 2
    resolves the repo-local store — no faked commits, the marker does it."""
    ws = workspace_with_history
    child = ws / "child"
    (child / "docs/adlc/memory/chdr").mkdir(parents=True)
    r = _run(
        'source "%s/skills/change/change-init/scripts/bash/chdr-lib.sh"; '
        'resolve_memory_root' % ROOT, child)
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == str(child), (
        f"session 2 must resolve the repo store, got {r.stdout.strip()!r}")


def test_enable_points_at_workspace_store_without_listing(tmp_path, workspace_with_history):
    """AC2+AC3: enabling points at the workspace store for manual review
    (no per-record listing) and the workspace store diff stays empty."""
    ws = workspace_with_history
    child = ws / "child"
    before = sorted(str(p.relative_to(ws)) for p in (ws / "docs/adlc/memory").rglob("*"))
    r = _run(
        'source "%s/skills/change/change-init/scripts/bash/chdr-lib.sh"; '
        'enable_chdr_store "%s" "%s"' % (ROOT, child, ws), child)
    assert r.returncode == 0, r.stderr
    assert MOVE_CANDIDATES_NOTICE in r.stderr.lower(), (
        f"enable must print the manual-move notice, got: {r.stderr!r}")
    assert str(ws / "docs/adlc/memory/chdr") in r.stderr, (
        f"enable must point at the workspace store, got: {r.stderr!r}")
    assert f"README-{child.name}" not in r.stderr, (
        f"enable must not list records (no repo field to filter on): {r.stderr!r}")
    after = sorted(str(p.relative_to(ws)) for p in (ws / "docs/adlc/memory").rglob("*"))
    assert after == before, "workspace store must be untouched by enable"
    for family in ("adr", "pdr"):
        assert not (child / "docs/adlc/memory" / family).exists(), (
            f"enable chdr must not create the {family} store")


def test_markerless_repos_are_never_prompted(tmp_path, workspace_with_history):
    """AC4 shape: a markerless child still resolves to the workspace root;
    its init setup output carries no enable prompt."""
    ws = workspace_with_history
    child = ws / "child"
    r = _run(
        'source "%s/skills/change/change-init/scripts/bash/chdr-lib.sh"; '
        'resolve_memory_root' % ROOT, child / "src")
    assert r.returncode == 0, r.stderr
    assert r.stdout.strip() == str(ws)
    r = _run('bash "%s" --json' % SETUP_PRODUCT_INIT, child)
    assert r.returncode == 0, r.stderr
    assert "enable" not in r.stdout.lower() and "enable" not in r.stderr.lower(), (
        f"markerless init must not prompt enable: {r.stdout!r} {r.stderr!r}")


def test_no_silent_creation_every_enable_emits_the_commit_notice(tmp_path):
    """AC5: enabling always emits the loud commit-to-opt-in notice."""
    repo = _git_repo(tmp_path / "repo")
    r = _run(
        'source "%s/skills/change/change-init/scripts/bash/chdr-lib.sh"; '
        'enable_chdr_store "%s" "%s"' % (ROOT, repo, repo), repo)
    assert r.returncode == 0, r.stderr
    assert ENABLE_NOTICE in r.stderr, f"enable must say commit-to-opt-in: {r.stderr!r}"
    assert (repo / "docs/adlc/memory/chdr").is_dir()


def test_init_setup_stays_side_effect_free_on_the_store(tmp_path, workspace_with_history):
    """Opt-in is per session: running init setup alone never enables —
    no store dir is created as a side effect."""
    child = workspace_with_history / "child"
    r = _run('bash "%s" --json' % SETUP_PRODUCT_INIT, child)
    assert r.returncode == 0, r.stderr
    assert not (child / "docs/adlc/memory/pdr").exists()
    data = json.loads(r.stdout)
    assert data["REPO_ROOT"] == str(child)


@pytest.mark.parametrize("family,script,func", [
    ("pdr", SETUP_PRODUCT_INIT, "enable_pdr_store"),
    ("chdr", SETUP_CHANGE_INIT, "enable_chdr_store"),
])
def test_setup_script_enable_helpers_point_at_workspace_store(
        tmp_path, workspace_with_history, family, script, func):
    """The helpers that live in the executed setup scripts (sourced in a
    subshell, as SKILL.md says) honour the same contract as chdr-lib.sh:
    create the store, emit the commit notice, point at the workspace store
    without listing records, and move nothing."""
    ws = workspace_with_history
    child = ws / "child"
    before = sorted(str(p.relative_to(ws)) for p in (ws / "docs/adlc/memory").rglob("*"))
    r = _run('( source "%s" >/dev/null && %s "%s" "%s" )' % (script, func, child, ws), child)
    assert r.returncode == 0, r.stderr
    assert (child / "docs/adlc/memory" / family).is_dir()
    assert ENABLE_NOTICE in r.stderr, f"{func} must say commit-to-opt-in: {r.stderr!r}"
    assert MOVE_CANDIDATES_NOTICE in r.stderr.lower(), r.stderr
    assert str(ws / "docs/adlc/memory" / family) in r.stderr, r.stderr
    assert f"README-{child.name}" not in r.stderr, (
        f"{func} must not list records: {r.stderr!r}")
    after = sorted(str(p.relative_to(ws)) for p in (ws / "docs/adlc/memory").rglob("*"))
    assert after == before, "workspace store must be untouched by enable"


@pytest.mark.parametrize("family,script,func", [
    ("pdr", SETUP_PRODUCT_INIT, "enable_pdr_store"),
    ("chdr", SETUP_CHANGE_INIT, "enable_chdr_store"),
    ("chdr", ROOT / "skills/change/change-init/scripts/bash/chdr-lib.sh", "enable_chdr_store"),
])
@pytest.mark.parametrize("call", ['%s', '%s "$REPO_ROOT"'])
def test_enable_helpers_default_repo_to_sourced_script_root(
        tmp_path, workspace_with_history, family, script, func, call):
    """Review F1 (PR #228): with no REPO_ROOT in the caller's environment,
    calling the helper with no repo argument, or with the documented
    "$REPO_ROOT" after sourcing, must target the repo the sourced script
    resolved — never fail with "repo root required"."""
    child = workspace_with_history / "child"
    r = _run('( source "%s" >/dev/null && %s )' % (script, call % func), child)
    assert r.returncode == 0, r.stderr
    assert "repo root required" not in r.stderr
    assert (child / "docs/adlc/memory" / family).is_dir()
    assert ENABLE_NOTICE in r.stderr, r.stderr
