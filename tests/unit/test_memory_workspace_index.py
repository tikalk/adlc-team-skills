"""Unit tests for memory-workspace-index.{sh,ps1} — Layer 4 federated workspace index."""

from __future__ import annotations

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]
SCRIPT = ROOT / "skills/memory/memory-tools/scripts/bash/memory-workspace-index.sh"
SCRIPT_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-workspace-index.ps1"

REC_SHARED = {
    "id": "ADR-shared", "family": "adr", "sub_system": "platform",
    "status": "accepted", "repos": [], "paths": [], "symbols": [],
}
REC_A = {
    "id": "ADR-only-a", "family": "adr", "sub_system": "a",
    "status": "accepted", "repos": ["repoA"], "paths": [], "symbols": [],
}
REC_B = {
    "id": "ADR-only-b", "family": "adr", "sub_system": "b",
    "status": "accepted", "repos": ["repoB"], "paths": [], "symbols": [],
}


def _repo_graph(tmp_path: Path, name: str, recs, nodes) -> Path:
    repo = tmp_path / name
    (repo / "docs/adlc/memory/graph").mkdir(parents=True)
    mg = {
        "okf_version": "0.3", "repo": name,
        "records": [dict(r) for r in recs],
        "communities": [{"id": 0, "label": name, "node_ids": [n["id"] for n in nodes]}],
    }
    (repo / "docs/adlc/memory/graph/memory-graph.json").write_text(json.dumps(mg))
    graph = {"nodes": nodes, "edges": []}
    (repo / "docs/adlc/memory/graph/graph.json").write_text(json.dumps(graph))
    return repo


def _fixture_workspace(tmp_path: Path, with_drift: bool = True) -> Path:
    ws = tmp_path / "ws"
    ws.mkdir()
    (ws / ".gitmodules").write_text("")
    _repo_graph(ws, "repoA", [REC_SHARED, REC_A], [
        {"id": "repoA_n1", "label": "N1", "community": 0, "source_file": "src/a.py"},
    ])
    b_nodes = [
        {"id": "repoB_n1", "label": "N1", "community": 0, "source_file": "src/b.py"},
    ]
    if with_drift:
        # repoA's record references a symbol no node provides: drift alert
        rec_drift = {
            "id": "CDR-skill-flow", "family": "cdr", "sub_system": "flow",
            "status": "accepted", "repos": ["repoA"], "paths": [], "symbols": ["skills/gone/runner.sh"],
        }
        a_mg = ws / "repoA/docs/adlc/memory/graph/memory-graph.json"
        d = json.loads(a_mg.read_text())
        d["records"].append(rec_drift)
        a_mg.write_text(json.dumps(d))
    _repo_graph(ws, "repoB", [REC_SHARED, REC_B], b_nodes)
    return ws


def test_workspace_index_bridge_row(tmp_path):
    _fixture_workspace(tmp_path, with_drift=False)
    r = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(tmp_path / "ws")],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 0, r.stderr
    md = (tmp_path / "ws/docs/adlc/memory/workspace-index.md").read_text()
    assert "ADR-shared" in md  # bridge: governs both repos
    assert "repoA" in md and "repoB" in md
    assert (tmp_path / "ws/.adlc/workspace-graph.json").exists()
    wg = json.loads((tmp_path / "ws/.adlc/workspace-graph.json").read_text())
    ids = [n["id"] for n in wg["nodes"]]
    assert "repoA__repoA_n1" in ids or any("repoA" in i and "n1" in i for i in ids)
    # offset community ids: repoB community 0 must not collide with repoA's
    comms = wg["communities"]
    assert len({c["id"] for c in comms}) == len(comms)


def test_workspace_index_drift_alert(tmp_path):
    _fixture_workspace(tmp_path, with_drift=True)
    r = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(tmp_path / "ws")],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 0, r.stderr
    md = (tmp_path / "ws/docs/adlc/memory/workspace-index.md").read_text()
    assert "drift" in md.lower()
    assert "skills/gone/runner.sh" in md


def test_workspace_index_workspace_wide_record_attached_to_all(tmp_path):
    _fixture_workspace(tmp_path, with_drift=False)
    r = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(tmp_path / "ws")],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 0, r.stderr
    wg = json.loads((tmp_path / "ws/.adlc/workspace-graph.json").read_text())
    recs = {x["id"]: x for x in wg["records"]}
    assert set(recs["ADR-shared"]["repos"]) == {"repoA", "repoB"}


def test_workspace_index_deterministic(tmp_path):
    _fixture_workspace(tmp_path, with_drift=True)
    outs = []
    for _ in range(2):
        r = subprocess.run(
            ["bash", str(SCRIPT), "--workspace", str(tmp_path / "ws")],
            capture_output=True, text=True, timeout=30,
        )
        assert r.returncode == 0, r.stderr
        outs.append((tmp_path / "ws/docs/adlc/memory/workspace-index.md").read_bytes())
    assert outs[0] == outs[1]


def test_workspace_index_ps1_parity(tmp_path):
    if shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    _fixture_workspace(tmp_path, with_drift=True)
    env = dict(os.environ)
    r_sh = subprocess.run(["bash", str(SCRIPT), "--workspace", str(tmp_path / "ws")],
                          capture_output=True, text=True, timeout=30, env=env)
    md_sh = (tmp_path / "ws/docs/adlc/memory/workspace-index.md").read_bytes()
    wg_sh = (tmp_path / "ws/.adlc/workspace-graph.json").read_bytes()
    # reset outputs
    (tmp_path / "ws/docs/adlc/memory/workspace-index.md").unlink()
    (tmp_path / "ws/.adlc/workspace-graph.json").unlink()
    r_ps = subprocess.run(["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(tmp_path / "ws")],
                          capture_output=True, text=True, timeout=60, env=env)
    md_ps = (tmp_path / "ws/docs/adlc/memory/workspace-index.md").read_bytes()
    wg_ps = (tmp_path / "ws/.adlc/workspace-graph.json").read_bytes()
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    assert wg_sh == wg_ps
    assert md_sh == md_ps


def test_workspace_index_source_file_prevents_false_drift_and_parity(tmp_path):
    ws = _fixture_workspace(tmp_path, with_drift=True)
    # Add a valid source_file symbol (src/a.py exists in repoA's sibling graph.json)
    a_mg = ws / "repoA/docs/adlc/memory/graph/memory-graph.json"
    d = json.loads(a_mg.read_text())
    d["records"].append({
        "id": "ADR-valid-file", "family": "adr", "sub_system": "a",
        "status": "accepted", "repos": ["repoA"], "paths": [],
        "symbols": ["src/a.py", "skills/gone/runner.sh"],
    })
    a_mg.write_text(json.dumps(d))

    r_sh = subprocess.run(["bash", str(SCRIPT), "--workspace", str(ws)],
                          capture_output=True, text=True, timeout=30)
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    wg = json.loads(wg_sh.decode())
    drifts = [(x["record"], x["symbol"]) for x in wg["drift_alerts"]]
    assert ("ADR-valid-file", "skills/gone/runner.sh") in drifts
    assert ("ADR-valid-file", "src/a.py") not in drifts

    if shutil.which("pwsh") is not None:
        (ws / ".adlc/workspace-graph.json").unlink()
        (ws / "docs/adlc/memory/workspace-index.md").unlink()
        r_ps = subprocess.run(["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)],
                              capture_output=True, text=True, timeout=60)
        assert r_ps.returncode == 0, r_ps.stderr
        assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
        assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


@pytest.mark.parametrize("content", ["", "{}\n{}\n", '{"nodes": [123, {"id": "repoA_n1", "source_file": "src/a.py"}]}'])
@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_workspace_index_tolerates_edge_case_sibling_graph(tmp_path, content, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "repoA/docs/adlc/memory/graph/graph.json").write_text(content)
    cmd = (["bash", str(SCRIPT)] if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1)])
    r = subprocess.run(cmd + ["--workspace", str(ws)], capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    assert (ws / ".adlc/workspace-graph.json").exists()


def _add_root_graph(ws: Path, recs, nodes) -> None:
    (ws / "docs/adlc/memory/graph").mkdir(parents=True, exist_ok=True)
    mg = {
        "okf_version": "0.3",
        "repo": ws.name,
        "records": [dict(r) for r in recs],
        "communities": [{"id": 0, "label": "root-comm", "node_ids": [n["id"] for n in nodes]}],
    }
    (ws / "docs/adlc/memory/graph/memory-graph.json").write_text(json.dumps(mg))
    (ws / "docs/adlc/memory/graph/graph.json").write_text(json.dumps({"nodes": nodes, "edges": []}))


def test_workspace_index_include_root_opt_in_and_default_unchanged(tmp_path):
    ws = _fixture_workspace(tmp_path, with_drift=False)
    rec_root = {
        "id": "ADR-root-only", "family": "adr", "sub_system": "ws",
        "status": "accepted", "repos": [ws.name], "paths": [],
        "symbols": ["docs/root.md"],
    }
    _add_root_graph(ws, [REC_SHARED, rec_root], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])

    # Default (no flag): root graph excluded (backward compatible).
    r_def = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_def.returncode == 0, r_def.stderr
    wg_def = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg_def["repos"]] == ["repoA", "repoB"]
    assert all(x["id"] != "ADR-root-only" for x in wg_def["records"])

    # With --include-root: root graph included, keyed by workspace basename.
    r_inc = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r_inc.returncode == 0, r_inc.stderr
    wg_inc = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    md_inc = (ws / "docs/adlc/memory/workspace-index.md").read_text()
    assert [x["repo"] for x in wg_inc["repos"]] == ["repoA", "repoB", ws.name]
    assert len({c["id"] for c in wg_inc["communities"]}) == len(wg_inc["communities"])
    recs = {x["id"]: x for x in wg_inc["records"]}
    assert set(recs["ADR-shared"]["repos"]) == {"repoA", "repoB", ws.name}
    assert "ADR-root-only" in recs
    assert wg_inc["drift_alerts"] == []  # docs/root.md loaded from root sibling graph.json
    assert f"| {ws.name} | 1 | 1 |" in md_inc


def test_workspace_index_include_root_only_no_child_graphs(tmp_path):
    ws = tmp_path / "solo-ws"
    ws.mkdir()
    (ws / ".gitmodules").write_text('[submodule "empty"]\n\tpath = empty\n')
    _add_root_graph(ws, [REC_SHARED], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])
    r = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r.returncode == 0, r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["solo-ws"]
    assert len(wg["communities"]) == 1
    assert len(wg["nodes"]) == 1


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
@pytest.mark.parametrize("ps_flag", ["-IncludeRoot", "--include-root"])
def test_workspace_index_include_root_ps1_parity(tmp_path, ps_flag):
    ws = _fixture_workspace(tmp_path, with_drift=False)
    rec_root = {
        "id": "ADR-root-only", "family": "adr", "sub_system": "ws",
        "status": "accepted", "repos": [ws.name], "paths": [],
        "symbols": ["docs/root.md", "docs/missing.md"],
    }
    _add_root_graph(ws, [REC_SHARED, rec_root], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws), ps_flag],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_workspace_index_include_root_collision_skipped(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = tmp_path / "repoA"
    ws.mkdir()
    (ws / ".gitmodules").write_text("")
    _repo_graph(ws, "repoA", [REC_A], [
        {"id": "repoA_n1", "label": "N1", "community": 0, "source_file": "src/a.py"},
    ])
    _add_root_graph(ws, [REC_SHARED], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])
    cmd = (["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"]
           if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws), "-IncludeRoot"])
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    assert "skipping --include-root" in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]
    assert all(x["id"] != "ADR-shared" for x in wg["records"])


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_gitmodules_and_include_root_ps1_parity(tmp_path):
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / ".gitmodules").write_text(
        '[submodule "repoA"]\n\tpath = repoA\n'
        '[submodule "sub.dotted"]\n\tpath = repoB\n'
    )
    _add_root_graph(ws, [REC_SHARED], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    assert [x["repo"] for x in json.loads(wg_sh)["repos"]] == ["repoA", "repoB", ws.name]

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws), "-IncludeRoot"],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_workspace_index_rejects_gitmodules_traversal_and_absolute(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    outside = _repo_graph(tmp_path, "outside", [
        {"id": "ADR-ext", "family": "adr", "sub_system": "ext",
         "status": "accepted", "repos": ["outside"], "paths": [], "symbols": []},
    ], [{"id": "ext_n1", "label": "ExtN1", "community": 0, "source_file": "ext.py"}])
    ws = _fixture_workspace(tmp_path, with_drift=False)
    # Verify outside/abs/win/unc entries are warned & excluded while repoA stays.
    (ws / ".gitmodules").write_text(
        '[submodule "esc"]\n\tpath = ../outside\n'
        f'[submodule "abs"]\n\tpath = {outside}\n'
        '[submodule "win"]\n\tpath = "C:\\\\outside"\n'
        '[submodule "unc"]\n\tpath = "\\\\\\\\server\\\\share\\\\repo"\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    cmd = (["bash", str(SCRIPT), "--workspace", str(ws)]
           if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)])
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    assert "skipping unsafe .gitmodules path" in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]
    assert all(x["id"] != "ADR-ext" for x in wg["records"])


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_workspace_index_rejects_gitmodules_symlink_escape(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    outside = _repo_graph(tmp_path, "outside", [
        {"id": "ADR-sym-ext", "family": "adr", "sub_system": "ext",
         "status": "accepted", "repos": ["outside"], "paths": [], "symbols": []},
    ], [{"id": "ext_n1", "label": "ExtN1", "community": 0, "source_file": "ext.py"}])
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "sym-escape").symlink_to(outside)
    (ws / ".gitmodules").write_text(
        '[submodule "sym"]\n\tpath = sym-escape\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    cmd = (["bash", str(SCRIPT), "--workspace", str(ws)]
           if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)])
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    assert "skipping unsafe .gitmodules path" in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]
    assert all(x["id"] != "ADR-sym-ext" for x in wg["records"])


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_gitmodules_nul_edge_cases_and_parity(tmp_path):
    ws = tmp_path / "ws"
    ws.mkdir()
    _repo_graph(ws, "my.path dir", [REC_A], [
        {"id": "mp_n1", "label": "N1", "community": 0, "source_file": "src/a.py"},
    ])
    _repo_graph(ws, "tab\trepo", [REC_B], [
        {"id": "tb_n1", "label": "N2", "community": 0, "source_file": "src/b.py"},
    ])
    (ws / ".gitmodules").write_text(
        '[submodule "sub.dotted"]\n\tpath = my.path dir\n'
        '[submodule "tabbed"]\n\tpath = "tab\\trepo"\n'
        '[submodule "flag"]\n\tpath\n'
        '[other "x"]\n\tpath = ignored\n'
    )
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    assert [x["repo"] for x in json.loads(wg_sh)["repos"]] == ["my.path dir", "tab\trepo"]

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_workspace_index_gitmodules_only_boolean_and_other_falls_back(tmp_path, twin):
    if twin == "ps1" and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / ".gitmodules").write_text(
        '[submodule "flag"]\n\tpath\n'
        '[other "x"]\n\tpath = repoA\n'
    )
    cmd = (["bash", str(SCRIPT), "--workspace", str(ws)]
           if twin == "sh"
           else ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)])
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA", "repoB"]


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_include_root_symlink_parity(tmp_path):
    real_ws = tmp_path / "real-ws"
    real_ws.mkdir()
    (real_ws / ".gitmodules").write_text("")
    _add_root_graph(real_ws, [REC_SHARED], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])
    sym_ws = tmp_path / "sym-ws"
    sym_ws.symlink_to(real_ws)

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(sym_ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (real_ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (real_ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    assert [x["repo"] for x in json.loads(wg_sh)["repos"]] == ["real-ws"]

    (real_ws / ".adlc/workspace-graph.json").unlink()
    (real_ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(sym_ws), "-IncludeRoot"],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (real_ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (real_ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


def _ps1_no_realpath_cmd(ws: Path, *extra: str) -> list[str]:
    ps_script = str(SCRIPT_PS1).replace("'", "''")
    ps_ws = str(ws).replace("'", "''")
    extra_str = " ".join(f"'{a.replace(chr(39), chr(39)*2)}'" for a in extra)
    return [
        "pwsh", "-NoProfile", "-Command",
        "function global:Get-Command {"
        " [CmdletBinding()]"
        " param([Parameter(Position=0)][string]$Name)"
        " if ($Name -eq 'realpath') { return $null }"
        " Microsoft.PowerShell.Core\\Get-Command @PSBoundParameters"
        " }; "
        f"& '{ps_script}' --workspace '{ps_ws}'" + (f" {extra_str}" if extra_str else ""),
    ]


@pytest.mark.parametrize("mode", ["sh", "ps1", "ps1-no-realpath"])
def test_workspace_index_rejects_intermediate_symlink_escape(tmp_path, mode):
    if mode.startswith("ps1") and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    outside = tmp_path / "outside"
    _repo_graph(outside, "child", [
        {"id": "ADR-int-ext", "family": "adr", "sub_system": "ext",
         "status": "accepted", "repos": ["child"], "paths": [], "symbols": []},
    ], [{"id": "ext_n1", "label": "ExtN1", "community": 0, "source_file": "ext.py"}])
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "sym-parent").symlink_to(outside)
    (ws / ".gitmodules").write_text(
        '[submodule "int"]\n\tpath = sym-parent/child\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    if mode == "sh":
        cmd = ["bash", str(SCRIPT), "--workspace", str(ws)]
    elif mode == "ps1":
        cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)]
    else:
        cmd = _ps1_no_realpath_cmd(ws)
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    assert "skipping unsafe .gitmodules path" in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]
    assert all(x["id"] != "ADR-int-ext" for x in wg["records"])


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_no_realpath_fallback_symlink_workspace_and_loop(tmp_path):
    # Symlinked ancestor workspace still resolves to physical basename without realpath.
    real_parent = tmp_path / "real-parent"
    real_ws = real_parent / "real-ws"
    real_ws.mkdir(parents=True)
    (real_ws / ".gitmodules").write_text("")
    _add_root_graph(real_ws, [REC_SHARED], [
        {"id": "root_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])
    sym_parent = tmp_path / "sym-parent"
    sym_parent.symlink_to(real_parent)
    ws_via_sym_parent = sym_parent / "real-ws"
    r_ok = subprocess.run(
        _ps1_no_realpath_cmd(ws_via_sym_parent, "-IncludeRoot"),
        capture_output=True, text=True, timeout=60,
    )
    assert r_ok.returncode == 0, r_ok.stderr
    assert "Get-Command:" not in r_ok.stderr
    wg = json.loads((real_ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["real-ws"]

    # Cross-segment chain of 34 hops (> maxHops=32) fails closed even if target stays inside ws.
    hops_root = tmp_path / "hops"
    hops_root.mkdir()
    hop_ws = _fixture_workspace(hops_root, with_drift=False)
    chain_dir = hop_ws
    for idx in range(34):
        step = hop_ws / f"h{idx}"
        step.mkdir()
        next_target = hop_ws / f"h{idx + 1}"
        (step / "next").symlink_to(next_target)
        chain_dir = next_target
    chain_dir.mkdir()
    _repo_graph(chain_dir, "deep", [
        {"id": "ADR-deep", "family": "adr", "sub_system": "d",
         "status": "accepted", "repos": ["deep"], "paths": [], "symbols": []},
    ], [{"id": "d_n1", "label": "DN1", "community": 0, "source_file": "d.py"}])
    rel_deep = "/".join(["h0"] + ["next"] * 34 + ["deep"])
    (hop_ws / ".gitmodules").write_text(
        f'[submodule "deep"]\n\tpath = {rel_deep}\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    r_hop = subprocess.run(
        _ps1_no_realpath_cmd(hop_ws),
        capture_output=True, text=True, timeout=60,
    )
    assert r_hop.returncode == 0, r_hop.stderr
    assert "skipping unsafe .gitmodules path" in r_hop.stderr
    wg_hop = json.loads((hop_ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg_hop["repos"]] == ["repoA"]
    assert all(x["id"] != "ADR-deep" for x in wg_hop["records"])


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_mixed_case_ordinal_sort_parity(tmp_path):
    ws = tmp_path / "MyWs"
    ws.mkdir()
    (ws / ".gitmodules").write_text("")
    rec_z = {
        "id": "ADR-Z", "family": "adr", "sub_system": "s",
        "status": "accepted", "repos": ["alpha", "MyWs"], "paths": [], "symbols": [],
    }
    rec_mid = {
        "id": "ADR-_mid", "family": "adr", "sub_system": "s",
        "status": "accepted", "repos": [], "paths": [], "symbols": [],
    }
    rec_a = {
        "id": "ADR-a", "family": "adr", "sub_system": "s",
        "status": "accepted", "repos": ["alpha", "MyWs"], "paths": [], "symbols": [],
    }
    _repo_graph(ws, "alpha", [rec_a, rec_z, rec_mid], [
        {"id": "a_n1", "label": "N1", "community": 0, "source_file": "src/a.py"},
    ])
    _add_root_graph(ws, [rec_mid], [
        {"id": "r_n1", "label": "RootN1", "community": 0, "source_file": "docs/root.md"},
    ])

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws), "--include-root"],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    wg = json.loads(wg_sh)
    assert [x["repo"] for x in wg["repos"]] == ["MyWs", "alpha"]
    assert [x["id"] for x in wg["records"]] == ["ADR-Z", "ADR-_mid", "ADR-a"]
    assert wg["records"][0]["repos"] == ["MyWs", "alpha"]
    assert wg["records"][1]["repos"] == ["MyWs", "alpha"]
    assert "| ADR-Z | adr | MyWs, alpha |" in md_sh.decode()

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws), "-IncludeRoot"],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_escapes_markdown_table_cells_parity(tmp_path):
    ws = tmp_path / "ws"
    ws.mkdir()
    pipe_repo = "pipe|repo"
    nl_repo = "nl\nrepo"
    rec_pipe = {
        "id": "ADR|1", "family": "adr|x", "sub_system": "s",
        "status": "accepted", "repos": [pipe_repo, nl_repo], "paths": [],
        "symbols": ["sym|bad\nline", "crlf\r\nend", "cr\rend"],
    }
    _repo_graph(ws, pipe_repo, [rec_pipe], [
        {"id": "p_n1", "label": "P1", "community": 0, "source_file": "src/p.py"},
    ])
    _repo_graph(ws, nl_repo, [], [
        {"id": "n_n1", "label": "N1", "community": 0, "source_file": "src/n.py"},
    ])
    (ws / ".gitmodules").write_text(
        '[submodule "p"]\n\tpath = "pipe|repo"\n'
        '[submodule "n"]\n\tpath = "nl\\nrepo"\n'
    )

    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    md_text = md_sh.decode()
    assert "\\\\|" not in md_text
    assert "\r" not in md_text
    assert "| pipe\\|repo | 1 | 1 |" in md_text
    assert "| nl repo | 1 | 1 |" in md_text
    assert "| ADR\\|1 | adr\\|x | nl repo, pipe\\|repo |" in md_text
    assert "| ADR\\|1 | nl repo, pipe\\|repo |" in md_text
    assert "| pipe\\|repo | ADR\\|1 | sym\\|bad line |" in md_text
    assert "| pipe\\|repo | ADR\\|1 | crlf end |" in md_text
    assert "| pipe\\|repo | ADR\\|1 | cr end |" in md_text
    assert "crlf  end" not in md_text

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh


def test_workspace_index_cleans_tmpd_on_jq_failure(tmp_path):
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "repoA/docs/adlc/memory/graph/memory-graph.json").write_text("{not valid json")
    tmp_dir = tmp_path / "tmpdir"
    tmp_dir.mkdir()
    env = dict(os.environ, TMPDIR=str(tmp_dir))
    r = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=30, env=env,
    )
    assert r.returncode != 0
    assert list(tmp_dir.glob("mgws.*")) == []


@pytest.mark.parametrize("mode", ["sh", "ps1", "ps1-no-realpath"])
def test_workspace_index_rejects_regular_file_and_dangling_symlink(tmp_path, mode):
    if mode.startswith("ps1") and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "notadir.txt").write_text("plain file")
    (ws / "symfile").symlink_to(ws / "notadir.txt")
    (ws / "dangling-in").symlink_to(ws / "does-not-exist")
    (ws / "dangling-out").symlink_to(tmp_path / "outside-missing")
    (ws / ".gitmodules").write_text(
        '[submodule "file"]\n\tpath = notadir.txt\n'
        '[submodule "symfile"]\n\tpath = symfile\n'
        '[submodule "din"]\n\tpath = dangling-in\n'
        '[submodule "dout"]\n\tpath = dangling-out\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    if mode == "sh":
        cmd = ["bash", str(SCRIPT), "--workspace", str(ws)]
    elif mode == "ps1":
        cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)]
    else:
        cmd = _ps1_no_realpath_cmd(ws)
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    for bad in ("notadir.txt", "symfile", "dangling-in", "dangling-out"):
        assert (
            f"warning: skipping unsafe .gitmodules path '{bad}' "
            "(invalid, not a directory, or escapes workspace)"
        ) in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]


@pytest.mark.parametrize("mode", ["sh", "ps1", "ps1-no-realpath"])
def test_workspace_index_rejects_trailing_slash_file_and_dangling_symlink(tmp_path, mode):
    if mode.startswith("ps1") and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "dir-file").write_text("plain file")
    (ws / "dangling-in").symlink_to(ws / "does-not-exist")
    (ws / ".gitmodules").write_text(
        '[submodule "file"]\n\tpath = dir-file/\n'
        '[submodule "din"]\n\tpath = dangling-in/\n'
        '[submodule "ok"]\n\tpath = repoA\n'
    )
    if mode == "sh":
        cmd = ["bash", str(SCRIPT), "--workspace", str(ws)]
    elif mode == "ps1":
        cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)]
    else:
        cmd = _ps1_no_realpath_cmd(ws)
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    for bad in ("dir-file/", "dangling-in/"):
        assert (
            f"warning: skipping unsafe .gitmodules path '{bad}' "
            "(invalid, not a directory, or escapes workspace)"
        ) in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA"]


@pytest.mark.parametrize("mode", ["sh", "ps1", "ps1-no-realpath"])
def test_workspace_index_only_dangling_trailing_slash_falls_back(tmp_path, mode):
    if mode.startswith("ps1") and shutil.which("pwsh") is None:
        pytest.skip("pwsh not installed")
    ws = _fixture_workspace(tmp_path, with_drift=False)
    (ws / "dangling-in").symlink_to(ws / "does-not-exist")
    (ws / ".gitmodules").write_text('[submodule "din"]\n\tpath = dangling-in/\n')
    if mode == "sh":
        cmd = ["bash", str(SCRIPT), "--workspace", str(ws)]
    elif mode == "ps1":
        cmd = ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)]
    else:
        cmd = _ps1_no_realpath_cmd(ws)
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stderr
    assert (
        "warning: skipping unsafe .gitmodules path 'dangling-in/' "
        "(invalid, not a directory, or escapes workspace)"
    ) in r.stderr
    wg = json.loads((ws / ".adlc/workspace-graph.json").read_text())
    assert [x["repo"] for x in wg["repos"]] == ["repoA", "repoB"]


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_workspace_index_case_sensitive_repo_counts_parity(tmp_path):
    ws = tmp_path / "ws"
    ws.mkdir()
    (ws / ".gitmodules").write_text("")
    _repo_graph(ws, "Alpha", [], [
        {"id": "A_n1", "label": "A1", "community": 0, "source_file": "src/a1.py"},
        {"id": "A_n2", "label": "A2", "community": 0, "source_file": "src/a2.py"},
    ])
    _repo_graph(ws, "alpha", [], [
        {"id": "a_n1", "label": "a1", "community": 0, "source_file": "src/a.py"},
    ])
    r_sh = subprocess.run(
        ["bash", str(SCRIPT), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=30,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    wg_sh = (ws / ".adlc/workspace-graph.json").read_bytes()
    md_sh = (ws / "docs/adlc/memory/workspace-index.md").read_bytes()
    md_text = md_sh.decode()
    assert "| Alpha | 1 | 2 |" in md_text
    assert "| alpha | 1 | 1 |" in md_text

    (ws / ".adlc/workspace-graph.json").unlink()
    (ws / "docs/adlc/memory/workspace-index.md").unlink()
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(SCRIPT_PS1), "--workspace", str(ws)],
        capture_output=True, text=True, timeout=60,
    )
    assert r_ps.returncode == 0, r_ps.stderr
    assert (ws / ".adlc/workspace-graph.json").read_bytes() == wg_sh
    assert (ws / "docs/adlc/memory/workspace-index.md").read_bytes() == md_sh
