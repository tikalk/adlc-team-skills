"""Unit tests for pure Bash + PowerShell memory-core.{sh,ps1}."""

from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess

import pytest

ROOT = Path(__file__).parents[2]
CORE_SH = ROOT / "skills/memory/memory-tools/scripts/bash/memory-core.sh"
CORE_PS1 = ROOT / "skills/memory/memory-tools/scripts/powershell/memory-core.ps1"


def _run_core(twin: str, *args: str, stdin_text: str | None = None) -> subprocess.CompletedProcess[str]:
    if twin == "ps1":
        if shutil.which("pwsh") is None:
            pytest.skip("pwsh not installed")
        cmd = ["pwsh", "-NoProfile", "-File", str(CORE_PS1), *args]
    else:
        cmd = ["bash", str(CORE_SH), *args]
    return subprocess.run(cmd, input=stdin_text, capture_output=True, text=True, timeout=20)


def _resolve_memory_root(twin: str, cwd: Path) -> tuple[Path | None, str]:
    proc = _run_core(twin, "resolve-root", str(cwd))
    assert proc.returncode == 0, proc.stderr
    parts = proc.stdout.rstrip("\r\n").split("\t")
    assert len(parts) == 2, f"unexpected output: {proc.stdout!r}"
    root_s, kind = parts
    return (Path(root_s) if root_s else None), kind


def _parse_frontmatter(twin: str, raw: str) -> tuple[dict, str]:
    proc = _run_core(twin, "parse-frontmatter", "-", stdin_text=raw)
    assert proc.returncode == 0, proc.stderr
    data = json.loads(proc.stdout)
    return data["frontmatter"], data["body"]


def _compute_trust_tier(twin: str, raw: str) -> str:
    proc = _run_core(twin, "trust-tier", "-", stdin_text=raw)
    assert proc.returncode == 0, proc.stderr
    return proc.stdout.strip()


def _resolve_okf_path(
    twin: str, ref: str, src: Path, bundle: Path, okf_version: str | None
) -> Path | None:
    args = ["resolve-path", ref, str(src), str(bundle)]
    if okf_version is not None:
        args.append(okf_version)
    proc = _run_core(twin, *args)
    if proc.returncode != 0:
        return None
    out = proc.stdout.strip()
    return Path(out) if out else None


def _load_subsystems(twin: str, bundle: Path) -> list[str]:
    proc = _run_core(twin, "load-subsystems", str(bundle))
    assert proc.returncode == 0, proc.stderr
    return [line for line in proc.stdout.splitlines() if line.strip()]


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_resolve_memory_root_prefers_canonical_over_transition_and_legacy(tmp_path, twin):
    (tmp_path / ".git").mkdir()
    (tmp_path / ".adlc/memory/adr").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/adr").mkdir(parents=True)
    assert _resolve_memory_root(twin, tmp_path) == ((tmp_path / "docs/adlc/memory").resolve(), "canonical")
    (tmp_path / "docs/memory/adr").mkdir(parents=True)
    # legacy docs/memory loses to the canonical docs/adlc/memory root
    assert _resolve_memory_root(twin, tmp_path) == ((tmp_path / "docs/adlc/memory").resolve(), "canonical")


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_memory_core_yaml_and_okf03_trust(twin):
    raw_base = (
        '---\n'
        'okf_version: "0.3"\n'
        'type: ADR\n'
        'title: "Colon: allowed in title"\n'
        'generated: { by: "adlc/memory-tools", at: "2026-12-10T10:00:00Z" }\n'
        'verified:\n'
        '  - { by: "human:lior", at: "2026-12-01T09:00:00Z" }\n'
        '  - { by: "process:ci-lint", at: "2026-12-10T11:00:00Z" }\n'
    )
    raw1 = raw_base + '---\nBody\n'
    fm, body = _parse_frontmatter(twin, raw1)
    assert fm["okf_version"] == "0.3"
    assert isinstance(fm["okf_version"], str)
    assert fm["title"] == "Colon: allowed in title"
    assert body == "Body\n"
    assert _compute_trust_tier(twin, raw1) == "machine-confirmed"

    raw2 = raw_base + '  - { by: "team:platform", at: "2026-12-11T00:00:00Z" }\n---\nBody\n'
    assert _compute_trust_tier(twin, raw2) == "machine-confirmed"

    raw3 = (
        raw_base
        + '  - { by: "team:platform", at: "2026-12-11T00:00:00Z" }\n'
        + '  - { by: "human:lior", at: "2026-12-12T00:00:00Z" }\n---\nBody\n'
    )
    assert _compute_trust_tier(twin, raw3) == "human-reviewed"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_resolve_okf_path_v03_and_v02_fallback(tmp_path, twin):
    bundle = tmp_path / "docs/adlc/memory"
    target = bundle / "adr/knowledge-plane/ADR-okf.md"
    target.parent.mkdir(parents=True)
    target.write_text("---\ntype: ADR\n---\n")
    src = bundle / "pdr/system/PDR-x.md"
    src.parent.mkdir(parents=True)
    src.write_text("---\ntype: PDR\n---\n")
    assert _resolve_okf_path(twin, "/adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") == target.resolve()
    assert _resolve_okf_path(twin, "[[adr/knowledge-plane/ADR-okf]]", src, bundle, "0.3") == target.resolve()
    assert _resolve_okf_path(twin, "adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") is None
    assert _resolve_okf_path(twin, "adr/knowledge-plane/ADR-okf.md", src, bundle, "0.2") == target.resolve()


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_resolve_memory_root_workspace_and_standalone_boundaries(tmp_path, twin):
    # Legacy-only detection
    legacy_repo = tmp_path / "legacy"
    (legacy_repo / ".git").mkdir(parents=True)
    (legacy_repo / ".adlc/memory/pdr").mkdir(parents=True)
    assert _resolve_memory_root(twin, legacy_repo) == ((legacy_repo / ".adlc/memory").resolve(), "legacy")

    # Workspace fallback via .gitmodules
    ws = tmp_path / "ws"
    (ws / ".git").mkdir(parents=True)
    (ws / ".gitmodules").write_text('[submodule "child"]\n', encoding="utf-8")
    (ws / "docs/adlc/memory").mkdir(parents=True)
    (ws / "docs/adlc/memory/index.md").write_text('---\nokf_version: "0.3"\n---\n', encoding="utf-8")
    child = ws / "child"
    (child / ".git").mkdir(parents=True)
    (child / ".adlc/memory/evals").mkdir(parents=True)  # non-decision content, not a marker
    (child / "src").mkdir()
    assert _resolve_memory_root(twin, child / "src") == ((ws / "docs/adlc/memory").resolve(), "canonical")

    # Child opt-in beats workspace
    (child / "docs/adlc/memory/chdr").mkdir(parents=True)
    assert _resolve_memory_root(twin, child / "src") == ((child / "docs/adlc/memory").resolve(), "canonical")

    # Workspace fallback via .adlc/workspace.yml (no .gitmodules)
    ws2 = tmp_path / "ws2"
    (ws2 / ".adlc").mkdir(parents=True)
    (ws2 / ".adlc/workspace.yml").write_text("name: ws2\n", encoding="utf-8")
    (ws2 / "docs/adlc/memory/adr").mkdir(parents=True)
    child2 = ws2 / "child2"
    (child2 / ".git").mkdir(parents=True)
    assert _resolve_memory_root(twin, child2) == ((ws2 / "docs/adlc/memory").resolve(), "canonical")

    # Standalone git repo never climbs above its own .git when no workspace root above
    outer = tmp_path / "outer"
    (outer / "docs/adlc/memory/adr").mkdir(parents=True)
    inner = outer / "inner"
    (inner / ".git").mkdir(parents=True)
    (inner / "pkg").mkdir()
    assert _resolve_memory_root(twin, inner / "pkg") == (None, "none")


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_parse_frontmatter_edge_cases(twin):
    # No frontmatter
    fm, body = _parse_frontmatter(twin, "# Just markdown\nHello\n")
    assert fm == {}
    assert body == "# Just markdown\nHello\n"

    # Nested block maps, block list of maps, single quotes, comments, flow list
    raw = (
        "---\n"
        "okf_version: '0.3' # inline comment\n"
        "tags: [memory, okf, 'v0.3']\n"
        "generated:\n"
        "  by: \"adlc/memory-tools\"\n"
        "  at: \"2026-12-10T10:00:00Z\"\n"
        "verified:\n"
        "  - by: \"human:alice\"\n"
        "    at: \"2026-12-10T10:00:00Z\"\n"
        "---\n"
        "Content here\n"
    )
    fm, body = _parse_frontmatter(twin, raw)
    assert fm["okf_version"] == "0.3"
    assert isinstance(fm["okf_version"], str)
    assert fm["tags"] == ["memory", "okf", "v0.3"]
    assert fm["generated"] == {"by": "adlc/memory-tools", "at": "2026-12-10T10:00:00Z"}
    assert fm["verified"] == [{"by": "human:alice", "at": "2026-12-10T10:00:00Z"}]
    assert body == "Content here\n"
    # Exact timestamp equality (at == generated.at) counts as fresh
    assert _compute_trust_tier(twin, raw) == "human-reviewed"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_compute_trust_tier_unverified_and_no_generated(twin):
    assert _compute_trust_tier(twin, "---\n---\n") == "unverified"
    assert _compute_trust_tier(
        twin,
        '---\ngenerated: { by: "bot", at: "2026-12-10T10:00:00Z" }\n'
        'verified:\n  - { by: "human:lior", at: "2026-12-09T23:59:59Z" }\n---\n',
    ) == "unverified"
    assert _compute_trust_tier(
        twin,
        '---\nverified:\n  - { by: "team:platform", at: "2026-12-10T10:00:00Z" }\n---\n',
    ) == "unverified"
    assert _compute_trust_tier(
        twin,
        '---\nverified:\n  - { by: "human:lior", at: "2026-12-10T10:00:00Z" }\n---\n',
    ) == "human-reviewed"
    # Malformed generated.at must fail closed to "unverified"
    assert _compute_trust_tier(
        twin,
        '---\ngenerated: { by: "bot", at: "invalid" }\n'
        'verified:\n  - { by: "human:lior", at: "2026-12-10T10:00:00Z" }\n---\n',
    ) == "unverified"
    assert _compute_trust_tier(
        twin,
        '---\ngenerated: { by: "bot", at: "" }\n'
        'verified:\n  - { by: "human:lior" }\n---\n',
    ) == "unverified"


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_resolve_okf_path_edge_cases(tmp_path, twin):
    bundle = tmp_path / "docs/adlc/memory"
    target = bundle / "adr/knowledge-plane/ADR-okf.md"
    target.parent.mkdir(parents=True)
    target.write_text("---\ntype: ADR\n---\n")
    dotted_target = bundle / "adr/okf-v0.3-migration.md"
    dotted_target.write_text("---\ntype: ADR\n---\n")
    dotted_id_target = bundle / "adr/ADR-1.2.md"
    dotted_id_target.write_text("---\ntype: ADR\n---\n")
    (bundle / "subsystems.yml").write_text("subsystems:\n  - knowledge-plane\n")
    src = bundle / "pdr/system/PDR-x.md"
    src.parent.mkdir(parents=True)
    src.write_text("---\ntype: PDR\n---\n")
    outside = tmp_path / "secret.md"
    outside.write_text("outside\n")

    # Relative path from source_file.parent works in v0.3
    assert _resolve_okf_path(twin, "../../adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") == target.resolve()
    # Wikilink with alias, fragment, explicit extension, and dots in filename stem
    assert _resolve_okf_path(twin, "[[adr/knowledge-plane/ADR-okf|OKF ADR]]", src, bundle, "0.3") == target.resolve()
    assert _resolve_okf_path(twin, "[[adr/knowledge-plane/ADR-okf#context]]", src, bundle, "0.3") == target.resolve()
    assert _resolve_okf_path(twin, "[[subsystems.yml]]", src, bundle, "0.3") == (bundle / "subsystems.yml").resolve()
    assert _resolve_okf_path(twin, "[[adr/okf-v0.3-migration]]", src, bundle, "0.3") == dotted_target.resolve()
    assert _resolve_okf_path(twin, "[[adr/ADR-1.2]]", src, bundle, "0.3") == dotted_id_target.resolve()
    # v0.1 and None also fall back to bundle_root (§12.1)
    assert _resolve_okf_path(twin, "adr/knowledge-plane/ADR-okf.md", src, bundle, "0.1") == target.resolve()
    assert _resolve_okf_path(twin, "adr/knowledge-plane/ADR-okf.md", src, bundle, None) == target.resolve()
    # Traversal outside bundle_root and external URLs return None
    assert _resolve_okf_path(twin, "../../../../secret.md", src, bundle, "0.3") is None
    assert _resolve_okf_path(twin, "https://example.com/foo.md", src, bundle, "0.3") is None


@pytest.mark.parametrize("twin", ["sh", "ps1"])
def test_load_subsystems_formats(tmp_path, twin):
    bundle = tmp_path / "docs/adlc/memory"
    bundle.mkdir(parents=True)
    assert _load_subsystems(twin, bundle) == []

    # List of strings under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  - knowledge-plane\n  - factory-runtime\n", encoding="utf-8"
    )
    assert _load_subsystems(twin, bundle) == ["knowledge-plane", "factory-runtime"]

    # List of objects under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  - name: knowledge-plane\n    owner: platform\n  - slug: agent-harness\n",
        encoding="utf-8",
    )
    assert _load_subsystems(twin, bundle) == ["knowledge-plane", "agent-harness"]

    # Mapping under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  knowledge-plane:\n    description: Memory\n  cli:\n    description: CLI\n",
        encoding="utf-8",
    )
    assert _load_subsystems(twin, bundle) == ["knowledge-plane", "cli"]
