"""Unit tests for memory-graph-sync.{sh,ps1} — Layer 4 record-side scanner + overlay compiler."""

from __future__ import annotations

import json
import os
import re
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
    (repo / "docs/adlc/memory/adr/knowledge-plane").mkdir(parents=True)
    (repo / "docs/adlc/memory/adr/knowledge-plane/ADR-gateway.md").write_text(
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
    (repo / "docs/adlc/memory/adr/knowledge-plane/ADR-old.md").write_text(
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
    (repo / "docs/adlc/memory/pdr/platform").mkdir(parents=True)
    (repo / "docs/adlc/memory/pdr/platform/PDR-wide.md").write_text(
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


def _fixture_graph(tmp_path: Path) -> Path:
    g = tmp_path / "graph.json"
    g.write_text(json.dumps({
        "directed": False,
        "multigraph": False,
        "graph": {},
        "nodes": [
            {"id": "n_server", "label": "server", "community": 3,
             "community_name": "gateway", "source_file": "src/gateway/server.py"},
            {"id": "n_handler", "label": "GatewayHandler", "community": 3,
             "community_name": "gateway", "source_file": "src/gateway/server.py"},
            {"id": "n_other", "label": "Unrelated", "community": 9,
             "community_name": "other", "source_file": "elsewhere/x.py"},
        ],
        "edges": [],
    }))
    return g


def _fixture_records(tmp_path: Path, repo: str = "repo") -> Path:
    r = tmp_path / "records.json"
    r.write_text(json.dumps({
        "okf_version": "0.3",
        "repo": repo,
        "records": [
            {"id": "ADR-gateway", "family": "adr", "sub_system": "knowledge-plane",
             "status": "accepted", "repos": [repo],
             "paths": ["src/gateway/**"], "symbols": ["GatewayHandler"]},
        ],
    }))
    return r


def test_compile_overlay_attaches_nodes_and_communities(tmp_path):
    repo = _setup_repo(tmp_path)
    g = _fixture_graph(tmp_path)
    r = _fixture_records(tmp_path)
    out = tmp_path / "out.json"
    res = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out)],
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode == 0, res.stderr
    data = json.loads(out.read_text())
    assert data["okf_version"] == "0.3"
    assert data["repo"] == "repo"
    rec = data["records"][0]
    assert rec["node_ids"] == ["n_server", "n_handler"]
    assert {"id": 3, "label": "gateway", "node_ids": ["n_server", "n_handler"]} in data["communities"]
    assert data["communities"][0]["id"] == 3


def test_compile_overlay_malformed_graph_fails_loud(tmp_path):
    repo = _setup_repo(tmp_path)
    g = tmp_path / "bad.json"
    g.write_text('{"nodes": [ {"id": "x"')  # truncated
    r = _fixture_records(tmp_path)
    out = tmp_path / "out.json"
    res = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out)],
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode != 0
    assert not out.exists()


def test_compile_overlay_byte_determinism(tmp_path):
    _setup_repo(tmp_path)
    g = _fixture_graph(tmp_path)
    r = _fixture_records(tmp_path)
    hashes = []
    for i in range(2):
        out = tmp_path / f"out{i}.json"
        res = subprocess.run(
            ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
             "--repo", "repo", "--out", str(out)],
            capture_output=True, text=True, timeout=30,
        )
        assert res.returncode == 0, res.stderr
        hashes.append(out.read_bytes().hex())
    assert hashes[0] == hashes[1]


def test_compile_overlay_ps1_parity(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    _setup_repo(tmp_path)
    g = _fixture_graph(tmp_path)
    r = _fixture_records(tmp_path)
    out_sh = tmp_path / "out_sh.json"
    out_ps = tmp_path / "out_ps.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_sh)],
        capture_output=True, text=True, timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_ps)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert out_sh.read_bytes() == out_ps.read_bytes()


def test_sync_end_to_end_uses_pregenerated_graph(tmp_path):
    repo = _setup_repo(tmp_path)
    # Pre-generated graph.json at the graphify cache location (no graphify binary needed)
    cache = repo / ".adlc/graphify-cache"
    cache.mkdir(parents=True)
    (cache / "graph.json").write_text(json.dumps({
        "nodes": [
            {"id": "n_server", "label": "server", "community": 1,
             "community_name": "gw", "source_file": "src/gateway/server.py"},
            {"id": "n_remote", "label": "Remote", "community": 2,
             "community_name": "cli", "source_file": "src/cli/remote.py"},
        ],
        "edges": [],
    }))
    out = repo / "docs/adlc/memory/graph/memory-graph.json"
    env = dict(os.environ, MG_NO_GRAPHIFY="1")
    res = subprocess.run(
        ["bash", str(SCRIPT), "--repo", str(repo)], env=env,
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode == 0, res.stderr
    assert out.exists()
    data = json.loads(out.read_text())
    assert data["repo"] == "repo"
    rec = {r["id"]: r for r in data["records"]}["ADR-gateway"]
    assert rec["node_ids"] == ["n_server"]
    assert data["communities"]


def test_sync_never_mutates_graph_json(tmp_path):
    repo = _setup_repo(tmp_path)
    cache = repo / ".adlc/graphify-cache"
    cache.mkdir(parents=True)
    raw = '{"nodes": [{"id": "n1", "label": "N1", "community": 0, "community_name": "c", "source_file": "src/gateway/server.py"}], "edges": []}'
    (cache / "graph.json").write_text(raw)
    env = dict(os.environ, MG_NO_GRAPHIFY="1")
    subprocess.run(
        ["bash", str(SCRIPT), "--repo", str(repo)], env=env,
        capture_output=True, text=True, timeout=30,
    )
    assert (cache / "graph.json").read_text() == raw


def test_gitignore_covers_graphify_cache():
    # The repo-level .gitignore must cover both neutral and legacy graph caches.
    gi = (ROOT / ".gitignore").read_text()
    assert ".adlc/code-graph/" in gi
    assert ".adlc/graphify-cache/" in gi
    # and must NOT ignore the committed overlay output
    assert "memory-graph.json" not in gi


def test_sync_graph_file_provider_neutral_and_ps1_parity(tmp_path):
    repo = _setup_repo(tmp_path)
    ext_graph = tmp_path / "custom-scip-export.json"
    raw = json.dumps({
        "nodes": [
            {"id": "sym_gw", "label": "GatewayHandler", "community": 7,
             "community_name": "gw", "source_file": "src/gateway/server.py"},
        ],
    })
    ext_graph.write_text(raw)
    out = repo / "docs/adlc/memory/graph/memory-graph.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--repo", str(repo), "--graph-file", str(ext_graph)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert ext_graph.read_text() == raw
    out_sh = out.read_bytes()
    data = json.loads(out_sh.decode())
    assert data["records"][0]["node_ids"] == ["sym_gw"]
    assert data["communities"] == [{"id": 7, "label": "gw", "node_ids": ["sym_gw"]}]

    if shutil.which("pwsh") is not None:
        out.unlink()
        r_ps = subprocess.run(
            ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1),
             "--repo", str(repo), "--graph-file", str(ext_graph)],
            capture_output=True, text=True, timeout=60,
        )
        assert r_ps.returncode == 0, r_ps.stderr
        assert out.read_bytes() == out_sh


def test_sync_primary_code_graph_cache_wins_over_legacy(tmp_path):
    repo = _setup_repo(tmp_path)
    primary = repo / ".adlc/code-graph"
    legacy = repo / ".adlc/graphify-cache"
    primary.mkdir(parents=True)
    legacy.mkdir(parents=True)
    (primary / "graph.json").write_text(json.dumps({
        "nodes": [{"id": "n_primary", "label": "GatewayHandler", "community": 1,
                   "community_name": "p", "source_file": "src/gateway/server.py"}],
    }))
    (legacy / "graph.json").write_text(json.dumps({
        "nodes": [{"id": "n_legacy", "label": "GatewayHandler", "community": 2,
                   "community_name": "l", "source_file": "src/gateway/server.py"}],
    }))
    r = subprocess.run(
        ["bash", str(SCRIPT), "--repo", str(repo), "--provider", "none"],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 0, r.stderr
    data = json.loads((repo / "docs/adlc/memory/graph/memory-graph.json").read_text())
    assert data["records"][0]["node_ids"] == ["n_primary"]


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_invalid_provider_exits_2(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    cmd = (["bash", str(SCRIPT)] if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)])
    r = subprocess.run(
        cmd + ["--repo", str(repo), "--provider", "unknown-tool"],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 2
    assert "invalid --provider" in r.stderr


@pytest.mark.parametrize("twin", ["sh", "ps1"])
@pytest.mark.parametrize("flag", ["--graph-file", "--provider"])
def test_sync_missing_flag_value_exits_2(tmp_path, twin, flag):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    cmd = (["bash", str(SCRIPT)] if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)])
    r = subprocess.run(
        cmd + ["--repo", str(repo), flag],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 2


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_env_graph_file_skips_graphify_on_path(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    marker = tmp_path / "graphify-called"
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    fake = fake_bin / "graphify"
    fake.write_text(f"#!/usr/bin/env bash\ntouch '{marker}'\nexit 0\n")
    fake.chmod(0o755)
    ext = tmp_path / "ext.json"
    ext.write_text('{"nodes": []}')
    env = dict(os.environ, PATH=f"{fake_bin}:{os.environ['PATH']}", ADLC_CODE_GRAPH_FILE=str(ext))
    cmd = (["bash", str(SCRIPT)] if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)])
    r = subprocess.run(cmd + ["--repo", str(repo)], env=env, capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    assert not marker.exists()


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_sync_depth_does_not_overwrite_primary_from_legacy_cache(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    fake = fake_bin / "graphify"
    fake.write_text("#!/usr/bin/env bash\nexit 0\n")
    fake.chmod(0o755)
    primary = repo / ".adlc/code-graph"
    legacy = repo / ".adlc/graphify-cache"
    primary.mkdir(parents=True)
    legacy.mkdir(parents=True)
    (primary / "graph.json").write_text('{"nodes": [{"id": "n_primary", "label": "GatewayHandler", "community": 1, "source_file": "src/gateway/server.py"}]}')
    (legacy / "graph.json").write_text('{"nodes": [{"id": "n_legacy", "label": "GatewayHandler", "community": 2, "source_file": "src/gateway/server.py"}]}')
    env = dict(os.environ, PATH=f"{fake_bin}:{os.environ['PATH']}")
    cmd = (["bash", str(SCRIPT)] if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)])
    r = subprocess.run(cmd + ["--repo", str(repo), "--provider", "auto"], env=env, capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    assert "n_primary" in (primary / "graph.json").read_text()


def test_sync_ps1_parity_end_to_end(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    repo = _setup_repo(tmp_path)
    cache = repo / ".adlc/graphify-cache"
    cache.mkdir(parents=True)
    (cache / "graph.json").write_text(json.dumps({
        "nodes": [
            {"id": "n_server", "label": "server", "community": 1,
             "community_name": "gw", "source_file": "src/gateway/server.py"},
        ],
        "edges": [],
    }))
    env = dict(os.environ, MG_NO_GRAPHIFY="1")
    r_sh = subprocess.run(["bash", str(SCRIPT), "--repo", str(repo)],
                          capture_output=True, text=True, timeout=30, env=env)
    out_sh = (repo / "docs/adlc/memory/graph/memory-graph.json").read_bytes()
    (repo / "docs/adlc/memory/graph/memory-graph.json").unlink()
    r_ps = subprocess.run(["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--repo", str(repo)],
                          capture_output=True, text=True, timeout=60, env=env)
    out_ps = (repo / "docs/adlc/memory/graph/memory-graph.json").read_bytes()
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert out_sh == out_ps


def test_scan_records_unmasks_escaped_backtick_inside_span(tmp_path):
    """Escaped backticks (\\`) inside a backticked span must not leak raw U+0001 into JSON."""
    repo = _setup_repo(tmp_path)
    adr = repo / "docs/adlc/memory/adr/ADR-escaped.md"
    adr.write_text(
        "---\nid: ADR-escaped\nstatus: accepted\n---\n"
        "Use `Invoke the \\`factory-runbook\\` skill` here.\n"
    )
    res = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode == 0, res.stderr
    data = json.loads(res.stdout)
    rec = {r["id"]: r for r in data["records"]}["ADR-escaped"]
    assert "Invoke the `factory-runbook` skill" in rec["symbols"]
    assert "\x01" not in res.stdout


def test_sync_propagates_scan_records_jq_failure(tmp_path):
    """mg_sync_repo invokes mg_scan_records with `|| rc=$?`; jq errors must propagate."""
    repo = _setup_repo(tmp_path)
    bad = repo / "docs/adlc/memory/adr/ADR-ctrl.md"
    bad.write_bytes(
        b"---\nid: ADR-ctrl\nstatus: accepted\n---\n"
        b"Bad `sym\x07bol` here.\n"
    )
    graph = _fixture_graph(tmp_path)
    out = repo / "docs/adlc/memory/graph/memory-graph.json"
    res = subprocess.run(
        ["bash", str(SCRIPT), "--repo", str(repo), "--graph-file", str(graph)],
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode != 0
    assert "parse error" in res.stderr
    assert not out.exists()


def test_compile_overlay_by_id_guards_non_string_and_empty_id():
    """index_by jq helper (used for $by_label/$by_id/$by_sf) skips null, non-string, and empty keys."""
    text = SCRIPT.read_text()
    match = re.search(
        r"^[ \t]*# mg-jq-index-by:start\n(.*?)^[ \t]*# mg-jq-index-by:end\s*$",
        text,
        flags=re.MULTILINE | re.DOTALL,
    )
    assert match is not None, "missing mg-jq-index-by marker block in memory-graph-sync.sh"
    helper = match.group(1)
    for field, var in (("label", "by_label"), ("id", "by_id"), ("source_file", "by_sf")):
        assert re.search(rf"index_by\(\s*\.{field}\s*\)\s*\)\s*as\s+\${var}\b", text), var
    nodes = json.dumps([
        {"id": None, "__i": 0},
        {"id": 123, "__i": 1},
        {"id": "", "__i": 2},
        {"id": "n_ok", "__i": 3},
        {"__i": 4},
    ])
    res = subprocess.run(
        ["jq", "-c", f"{helper}\nindex_by(.id)"],
        input=nodes, capture_output=True, text=True, timeout=15,
    )
    assert res.returncode == 0, res.stderr
    assert json.loads(res.stdout) == {"n_ok": [3]}


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_scan_records_escaped_backtick_ps1_parity(tmp_path):
    """Bash and PowerShell scan-records must unmask escaped backticks identically."""
    repo = _setup_repo(tmp_path)
    adr = repo / "docs/adlc/memory/adr/ADR-escaped.md"
    adr.write_text(
        "---\nid: ADR-escaped\nstatus: accepted\n---\n"
        "Use `Invoke the \\`factory-runbook\\` skill` here.\n"
    )
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert "\x01" not in r_sh.stdout
    assert "\x01" not in r_ps.stdout
    sh_data = json.loads(r_sh.stdout)
    ps_data = json.loads(r_ps.stdout)
    sh_rec = {r["id"]: r for r in sh_data["records"]}["ADR-escaped"]
    ps_rec = {r["id"]: r for r in ps_data["records"]}["ADR-escaped"]
    assert sh_rec["symbols"] == ["Invoke the `factory-runbook` skill"]
    assert ps_rec["symbols"] == sh_rec["symbols"]
    assert ps_data == sh_data


def _write_globre_fixture(tmp_path: Path) -> tuple[Path, Path]:
    g = tmp_path / "graph.json"
    g.write_text(json.dumps({
        "nodes": [
            {"id": "n_meta", "label": "meta", "community": 1,
             "community_name": "c1", "source_file": "src/a.b/c[0].py"},
            {"id": "n_dot_trap", "label": "dot_trap", "community": 1,
             "community_name": "c1", "source_file": "src/axb/c[0].py"},
            {"id": "n_bracket_trap", "label": "bracket_trap", "community": 1,
             "community_name": "c1", "source_file": "src/a.b/c0.py"},
            {"id": "n_dollar_plus", "label": "dp", "community": 2,
             "community_name": "c2", "source_file": "src/a+b/d(1)$e.py"},
            {"id": "n_other", "label": "other", "community": 3,
             "community_name": "c3", "source_file": "src/a.b/other.py"},
        ],
        "edges": [],
    }))
    r = tmp_path / "records.json"
    r.write_text(json.dumps({
        "okf_version": "0.3",
        "repo": "repo",
        "records": [
            {"id": "ADR-exact", "family": "adr", "sub_system": "",
             "status": "accepted", "repos": ["repo"],
             "paths": ["src/a.b/c[0].py"], "symbols": []},
            {"id": "ADR-glob", "family": "adr", "sub_system": "",
             "status": "accepted", "repos": ["repo"],
             "paths": ["src/a.b/*.py", "src/a+b/d(1)$e.py"], "symbols": []},
        ],
    }))
    return g, r


def test_compile_overlay_globre_regex_metacharacters(tmp_path):
    """globre must escape regex metacharacters literally instead of emitting \\\\$0."""
    g, r = _write_globre_fixture(tmp_path)
    out_sh = tmp_path / "out_sh.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_sh)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    data = json.loads(out_sh.read_text())
    recs = {rec["id"]: rec for rec in data["records"]}
    assert recs["ADR-exact"]["node_ids"] == ["n_meta"]
    assert recs["ADR-glob"]["node_ids"] == [
        "n_meta", "n_bracket_trap", "n_dollar_plus", "n_other",
    ]


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_compile_overlay_globre_regex_metacharacters_ps1_parity(tmp_path):
    """PowerShell ConvertFrom-MgGlobRe matches Bash globre on regex metacharacters."""
    g, r = _write_globre_fixture(tmp_path)
    out_sh = tmp_path / "out_sh.json"
    out_ps = tmp_path / "out_ps.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_sh)],
        capture_output=True, text=True, timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_ps)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert out_ps.read_bytes() == out_sh.read_bytes()


def _write_empty_symbol_fixture(tmp_path: Path) -> tuple[Path, Path]:
    g = tmp_path / "graph.json"
    g.write_text(json.dumps({
        "nodes": [
            {"id": "n_empty_label", "label": "", "community": 1,
             "community_name": "c1", "source_file": ""},
            {"id": "n_real", "label": "RealSym", "community": 1,
             "community_name": "c1", "source_file": "src/real.py"},
        ],
        "edges": [],
    }))
    r = tmp_path / "records.json"
    r.write_text(json.dumps({
        "okf_version": "0.3",
        "repo": "repo",
        "records": [
            {"id": "ADR-empty-sym", "family": "adr", "sub_system": "",
             "status": "accepted", "repos": ["repo"],
             "paths": [], "symbols": ["", "RealSym"]},
        ],
    }))
    return g, r


def test_compile_overlay_skips_empty_symbol(tmp_path):
    """Empty-string symbols in hand-crafted records.json must not match empty node labels."""
    g, r = _write_empty_symbol_fixture(tmp_path)
    out_sh = tmp_path / "out_sh.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_sh)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    data = json.loads(out_sh.read_text())
    assert data["records"][0]["node_ids"] == ["n_real"]


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_compile_overlay_skips_empty_symbol_ps1_parity(tmp_path):
    """PowerShell compile-overlay matches Bash when skipping empty-string symbols."""
    g, r = _write_empty_symbol_fixture(tmp_path)
    out_sh = tmp_path / "out_sh.json"
    out_ps = tmp_path / "out_ps.json"
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_sh)],
        capture_output=True, text=True, timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "compile-overlay", str(g), str(r),
         "--repo", "repo", "--out", str(out_ps)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert out_ps.read_bytes() == out_sh.read_bytes()


def _write_backslash_span_fixture(tmp_path: Path) -> Path:
    repo = _setup_repo(tmp_path)
    adr = repo / "docs/adlc/memory/adr/ADR-backslash.md"
    adr.write_text(
        "---\nid: ADR-backslash\nstatus: accepted\n---\n"
        "Validate `<slug>` matches `^[a-z0-9][a-z0-9-]*$` (no `/`, `\\`, `..`).\n"
        "Keep escaped double backslash `foo\\\\` and `bar` separate.\n"
        "Escaped outside \\`not-a-span\\` and \\\\`opened` work.\n"
        "Adjacent `a`\\`b` does not merge spans.\n"
    )
    return repo


def test_scan_records_standalone_and_double_backslash_spans(tmp_path):
    """Code-spanned `\\` and escaped `\\\\` before backtick must not leak bogus symbols."""
    repo = _write_backslash_span_fixture(tmp_path)
    res = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=30,
    )
    assert res.returncode == 0, res.stderr
    assert "\x01" not in res.stdout
    data = json.loads(res.stdout)
    rec = {r["id"]: r for r in data["records"]}["ADR-backslash"]
    assert rec["symbols"] == [
        "<slug>",
        "^[a-z0-9][a-z0-9-]*$",
        "/",
        "\\",
        "..",
        "foo\\\\",
        "bar",
        "opened",
        "a",
    ]
    assert "`," not in rec["symbols"]
    assert ")." not in rec["symbols"]
    assert "not-a-span" not in rec["symbols"]


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_scan_records_standalone_and_double_backslash_ps1_parity(tmp_path):
    """Bash and PowerShell scan-records match on `\\`, `\\\\`, and escaped backtick edges."""
    repo = _write_backslash_span_fixture(tmp_path)
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=30,
    )
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "scan-records", "--repo", str(repo)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert "\x01" not in r_sh.stdout
    assert "\x01" not in r_ps.stdout
    assert json.loads(r_ps.stdout) == json.loads(r_sh.stdout)
