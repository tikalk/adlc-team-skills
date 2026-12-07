"""check-gitignore twin contract (workspace skill R7 helper).

Pins: both twins exist under scripts/bash/ + scripts/powershell/, read the
canonical allowlist from their sibling paths file, and document the same
four failure modes + --tracked/-Tracked extension point for repo-specific
tracked exceptions."""

from pathlib import Path

WORKSPACE_SCRIPTS = Path(__file__).parent.parent.parent / "skills/team/workspace/scripts"


def test_check_gitignore_twins_exist():
    for sub in ("bash/check-gitignore.sh", "powershell/check-gitignore.ps1"):
        assert (WORKSPACE_SCRIPTS / sub).exists(), f"missing twin: {sub}"


def test_check_gitignore_shared_contract():
    # Both scripts document the same four failure modes so a platform switch
    # cannot silently weaken the check.
    for path in (
        WORKSPACE_SCRIPTS / "bash/check-gitignore.sh",
        WORKSPACE_SCRIPTS / "powershell/check-gitignore.ps1",
    ):
        body = path.read_text(encoding="utf-8")
        assert "1. a rule" in body and "2. new machine" in body
        assert "3. a tracked" in body and "4. a tracked" in body
        assert "ADLC_TRACKED_EXCEPTIONS" in body, f"{path.name}: missing tracked-exceptions extension point"


def test_check_gitignore_verbatim_rule_source():
    # Both twins source the canonical allowlist from their sibling paths file.
    bash = (WORKSPACE_SCRIPTS / "bash/check-gitignore.sh").read_text(encoding="utf-8")
    ps = (WORKSPACE_SCRIPTS / "powershell/check-gitignore.ps1").read_text(encoding="utf-8")
    assert "paths.sh" in bash and "GITIGNORE_RULES_ALLOWLIST" in bash
    assert "paths.ps1" in ps and "GITIGNORE_RULES_ALLOWLIST" in ps


def test_check_gitignore_twin_parity():
    # The ps twin must stay a faithful port of the sh twin: same runtime
    # probes, same core tracked exceptions, same success line.
    bash = (WORKSPACE_SCRIPTS / "bash/check-gitignore.sh").read_text(encoding="utf-8")
    ps = (WORKSPACE_SCRIPTS / "powershell/check-gitignore.ps1").read_text(encoding="utf-8")
    probes = [
        ".adlc/workflows/runs/new-run/state.json",
        ".adlc/worktrees/x/file",
        ".adlc/evals/results/r.json",
    ]
    core = [
        ".adlc/init-options.json",
        ".adlc/issues-provider.yml",
        ".adlc/architect/state.json",
    ]
    for token in probes + core + ["R7 gitignore allowlist: OK"]:
        assert token in bash, f"bash twin missing: {token}"
        assert token in ps, f"powershell twin missing: {token}"
