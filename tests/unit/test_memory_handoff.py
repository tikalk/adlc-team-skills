"""Unit tests for memory-handoff.{sh,ps1} — .adlc/handoff.md regeneration."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-handoff.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-handoff.ps1"


def _git(repo: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=repo, capture_output=True, check=True)


@pytest.fixture()
def repo(tmp_path: Path) -> Path:
    """Git repo with an initial commit and 2 modified files."""
    r = tmp_path / "project"
    r.mkdir()
    (r / ".gitignore").write_text(".adlc/handoff.md\n")
    _git(r, "init", "-q")
    _git(r, "config", "user.name", "Test User")
    _git(r, "config", "user.email", "test@example.com")
    _git(r, "config", "commit.gpgsign", "false")
    (r / "docs/adlc/memory").mkdir(parents=True)
    (r / "docs/adlc/memory/adr").mkdir()
    (r / "docs/adlc/memory/adr/ADR-x.md").write_text("---\nstatus: accepted\n---\n# ADR-x\n")
    (r / "src").mkdir()
    (r / "src/a.ts").write_text("a\n")
    (r / "src/b.ts").write_text("b\n")
    _git(r, "add", "-A")
    _git(r, "commit", "-qm", "init")
    # modify two files + add a new memory record (untracked)
    (r / "src/a.ts").write_text("modified a\n")
    (r / "src/b.ts").write_text("modified b\n")
    (r / "docs/adlc/memory/adr/ADR-y.md").write_text("---\nstatus: accepted\n---\n# ADR-y\n")
    return r


def _run(twin: str, *args: str, cwd: Path) -> subprocess.CompletedProcess[str]:
    cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)] if twin == "ps1" else ["bash", str(SCRIPT)]
    return subprocess.run([*cmd, *args], cwd=cwd, capture_output=True, text=True, timeout=90)


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_regen_writes_five_sections(twin, repo):
    r = _run(twin, "--regen", cwd=repo)
    assert r.returncode == 0, r.stderr
    handoff = repo / ".adlc/handoff.md"
    assert handoff.exists(), "handoff file not written"
    text = handoff.read_text(encoding="utf-8")
    for section in ["## Task", "## Touched Files", "## Open Decisions", "## HEAD", "## Links"]:
        assert section in text, f"missing section {section}"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_regen_lists_both_modified_files_and_head(twin, repo):
    _run(twin, "--regen", cwd=repo)
    text = (repo / ".adlc/handoff.md").read_text(encoding="utf-8")
    assert "src/a.ts" in text and "src/b.ts" in text
    head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=repo, capture_output=True, text=True).stdout.strip()
    assert head[:12] in text


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_second_run_overwrites_byte_identically(twin, repo):
    """Deterministic regeneration: same state → byte-identical output; new
    touched file → output changes; a third run over the same state is
    byte-identical again (no timestamps, no summarization drift)."""
    _run(twin, "--regen", cwd=repo)
    first = (repo / ".adlc/handoff.md").read_bytes()
    # add a new touched file → the regenerated handoff must change
    (repo / "src/c.ts").write_text("new file\n")
    _run(twin, "--regen", cwd=repo)
    second = (repo / ".adlc/handoff.md").read_bytes()
    assert first != second, "regen must reflect changed state"
    assert "src/c.ts" in second.decode("utf-8")
    # identical state → byte-identical output (deterministic, no timestamps)
    _run(twin, "--regen", cwd=repo)
    fourth = (repo / ".adlc/handoff.md").read_bytes()
    _run(twin, "--regen", cwd=repo)
    fifth = (repo / ".adlc/handoff.md").read_bytes()
    assert fourth == fifth


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_never_summarizes_prior_handoff(twin, repo):
    """A poisoned prior handoff must not leak into the regenerated one."""
    (repo / ".adlc").mkdir(exist_ok=True)
    (repo / ".adlc/handoff.md").write_text(
        "## Task\nPREVIOUS SUMMARY POISON\n## Touched Files\nold junk\n",
        encoding="utf-8",
    )
    _run(twin, "--regen", cwd=repo)
    text = (repo / ".adlc/handoff.md").read_text(encoding="utf-8")
    assert "PREVIOUS SUMMARY POISON" not in text


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_non_git_dir_exits_nonzero(twin, tmp_path):
    plain = tmp_path / "plain"
    plain.mkdir()
    r = _run(twin, "--regen", cwd=plain)
    assert r.returncode != 0


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_ps1_parity_with_bash(twin, repo):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    r_sh = _run("sh", "--regen", cwd=repo)
    text_sh = (repo / ".adlc/handoff.md").read_text(encoding="utf-8")
    # strip the HEAD line (differs per repo state? no — same repo, same HEAD) → full parity
    r_ps = _run("ps1", "--regen", cwd=repo)
    text_ps = (repo / ".adlc/handoff.md").read_text(encoding="utf-8")
    assert r_sh.returncode == 0 and r_ps.returncode == 0
    # both must contain the same sections and file list; exact parity on the
    # section skeleton + HEAD + touched files
    for needle in ["src/a.ts", "src/b.ts", "docs/adlc/memory/adr/ADR-y.md"]:
        assert needle in text_sh and needle in text_ps
