"""Layer 5 Task 1 — x-adlc-policy clause compiler in memory-index.

Contract 3 (frozen): `docs/adlc/memory/policies/memory-guard.yml` is compiled ONLY
by memory-index from `x-adlc-policy` frontmatter clauses on OKF records.
Deterministic: same inputs -> byte-identical output. Judgment-heavy prose
clauses are skipped with a compile note, never compiled.
"""

import hashlib
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/bash/memory-index.sh"
PS_SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/powershell/memory-index.ps1"
BUNDLE_REL = Path("docs/adlc/memory/policies/memory-guard.yml")

POLICY_CARRIER = (
    "---\n"
    'type: ADR\n'
    'id: ADR-policy-carrier\n'
    'title: "Policy Carrier"\n'
    'status: accepted\n'
    'x-adlc-sub-system: core\n'
    'x-adlc-policy:\n'
    '  - id: deny-env-writes\n'
    '    match: { path_glob: "**/*.env", tool: "write|edit" }\n'
    '    action: deny\n'
    '    reason: "Secret files never pass through the agent loop"\n'
    '  - id: allow-doctor-commands\n'
    '    match: { command_glob: "*memory-doctor*", tool: bash }\n'
    '    action: allow\n'
    '  - when: "the model judges the change risky"\n'
    '    action: warn\n'
    '    reason: "Judgment-heavy prose is never mechanical"\n'
    "---\n"
    "Body\n"
)


def _write_store(tmp_path: Path) -> Path:
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "adr/core/ADR-policy-carrier.md").write_text(POLICY_CARRIER)
    return mem


def _run_bash(mem: Path, *extra: str) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem), *extra],
        capture_output=True,
        text=True,
    )


def test_policy_bundle_compiles_two_clauses_and_skips_prose(tmp_path):
    mem = _write_store(tmp_path)
    r = _run_bash(mem, "--family", "all")
    assert r.returncode == 0, r.stderr

    bundle = tmp_path / BUNDLE_REL
    assert bundle.is_file(), "compiled policy bundle missing"
    text = bundle.read_text()

    assert "version: 1" in text
    # Exactly the two mechanical clauses, sorted by id (allow < deny).
    ids = [line.split("id: ", 1)[1].strip() for line in text.splitlines() if "- id: " in line]
    assert ids == ["allow-doctor-commands", "deny-env-writes"]
    assert "action: deny" in text and "action: allow" in text
    # Source record attribution present.
    assert "record: adr/ADR-policy-carrier.md" in text
    # Prose clause skipped with a deterministic compile note.
    note_lines = [l for l in text.splitlines() if l.startswith("#") and "skipped" in l]
    assert note_lines, "compile note for skipped judgment-heavy clause missing"
    assert any("ADR-policy-carrier" in l for l in note_lines)
    # Prose never leaks into compiled clauses.
    assert "the model judges the change risky" not in text.split("clauses:", 1)[1]
    # `mode` never appears in the compiled bundle (Contract 3: mode lives in .hooks.json).
    assert "mode:" not in text


def test_policy_bundle_deterministic_sha256_across_runs(tmp_path):
    mem = _write_store(tmp_path)
    bundle = tmp_path / BUNDLE_REL
    r1 = _run_bash(mem, "--family", "all")
    assert r1.returncode == 0, r1.stderr
    sha1 = hashlib.sha256(bundle.read_bytes()).hexdigest()
    r2 = _run_bash(mem, "--family", "all")
    assert r2.returncode == 0, r2.stderr
    sha2 = hashlib.sha256(bundle.read_bytes()).hexdigest()
    assert sha1 == sha2, "compiled bundle is not byte-deterministic"
    r3 = _run_bash(mem, "--family", "all", "--check")
    assert r3.returncode == 0, "check mode must pass right after compile"


def test_policy_bundle_excludes_archived_records_and_empty_store(tmp_path):
    mem = tmp_path / "docs/adlc/memory"
    (mem / "adr/core").mkdir(parents=True)
    (mem / "adr/core/ADR-dead-policy.md").write_text(
        "---\n"
        'id: ADR-dead-policy\n'
        'title: "Dead policy"\n'
        "status: superseded\n"
        'superseded_by: "/adr/core/ADR-policy-carrier.md"\n'
        "x-adlc-policy:\n"
        "  - id: deny-should-not-compile\n"
        '    match: { path_glob: "**/*" }\n'
        "    action: deny\n"
        "---\n"
        "Body\n"
    )
    r = _run_bash(mem, "--family", "all")
    assert r.returncode == 0, r.stderr
    bundle = tmp_path / BUNDLE_REL
    assert bundle.is_file()
    text = bundle.read_text()
    assert "deny-should-not-compile" not in text

    # Empty store: bundle compiles with zero clauses, still deterministic.
    mem2 = tmp_path / "docs2/memory"
    (mem2 / "adr/core").mkdir(parents=True)
    (mem2 / "adr/core/ADR-plain.md").write_text("---\nid: ADR-plain\nstatus: accepted\n---\n")
    r2 = subprocess.run(
        ["bash", str(SCRIPT), "--root", str(mem2), "--family", "all"],
        capture_output=True,
        text=True,
    )
    assert r2.returncode == 0, r2.stderr
    bundle2 = tmp_path / "docs2/memory/policies/memory-guard.yml"
    assert bundle2.is_file()
    assert "clauses: []" in bundle2.read_text()


def test_policy_bundle_block_style_match_and_record_override(tmp_path):
    mem = tmp_path / "docs/adlc/memory"
    (mem / "pdr/scope").mkdir(parents=True)
    (mem / "pdr/scope/PDR-guard.md").write_text(
        "---\n"
        'id: PDR-guard\n'
        'title: "Guard rules"\n'
        "status: stable\n"
        "x-adlc-policy:\n"
        "  - id: deny-wiki-writes\n"
        "    match:\n"
        '      path_glob: "docs/adlc/memory/graph/wiki/**"\n'
        "      tool: write\n"
        "    action: deny\n"
        '    reason: "Compiled artifacts are machine-only"\n'
        '    record: PDR-other-source\n'
        "---\n"
        "Body\n"
    )
    r = _run_bash(mem, "--family", "all")
    assert r.returncode == 0, r.stderr
    text = (tmp_path / BUNDLE_REL).read_text()
    assert "- id: deny-wiki-writes" in text
    assert 'path_glob: "docs/adlc/memory/graph/wiki/**"' in text
    assert "record: PDR-other-source" in text


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_policy_bundle_powershell_parity(tmp_path):
    mem_sh = tmp_path / "sh/docs/adlc/memory"
    mem_ps = tmp_path / "ps/docs/adlc/memory"
    for mem in (mem_sh, mem_ps):
        (mem / "adr/core").mkdir(parents=True)
        (mem / "adr/core/ADR-policy-carrier.md").write_text(POLICY_CARRIER)

    r_sh = _run_bash(mem_sh, "--family", "all")
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(PS_SCRIPT), "--root", str(mem_ps), "--family", "all"],
        capture_output=True,
        text=True,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    sh_bytes = (mem_sh / "policies/memory-guard.yml").read_bytes()
    ps_bytes = (mem_ps / "policies/memory-guard.yml").read_bytes()
    assert sh_bytes == ps_bytes, "PowerShell parity: compiled bundles differ"
