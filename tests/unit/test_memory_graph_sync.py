"""Unit tests for memory-graph-sync.{sh,ps1} — Layer 4 record-side scanner + overlay compiler."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-graph-sync.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-graph-sync.ps1"


def _setup_repo(tmp_path: Path) -> Path:
    repo = tmp_path / "repo"
    (repo / ".git").mkdir(parents=True)
    (repo / "docs/memory/adr/knowledge-plane").mkdir(parents=True)
    (repo / "docs/memory/adr/knowledge-plane/ADR-gateway.md").write_text(
        "---\n"
        "type: ADR\n"
        "status: accepted\n"
        "x-adlc-sub-system: knowledge-plane\n"
        "repos:\n"
        "  - repo\n"
        "paths:\n"
        "  - 'src/gateway/**'\n"
        "  - 'docs/runbooks/gateway.md'\n"
        "---\n"
        "# ADR gateway\n\n"
        "The `src/gateway/server.py` entrypoint uses `GatewayHandler`.\n"
        "See [[ADR-other]].\n"
    )
    (repo / "docs/memory/adr/knowledge-plane/ADR-old.md").write_text(
        "---\n"
        "type: ADR\n"
        "status: superseded\n"
        "superseded-by: ADR-gateway\n"
        "---\n"
        "# ADR old\n\n`src/gateway/legacy.py`\n"
    )
    return repo


def test_scan_records_contract(tmp_path):
    repo = _setup_repo(tmp_path)
    r = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    assert data["okf_version"] == "0.3"
    assert data["repo"] == "repo"
    recs = {rec["id"]: rec for rec in data["records"]}
    assert set(recs) == {"ADR-gateway"}
    rec = recs["ADR-gateway"]
    assert rec["family"] == "adr"
    assert rec["sub_system"] == "knowledge-plane"
    assert rec["status"] == "accepted"
    assert rec["repos"] == ["repo"]
    assert rec["paths"] == ["src/gateway/**", "docs/runbooks/gateway.md"]
    assert rec["symbols"] == ["src/gateway/server.py", "GatewayHandler", "ADR-other"]


def test_scan_records_workspace_wide(tmp_path):
    repo = tmp_path / "ws"
    (repo / ".git").mkdir(parents=True)
    (repo / "docs/memory/pdr/platform").mkdir(parents=True)
    (repo / "docs/memory/pdr/platform/PDR-wide.md").write_text(
        "---\ntype: PDR\nstatus: accepted\nrepos: []\n---\n# Wide\n`anywhere/file.ts`\n"
    )
    r = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert r.returncode == 0, r.stderr
    data = json.loads(r.stdout)
    recs = {rec["id"]: rec for rec in data["records"]}
    assert recs["PDR-wide"]["repos"] == []
    assert recs["PDR-wide"]["family"] == "pdr"


def test_scan_records_deterministic(tmp_path):
    repo = _setup_repo(tmp_path)
    outs = []
    for _ in range(2):
        r = subprocess.run(
            ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
            capture_output=True,
            text=True,
            timeout=30,
        )
        outs.append(r.stdout)
    assert outs[0] == outs[1]


def test_scan_records_ps1_parity(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True,
        text=True,
        timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "scan-records", "--repo", str(repo)],
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert json.loads(r_ps.stdout) == json.loads(r_sh.stdout)
