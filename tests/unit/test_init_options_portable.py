"""team_ai_directives in .adlc/init-options.json must be safe to commit (adlc-workspace#262, adlc-team-skills#76).

Contract pinned here:
- --wire stores a project-relative path in the TRACKED init-options.json when the
  directives folder is inside the project, so a clone on another machine finds it.
- --wire for a folder outside the project writes the absolute path only to the
  UNTRACKED .adlc/init-options.local.json; the tracked file gets no machine path.
- Every reader resolves: env var > init-options.local.json > init-options.json >
  <root>/team-ai-directives. A relative value is relative to the project root; an
  absolute value (existing projects) is used as is.
- bash and PowerShell behave the same (PowerShell cases run only where pwsh exists).
"""

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SKILLS = ROOT / "skills"
HELPERS_SH = SKILLS / "team/team-setup/scripts/bash/team-helpers.sh"
HELPERS_PS1 = SKILLS / "team/team-setup/scripts/powershell/team-helpers.ps1"
BOOT_SH = SKILLS / "team/team-boot/scripts/bash/boot.sh"
BOOT_PS1 = SKILLS / "team/team-boot/scripts/powershell/boot.ps1"
LEVELUP_SH = SKILLS / "team/team-levelup/scripts/bash/helpers.sh"
PWSH = shutil.which("pwsh")

# Readers that print JSON with a TEAM_AI_DIRECTIVES key: (bash script, powershell twin).
JSON_READERS = [
    ("evals/evals-%s/scripts/bash/setup-evals-%s.sh" % (n, n),
     "evals/evals-%s/scripts/powershell/setup-evals-%s.ps1" % (n, n))
    for n in ("analyze", "clarify", "implement", "init", "specify", "validate")
] + [
    ("change/change-%s/scripts/bash/setup-change-%s.sh" % (n, n),
     "change/change-%s/scripts/powershell/setup-change-%s.ps1" % (n, n))
    for n in ("init", "specify")
] + [
    ("team/team-constitution/scripts/bash/setup-team-constitution.sh",
     "team/team-constitution/scripts/powershell/setup-team-constitution.ps1"),
    ("team/team-repair/scripts/bash/setup-team.sh",
     "team/team-repair/scripts/powershell/setup-team.ps1"),
    ("team/team-skills/scripts/bash/setup-team.sh",
     "team/team-skills/scripts/powershell/setup-team.ps1"),
]
JSON_IDS = [Path(b).stem for b, _ in JSON_READERS]


def _make_directives(d: Path) -> Path:
    for sub in ("rules", "personas", "examples"):
        (d / "context_modules" / sub).mkdir(parents=True, exist_ok=True)
    (d / "context_modules" / "constitution.md").write_text("# Constitution\n")
    (d / "CDR.md").write_text("# CDR\n")
    (d / ".skills.json").write_text(json.dumps({"version": "2.0.0", "default": []}))
    return d


def _project(base: Path, name="proj", tracked=None, local=None) -> Path:
    p = base / name
    (p / ".adlc").mkdir(parents=True)
    subprocess.run(["git", "init", "-q"], cwd=p, check=True)
    (p / ".gitignore").write_text(".adlc/*\n!.adlc/init-options.json\n")
    if tracked is not None:
        (p / ".adlc" / "init-options.json").write_text(json.dumps(tracked))
    if local is not None:
        (p / ".adlc" / "init-options.local.json").write_text(json.dumps(local))
    return p


def _wire(project: Path, directives: Path):
    return subprocess.run(
        ["bash", str(HELPERS_SH), "--wire", str(directives)],
        cwd=project, env={"PATH": "/usr/bin:/bin:/opt/homebrew/bin", "PROJECT_ROOT": str(project)},
        capture_output=True, text=True,
    )


def _env(project: Path, extra=None):
    e = {"PATH": "/usr/bin:/bin:/opt/homebrew/bin", "PROJECT_ROOT": str(project)}
    e.update(extra or {})
    return e


def _td_json(script: Path, project: Path, extra_env=None, ps=False):
    ps_flags = ["-Json"] if script.name == "setup-team.ps1" else []  # the others always print JSON
    cmd = [PWSH, "-NoProfile", "-File", str(script), *ps_flags] if ps else ["bash", str(script), "--json"]
    r = subprocess.run(cmd, cwd=project, env=_env(project, extra_env), capture_output=True, text=True)
    assert r.returncode == 0, f"{script.name}: stdout={r.stdout} stderr={r.stderr}"
    return json.loads(r.stdout)["TEAM_AI_DIRECTIVES"]


def _same(a, b):
    return Path(a).resolve() == Path(b).resolve()


# ── writer ──────────────────────────────────────────────────────────────


@pytest.mark.requires_bash
def test_wire_inside_project_stores_relative_path(tmp_path):
    project = _project(tmp_path, tracked={"agent": "opencode"})
    d = _make_directives(project / "team-ai-directives")
    r = _wire(project, d)
    assert r.returncode == 0, r.stderr
    cfg = json.loads((project / ".adlc/init-options.json").read_text())
    assert cfg["team_ai_directives"] == "team-ai-directives"
    assert cfg["agent"] == "opencode"
    assert str(tmp_path) not in (project / ".adlc/init-options.json").read_text()
    assert not (project / ".adlc/init-options.local.json").exists()
    assert "WIRED team_ai_directives=team-ai-directives" in r.stdout


@pytest.mark.requires_bash
def test_wire_outside_project_keeps_machine_path_out_of_tracked_file(tmp_path):
    project = _project(tmp_path, tracked={"agent": "opencode"})
    d = _make_directives(tmp_path / "elsewhere" / "tad")
    r = _wire(project, d)
    assert r.returncode == 0, r.stderr
    tracked = (project / ".adlc/init-options.json").read_text()
    assert str(tmp_path) not in tracked and "team_ai_directives" not in tracked
    local = json.loads((project / ".adlc/init-options.local.json").read_text())
    assert _same(local["team_ai_directives"], d)
    # the local file is not something git would commit
    st = subprocess.run(["git", "status", "--porcelain", "--ignored"], cwd=project, capture_output=True, text=True).stdout
    assert "!! .adlc/init-options.local.json" in st
    assert "WARN" not in r.stderr


# ── "machine A wires, machine B pulls" ──────────────────────────────────


@pytest.mark.requires_bash
def test_config_committed_on_machine_a_boots_on_machine_b(tmp_path):
    a = _project(tmp_path / "machineA", tracked={"agent": "opencode"})
    _make_directives(a / "team-ai-directives")
    assert _wire(a, a / "team-ai-directives").returncode == 0

    # machine B: a clone has the tracked files only (no .adlc/init-options.local.json)
    b = tmp_path / "machineB" / "checkout"
    shutil.copytree(a, b, ignore=shutil.ignore_patterns(".git", "init-options.local.json"))
    shutil.rmtree(tmp_path / "machineA")

    r = subprocess.run(["bash", str(BOOT_SH)], cwd=b, env=_env(b), capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    assert f"Path: {b}/team-ai-directives" in r.stdout
    assert "path not found" not in r.stdout


# ── readers ─────────────────────────────────────────────────────────────


@pytest.mark.requires_bash
@pytest.mark.parametrize("bash_rel,_ps", JSON_READERS, ids=JSON_IDS)
def test_reader_resolves_relative_value_against_project_root(bash_rel, _ps, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "team-ai-directives"})
    assert _same(_td_json(SKILLS / bash_rel, project), project / "team-ai-directives")


@pytest.mark.requires_bash
@pytest.mark.parametrize("bash_rel,_ps", JSON_READERS, ids=JSON_IDS)
def test_reader_keeps_existing_absolute_value(bash_rel, _ps, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "/legacy/abs/tad"})
    assert _td_json(SKILLS / bash_rel, project) == "/legacy/abs/tad"


@pytest.mark.requires_bash
@pytest.mark.parametrize("bash_rel,_ps", JSON_READERS, ids=JSON_IDS)
def test_reader_prefers_local_file_over_tracked(bash_rel, _ps, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "tracked-dir"},
                       local={"team_ai_directives": "/local/abs/tad"})
    assert _td_json(SKILLS / bash_rel, project) == "/local/abs/tad"


@pytest.mark.requires_bash
@pytest.mark.parametrize("bash_rel,_ps", JSON_READERS, ids=JSON_IDS)
def test_reader_env_var_still_overrides_both_files(bash_rel, _ps, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "tracked-dir"},
                       local={"team_ai_directives": "/local/abs/tad"})
    assert _td_json(SKILLS / bash_rel, project, {"TEAM_AI_DIRECTIVES": "/env/tad"}) == "/env/tad"


@pytest.mark.requires_bash
@pytest.mark.parametrize("bash_rel,_ps", JSON_READERS, ids=JSON_IDS)
def test_reader_falls_back_to_default_when_unset(bash_rel, _ps, tmp_path):
    project = _project(tmp_path, tracked={"agent": "opencode"}, local={})
    assert _same(_td_json(SKILLS / bash_rel, project), project / "team-ai-directives")


@pytest.mark.requires_bash
def test_boot_keeps_absolute_and_null_values(tmp_path):
    d = _make_directives(tmp_path / "abs-tad")
    project = _project(tmp_path, tracked={"team_ai_directives": str(d)})
    r = subprocess.run(["bash", str(BOOT_SH)], cwd=project, env=_env(project), capture_output=True, text=True)
    assert f"Path: {d}" in r.stdout
    (project / ".adlc/init-options.json").write_text('{"team_ai_directives": null}')
    r = subprocess.run(["bash", str(BOOT_SH)], cwd=project, env=_env(project), capture_output=True, text=True)
    assert r.returncode == 0 and r.stdout.strip() == ""  # opt-out marker: silent


# ── PowerShell twins (run only where pwsh is installed) ─────────────────

needs_pwsh = pytest.mark.skipif(PWSH is None, reason="pwsh not installed")


@needs_pwsh
@pytest.mark.parametrize("_bash,ps_rel", JSON_READERS, ids=JSON_IDS)
def test_powershell_reader_matches_bash(_bash, ps_rel, tmp_path):
    ps = SKILLS / ps_rel
    project = _project(tmp_path, tracked={"team_ai_directives": "./team-ai-directives"})
    assert _same(_td_json(ps, project, ps=True), project / "team-ai-directives")
    (project / ".adlc/init-options.json").write_text(json.dumps({"team_ai_directives": "/legacy/abs/tad"}))
    assert _td_json(ps, project, ps=True) == "/legacy/abs/tad"
    (project / ".adlc/init-options.local.json").write_text(json.dumps({"team_ai_directives": "/local/tad"}))
    assert _td_json(ps, project, ps=True) == "/local/tad"
    assert _td_json(ps, project, {"TEAM_AI_DIRECTIVES": "/env/tad"}, ps=True) == "/env/tad"


def _wire_ps(project: Path, directives: Path):
    return subprocess.run([PWSH, "-NoProfile", "-File", str(HELPERS_PS1), "-Wire", str(directives)],
                          cwd=project, env=_env(project), capture_output=True, text=True)


@needs_pwsh
def test_powershell_wire_inside_and_outside(tmp_path):
    project = _project(tmp_path, tracked={"agent": "opencode"})
    inside = _make_directives(project / "team-ai-directives")
    r = _wire_ps(project, inside)
    assert r.returncode == 0, r.stderr
    assert json.loads((project / ".adlc/init-options.json").read_text())["team_ai_directives"] == "team-ai-directives"

    outside = _make_directives(tmp_path / "elsewhere" / "tad")
    project2 = _project(tmp_path, name="proj2", tracked={"agent": "opencode"})
    r = _wire_ps(project2, outside)
    assert r.returncode == 0, r.stderr
    assert "team_ai_directives" not in (project2 / ".adlc/init-options.json").read_text()
    local = json.loads((project2 / ".adlc/init-options.local.json").read_text())
    assert _same(local["team_ai_directives"], outside)


@needs_pwsh
def test_powershell_boot_resolves_relative_from_project_root(tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "team-ai-directives"})
    _make_directives(project / "team-ai-directives")
    r = subprocess.run([PWSH, "-NoProfile", "-File", str(BOOT_PS1)], cwd=project, env=_env(project),
                       capture_output=True, text=True)
    path = [ln for ln in r.stdout.splitlines() if ln.startswith("Path: ")][0][len("Path: "):]
    assert _same(path, project / "team-ai-directives")


# ── team-init, team-levelup, team-helpers (both twins) ──────────────────

LEVELUP_PS1 = SKILLS / "team/team-levelup/scripts/powershell/helpers.ps1"
INIT_SH = SKILLS / "team/team-init/scripts/bash/team-init.sh"
INIT_PS1 = SKILLS / "team/team-init/scripts/powershell/team-init.ps1"

TWINS = [
    pytest.param("bash", marks=pytest.mark.requires_bash),
    pytest.param("pwsh", marks=needs_pwsh),
]


def _lines_td(cmd, project, extra_env=None):
    r = subprocess.run(cmd, cwd=project, env=_env(project, extra_env), capture_output=True, text=True)
    assert r.returncode == 0, f"stdout={r.stdout} stderr={r.stderr}"
    return [ln for ln in r.stdout.splitlines() if ln.startswith("TEAM_AI_DIRECTIVES=")][0].split("=", 1)[1]


def _script(twin, sh, ps1):
    return ["bash", str(sh)] if twin == "bash" else [PWSH, "-NoProfile", "-File", str(ps1)]


@pytest.mark.parametrize("twin", TWINS)
def test_team_init_resolves_relative_then_local(twin, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "tad"})
    for d in (project / "tad", tmp_path / "local-tad"):
        d.mkdir()
        git = ["git", "-C", str(d), "-c", "user.name=t", "-c", "user.email=t@example.com"]
        subprocess.run([*git, "init", "-q"], check=True)
        subprocess.run([*git, "commit", "-q", "--allow-empty", "-m", "i"], check=True)
        subprocess.run([*git, "branch", "adlc"], check=True)  # exists, so team-init creates nothing
    cmd = _script(twin, INIT_SH, INIT_PS1)
    assert _same(_lines_td(cmd, project), project / "tad")
    (project / ".adlc/init-options.local.json").write_text(
        json.dumps({"team_ai_directives": str(tmp_path / "local-tad")}))
    assert _same(_lines_td(cmd, project), tmp_path / "local-tad")


@pytest.mark.parametrize("twin", TWINS)
def test_levelup_resolves_relative_then_local(twin, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "tad"})

    def td():
        r = subprocess.run([*_script(twin, LEVELUP_SH, LEVELUP_PS1), "--json"], cwd=project,
                           env=_env(project), capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
        return json.loads(r.stdout)["TEAM_AI_DIRECTIVES"]

    if twin == "bash":  # the bash helper is a sourced library
        def td():
            return _lines_td(["bash", "-c", f"source '{LEVELUP_SH}'; resolve_team_levelup_paths"], project)

    assert _same(td(), project / "tad")
    (project / ".adlc/init-options.local.json").write_text(json.dumps({"team_ai_directives": "/loc/tad"}))
    assert td() == "/loc/tad"


@pytest.mark.parametrize("twin", TWINS)
@pytest.mark.parametrize("case", ["outside", "absolute-inside", "unset", "relative", "personal-override"])
def test_agents_md_never_gets_a_machine_path(twin, case, tmp_path):
    tracked = {"team_ai_directives": "tad"} if case in ("relative", "personal-override") else {}
    project = _project(tmp_path, tracked=tracked)
    outside = str(tmp_path / "elsewhere" / "tad")
    value = {"outside": outside, "personal-override": outside, "absolute-inside": str(project.resolve() / "tad")}
    if case in value:
        (project / ".adlc/init-options.local.json").write_text(json.dumps({"team_ai_directives": value[case]}))
    inject = ["--inject-agents"] if twin == "bash" else ["-InjectAgents"]
    r = subprocess.run([*_script(twin, HELPERS_SH, HELPERS_PS1), *inject, str(project)], cwd=project,
                       env=_env(project), capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    agents = (project / "AGENTS.md").read_text()
    assert str(tmp_path) not in agents and str(tmp_path.resolve()) not in agents
    expected = {"outside": "repository outside this project", "absolute-inside": "repository at `tad`",
                "unset": "repository at `team-ai-directives`", "relative": "repository at `tad`",
                "personal-override": "repository at `tad`"}
    assert expected[case] in agents


@pytest.mark.parametrize("twin", TWINS)
def test_helpers_resolve_order(twin, tmp_path):
    project = _project(tmp_path, tracked={"team_ai_directives": "tad"})
    cmd = _script(twin, HELPERS_SH, HELPERS_PS1)
    assert _same(_lines_td(cmd, project), project / "tad")
    assert _lines_td(cmd, project, {"TEAM_AI_DIRECTIVES": "/env/tad"}) == "/env/tad"


@pytest.mark.parametrize("twin", TWINS)
def test_boot_order_env_local_tracked(twin, tmp_path):
    env_dir = _make_directives(tmp_path / "env-tad")
    local_dir = _make_directives(tmp_path / "local-tad")
    project = _project(tmp_path, tracked={"team_ai_directives": "nope"},
                       local={"team_ai_directives": str(local_dir)})
    cmd = _script(twin, BOOT_SH, BOOT_PS1)

    def path(extra=None):
        r = subprocess.run(cmd, cwd=project, env=_env(project, extra), capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
        return [ln for ln in r.stdout.splitlines() if ln.startswith("Path: ")][0][len("Path: "):]

    assert _same(path(), local_dir)
    assert _same(path({"TEAM_AI_DIRECTIVES": str(env_dir)}), env_dir)


# ── edge cases: fresh checkouts, symlinks, leftovers, corrupt files ──


def _wire_twin(twin, project, directives):
    return _wire(project, directives) if twin == "bash" else _wire_ps(project, directives)


def _boot(twin, project, extra_env=None):
    r = subprocess.run(_script(twin, BOOT_SH, BOOT_PS1), cwd=project, env=_env(project, extra_env),
                       capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return r.stdout


def _cfg(project, name="init-options.json"):
    return json.loads((project / ".adlc" / name).read_text())


@pytest.mark.parametrize("twin", TWINS)
def test_clone_of_outside_wired_project_is_told_to_run_setup(twin, tmp_path):
    a = _project(tmp_path, tracked={"agent": "opencode"})
    assert _wire_twin(twin, a, _make_directives(tmp_path / "elsewhere" / "tad")).returncode == 0
    b = tmp_path / "clone"
    shutil.copytree(a, b, ignore=shutil.ignore_patterns(".git", "init-options.local.json"))
    assert "not configured on this checkout" in _boot(twin, b)
    (b / ".adlc/init-options.json").write_text('{"team_ai_directives": null}')
    assert _boot(twin, b).strip() == ""  # opt-out stays silent


@pytest.mark.parametrize("twin", TWINS)
def test_env_var_overrides_without_any_init_options_file(twin, tmp_path):
    d = _make_directives(tmp_path / "env-tad")
    project = _project(tmp_path)
    assert f"Path: {d}" in _boot(twin, project, {"TEAM_AI_DIRECTIVES": str(d)})


@pytest.mark.parametrize("twin", TWINS)
def test_boot_survives_corrupt_local_file(twin, tmp_path):
    d = _make_directives(tmp_path / "tad")
    project = _project(tmp_path, tracked={"team_ai_directives": str(d)})
    (project / ".adlc/init-options.local.json").write_text("{bad")
    assert f"Path: {d}" in _boot(twin, project)


@pytest.mark.parametrize("twin", TWINS)
def test_wire_through_symlinked_project_path_stays_relative(twin, tmp_path):
    real = _project(tmp_path / "real")
    _make_directives(real / "tad")
    link = tmp_path / "link"
    link.symlink_to(tmp_path / "real", target_is_directory=True)
    assert _wire_twin(twin, link / "proj", link / "proj" / "tad").returncode == 0
    assert _cfg(real)["team_ai_directives"] == "tad"


@pytest.mark.parametrize("twin", TWINS)
def test_wire_symlink_pointing_outside_counts_as_outside(twin, tmp_path):
    d = _make_directives(tmp_path / "elsewhere" / "tad")
    project = _project(tmp_path)
    (project / "tad").symlink_to(d, target_is_directory=True)
    assert _wire_twin(twin, project, project / "tad").returncode == 0
    assert "team_ai_directives" not in _cfg(project)
    assert _same(_cfg(project, "init-options.local.json")["team_ai_directives"], d)


@pytest.mark.parametrize("twin", TWINS)
def test_rewire_cleans_up_the_other_file(twin, tmp_path):
    outside = _make_directives(tmp_path / "elsewhere" / "tad")
    legacy = _project(tmp_path, name="legacy", tracked={"team_ai_directives": "/Users/alice/old", "agent": "x"})
    assert _wire_twin(twin, legacy, outside).returncode == 0
    assert _cfg(legacy) == {"agent": "x"}  # the old machine path is gone

    shared = _project(tmp_path, name="shared", tracked={"team_ai_directives": "tad"})
    assert _wire_twin(twin, shared, outside).returncode == 0
    assert _cfg(shared)["team_ai_directives"] == "tad"  # portable team value stays

    _make_directives(shared / "tad")
    local = shared / ".adlc/init-options.local.json"
    local.write_text(json.dumps({**_cfg(shared, local.name), "x": 1}))
    assert _wire_twin(twin, shared, shared / "tad").returncode == 0
    assert _cfg(shared, local.name) == {"x": 1}  # stale override gone, other keys stay


@pytest.mark.parametrize("twin", TWINS)
def test_wire_project_root_itself_stores_dot(twin, tmp_path):
    project = _project(tmp_path)
    _make_directives(project)
    assert _wire_twin(twin, project, project).returncode == 0
    assert _cfg(project)["team_ai_directives"] == "."


@pytest.mark.parametrize("twin", TWINS)
def test_wire_outside_refuses_corrupt_tracked_file_without_writing_local(twin, tmp_path):
    project = _project(tmp_path)
    (project / ".adlc/init-options.json").write_text("{bad json")
    r = _wire_twin(twin, project, _make_directives(tmp_path / "elsewhere" / "tad"))
    assert r.returncode != 0
    assert not (project / ".adlc/init-options.local.json").exists()


@pytest.mark.parametrize("twin", TWINS)
def test_wire_outside_warns_when_local_file_is_not_ignored(twin, tmp_path):
    project = _project(tmp_path)
    (project / ".gitignore").unlink()
    r = _wire_twin(twin, project, _make_directives(tmp_path / "elsewhere" / "tad"))
    assert r.returncode == 0, r.stderr
    assert _cfg(project) == {}
    assert "not git-ignored" in r.stdout + r.stderr
