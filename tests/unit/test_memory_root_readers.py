"""The read-only ``memory-root`` script behind the factory and team readers.

factory-init, factory-mission, factory-review, factory-learn run the
``factory-runbook`` copy; team-repair and team-discover run their own. The
walk-up itself is covered per copy in ``test_resolve_memory_root.py``; this
file pins what each skill gets back: records found in a standalone clone, the
same records as before in a markerless workspace, and an honest empty line.
"""

import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SKILLS = ROOT / "skills"

# skill -> the skill whose scripts/ it runs
READERS = {
    "factory/factory-init": "factory/factory-runbook",
    "factory/factory-mission": "factory/factory-runbook",
    "factory/factory-review": "factory/factory-runbook",
    "factory/factory-learn": "factory/factory-runbook",
    "team/team-repair": "team/team-repair",
    "team/team-discover": "team/team-discover",
}
OWNERS = sorted(set(READERS.values()))
EMPTY = "0 records — no store found"
CHDR_LIB_PS = SKILLS / "change/change-clarify/scripts/powershell/chdr-lib.ps1"


def _script(owner: str, shell: str = "bash") -> Path:
    ext = {"bash": "sh", "powershell": "ps1"}[shell]
    return SKILLS / owner / "scripts" / shell / f"memory-root.{ext}"


def _read(owner: str, cwd: Path, shell: str = "bash") -> str:
    argv = ["bash"] if shell == "bash" else ["pwsh", "-NoProfile", "-File"]
    env = {k: v for k, v in os.environ.items() if k != "MEMORY_ROOT"}
    r = subprocess.run([*argv, str(_script(owner, shell))], cwd=cwd, env=env,
                       capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    return r.stdout


def _git(cwd: Path, *args: str):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t", *args],
                   cwd=cwd, capture_output=True, check=True)


def _write(path: Path, text: str = "x\n"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def _records(root: Path, mem: str = "docs/adlc/memory"):
    _write(root / mem / "adr/control-plane/ADR-one.md")
    _write(root / mem / "adr/adr.md")
    _write(root / mem / "pdr/PDR-one.md")
    _write(root / mem / "chdr/ChDR-one.md")


def _tree(root: Path):
    return sorted(str(p.relative_to(root)) for p in root.rglob("*") if ".git" not in p.parts)


@pytest.fixture()
def clone(tmp_path):
    """A repo that carries its records, cloned on its own."""
    origin = tmp_path / "origin"
    origin.mkdir()
    _git(origin, "init", "-q")
    _records(origin)
    _write(origin / "src/app.txt")
    _git(origin, "add", "-A")
    _git(origin, "commit", "-qm", "records")
    _git(tmp_path, "clone", "-q", str(origin), "clone")
    return tmp_path / "clone"


@pytest.fixture()
def workspace(tmp_path):
    """Workspace with the records at its root and a markerless child repo."""
    ws = tmp_path / "ws"
    _write(ws / ".gitmodules")
    _write(ws / ".adlc/init-options.json", "{}\n")
    _records(ws)
    _git(ws, "init", "-q")
    (ws / "child/src").mkdir(parents=True)
    _git(ws / "child", "init", "-q")
    return ws


@pytest.mark.parametrize("skill,owner", READERS.items())
def test_skill_names_the_script_it_runs(skill, owner):
    text = (SKILLS / skill / "SKILL.md").read_text(encoding="utf-8")
    assert "scripts/bash/memory-root.sh" in text
    assert "scripts/powershell/memory-root.ps1" in text
    if owner != skill:
        assert f"{owner.split('/')[1]}/scripts/bash/memory-root.sh" in text
    assert _script(owner).is_file() and _script(owner, "powershell").is_file()


def test_factory_init_change_skip_counts_only_the_projects_own_index():
    text = (SKILLS / "factory/factory-init/SKILL.md").read_text(encoding="utf-8")
    row = next(line for line in text.splitlines() if line.startswith("| change |"))
    assert "| change | under the project folder, `docs/adlc/memory/chdr/chdr.md`" in row
    assert "Only those paths under that folder count" in text
    assert "without going above the git top folder" in text


@pytest.mark.parametrize("skill,owner", READERS.items())
def test_standalone_clone_reads_its_own_records(clone, skill, owner):
    mem = clone / "docs/adlc/memory"
    before = _tree(clone)
    assert _read(owner, clone / "src") == (
        f"memory_root={clone}\n"
        f"adr: {mem}/adr (1 record files)\n"
        f"pdr: {mem}/pdr (1 record files)\n"
        f"chdr: {mem}/chdr (1 record files)\n")
    assert _tree(clone) == before


@pytest.mark.parametrize("skill,owner", READERS.items())
@pytest.mark.parametrize("cwd", [".", "child", "child/src"])
def test_markerless_workspace_reads_the_same_records_as_before(workspace, skill, owner, cwd):
    # before: the skills read {REPO_ROOT}/docs/adlc/memory, where REPO_ROOT is
    # the nearest .adlc/ ancestor — here the workspace root from every cwd
    repo_root = next(d for d in [(workspace / cwd).resolve(), *(workspace / cwd).resolve().parents]
                     if (d / ".adlc").is_dir())
    before = sorted((repo_root / "docs/adlc/memory").rglob("*.md"))
    out = _read(owner, workspace / cwd).splitlines()
    after = sorted(p for line in out[1:]
                   for p in Path(line.split(": ", 1)[1].rsplit(" (", 1)[0]).rglob("*.md"))
    assert after == before


@pytest.mark.parametrize("owner", OWNERS)
def test_no_store_is_reported_and_nothing_is_created(tmp_path, owner):
    _git(tmp_path, "init", "-q")
    _write(tmp_path / ".adlc/memory/evals/goldset.md")  # not a decision record
    before = _tree(tmp_path)
    assert _read(owner, tmp_path) == f"memory_root={tmp_path}\n{EMPTY}\n"
    assert _tree(tmp_path) == before


@pytest.mark.parametrize("owner", OWNERS)
def test_legacy_layout_and_index_file(tmp_path, owner):
    _git(tmp_path, "init", "-q")
    _write(tmp_path / ".adlc/memory/adr/ADR-old.md")
    _write(tmp_path / ".adlc/memory/pdr.md")
    mem = tmp_path / ".adlc/memory"
    assert _read(owner, tmp_path).splitlines()[1:] == [
        f"adr: {mem}/adr (1 record files)",
        f"pdr: {mem}/pdr.md (index file)",
    ]


@pytest.mark.parametrize("owner", OWNERS)
def test_no_path_hides_another(tmp_path, owner):
    _git(tmp_path, "init", "-q")
    mem, old = tmp_path / "docs/adlc/memory", tmp_path / ".adlc/memory"
    (mem / "adr").mkdir(parents=True)       # empty canonical folder
    _write(old / "adr/ADR-old.md")
    _write(mem / "chdr/ChDR-one.md")
    _write(mem / "chdr.md")                 # sibling index next to the folder
    assert _read(owner, tmp_path).splitlines()[1:] == [
        f"adr: {mem}/adr (0 record files)",
        f"adr: {old}/adr (1 record files)",
        f"chdr: {mem}/chdr (1 record files)",
        f"chdr: {mem}/chdr.md (index file)",
    ]


@pytest.mark.parametrize("shell", ["bash", "powershell"])
def test_script_copies_are_identical(shell):
    assert len({_script(o, shell).read_bytes() for o in OWNERS}) == 1


def test_powershell_resolver_matches_the_change_family():
    def body(path, name):
        lines = path.read_text(encoding="utf-8").split("\n")
        start = lines.index(f"function {name} {{")
        return lines[start:lines.index("}", start) + 1]

    for name in ("Test-MemoryRootMarker", "Test-WorkspaceRootAbove", "Resolve-MemoryRoot"):
        assert body(_script(OWNERS[0], "powershell"), name) == body(CHDR_LIB_PS, name)


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_powershell_prints_what_bash_prints(clone, workspace, tmp_path):
    empty = tmp_path / "empty"
    empty.mkdir()
    _git(empty, "init", "-q")
    _write(empty / "docs/adlc/memory/pdr.md")
    _write(empty / ".adlc/memory/pdr/PDR-old.md")
    for cwd in (clone / "src", workspace / "child/src", empty):
        assert _read(OWNERS[0], cwd, "powershell") == _read(OWNERS[0], cwd)
