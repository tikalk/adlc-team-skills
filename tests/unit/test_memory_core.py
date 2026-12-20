from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/lib"))
import memory_core as mc


def test_resolve_memory_root_prefers_canonical_over_transition_and_legacy(tmp_path):
    (tmp_path / ".git").mkdir()
    (tmp_path / ".adlc/memory/adr").mkdir(parents=True)
    (tmp_path / "docs/adlc/memory/adr").mkdir(parents=True)
    assert mc.resolve_memory_root(tmp_path) == (tmp_path / "docs/adlc/memory", "transition")
    (tmp_path / "docs/memory/adr").mkdir(parents=True)
    assert mc.resolve_memory_root(tmp_path) == (tmp_path / "docs/memory", "canonical")


def test_memory_core_yaml_and_okf03_trust():
    raw = (
        '---\n'
        'okf_version: "0.3"\n'
        'type: ADR\n'
        'title: "Colon: allowed in title"\n'
        'generated: { by: "adlc/memory-tools", at: "2026-12-10T10:00:00Z" }\n'
        'verified:\n'
        '  - { by: "human:lior", at: "2026-12-01T09:00:00Z" }\n'
        '  - { by: "process:ci-lint", at: "2026-12-10T11:00:00Z" }\n'
        '---\nBody\n'
    )
    fm, body = mc.parse_frontmatter(raw)
    assert fm["okf_version"] == "0.3"
    assert isinstance(fm["okf_version"], str)
    assert fm["title"] == "Colon: allowed in title"
    assert mc.compute_trust_tier(fm) == "machine-confirmed"
    fm["verified"].append({"by": "team:platform", "at": "2026-12-11T00:00:00Z"})
    assert mc.compute_trust_tier(fm) == "machine-confirmed"
    fm["verified"].append({"by": "human:lior", "at": "2026-12-12T00:00:00Z"})
    assert mc.compute_trust_tier(fm) == "human-reviewed"


def test_resolve_okf_path_v03_and_v02_fallback(tmp_path):
    bundle = tmp_path / "docs/memory"
    target = bundle / "adr/knowledge-plane/ADR-okf.md"
    target.parent.mkdir(parents=True)
    target.write_text("---\ntype: ADR\n---\n")
    src = bundle / "pdr/system/PDR-x.md"
    src.parent.mkdir(parents=True)
    src.write_text("---\ntype: PDR\n---\n")
    assert mc.resolve_okf_path("/adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") == target
    assert mc.resolve_okf_path("[[adr/knowledge-plane/ADR-okf]]", src, bundle, "0.3") == target
    assert mc.resolve_okf_path("adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") is None
    assert mc.resolve_okf_path("adr/knowledge-plane/ADR-okf.md", src, bundle, "0.2") == target


def test_resolve_memory_root_workspace_and_standalone_boundaries(tmp_path):
    # Legacy-only detection
    legacy_repo = tmp_path / "legacy"
    (legacy_repo / ".git").mkdir(parents=True)
    (legacy_repo / ".adlc/memory/pdr").mkdir(parents=True)
    assert mc.resolve_memory_root(legacy_repo) == (legacy_repo / ".adlc/memory", "legacy")

    # Workspace fallback via .gitmodules
    ws = tmp_path / "ws"
    (ws / ".git").mkdir(parents=True)
    (ws / ".gitmodules").write_text('[submodule "child"]\n', encoding="utf-8")
    (ws / "docs/memory").mkdir(parents=True)
    (ws / "docs/memory/index.md").write_text('---\nokf_version: "0.3"\n---\n', encoding="utf-8")
    child = ws / "child"
    (child / ".git").mkdir(parents=True)
    (child / ".adlc/memory/evals").mkdir(parents=True)  # non-decision content, not a marker
    (child / "src").mkdir()
    assert mc.resolve_memory_root(child / "src") == (ws / "docs/memory", "canonical")

    # Child opt-in beats workspace
    (child / "docs/memory/chdr").mkdir(parents=True)
    assert mc.resolve_memory_root(child / "src") == (child / "docs/memory", "canonical")

    # Workspace fallback via .adlc/workspace.yml (no .gitmodules)
    ws2 = tmp_path / "ws2"
    (ws2 / ".adlc").mkdir(parents=True)
    (ws2 / ".adlc/workspace.yml").write_text("name: ws2\n", encoding="utf-8")
    (ws2 / "docs/memory/adr").mkdir(parents=True)
    child2 = ws2 / "child2"
    (child2 / ".git").mkdir(parents=True)
    assert mc.resolve_memory_root(child2) == (ws2 / "docs/memory", "canonical")

    # Standalone git repo never climbs above its own .git when no workspace root above
    outer = tmp_path / "outer"
    (outer / "docs/memory/adr").mkdir(parents=True)
    inner = outer / "inner"
    (inner / ".git").mkdir(parents=True)
    (inner / "pkg").mkdir()
    assert mc.resolve_memory_root(inner / "pkg") == (None, "none")


def test_parse_frontmatter_edge_cases():
    # No frontmatter
    fm, body = mc.parse_frontmatter("# Just markdown\nHello\n")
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
    fm, body = mc.parse_frontmatter(raw)
    assert fm["okf_version"] == "0.3"
    assert isinstance(fm["okf_version"], str)
    assert fm["tags"] == ["memory", "okf", "v0.3"]
    assert fm["generated"] == {"by": "adlc/memory-tools", "at": "2026-12-10T10:00:00Z"}
    assert fm["verified"] == [{"by": "human:alice", "at": "2026-12-10T10:00:00Z"}]
    assert body == "Content here\n"
    # Exact timestamp equality (at == generated.at) counts as fresh
    assert mc.compute_trust_tier(fm) == "human-reviewed"


def test_compute_trust_tier_unverified_and_no_generated():
    assert mc.compute_trust_tier({}) == "unverified"
    assert mc.compute_trust_tier({
        "generated": {"by": "bot", "at": "2026-12-10T10:00:00Z"},
        "verified": [{"by": "human:lior", "at": "2026-12-09T23:59:59Z"}],
    }) == "unverified"
    assert mc.compute_trust_tier({
        "verified": [{"by": "team:platform", "at": "2026-12-10T10:00:00Z"}],
    }) == "unverified"
    assert mc.compute_trust_tier({
        "verified": [{"by": "human:lior", "at": "2026-12-10T10:00:00Z"}],
    }) == "human-reviewed"
    # Malformed generated.at must fail closed to "unverified"
    assert mc.compute_trust_tier({
        "generated": {"by": "bot", "at": "invalid"},
        "verified": [{"by": "human:lior", "at": "2026-12-10T10:00:00Z"}],
    }) == "unverified"
    assert mc.compute_trust_tier({
        "generated": {"by": "bot", "at": ""},
        "verified": [{"by": "human:lior"}],
    }) == "unverified"


def test_resolve_okf_path_edge_cases(tmp_path):
    bundle = tmp_path / "docs/memory"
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
    assert mc.resolve_okf_path("../../adr/knowledge-plane/ADR-okf.md", src, bundle, "0.3") == target
    # Wikilink with alias, fragment, explicit extension, and dots in filename stem
    assert mc.resolve_okf_path("[[adr/knowledge-plane/ADR-okf|OKF ADR]]", src, bundle, "0.3") == target
    assert mc.resolve_okf_path("[[adr/knowledge-plane/ADR-okf#context]]", src, bundle, "0.3") == target
    assert mc.resolve_okf_path("[[subsystems.yml]]", src, bundle, "0.3") == bundle / "subsystems.yml"
    assert mc.resolve_okf_path("[[adr/okf-v0.3-migration]]", src, bundle, "0.3") == dotted_target
    assert mc.resolve_okf_path("[[adr/ADR-1.2]]", src, bundle, "0.3") == dotted_id_target
    # v0.1 and None also fall back to bundle_root (§12.1)
    assert mc.resolve_okf_path("adr/knowledge-plane/ADR-okf.md", src, bundle, "0.1") == target
    assert mc.resolve_okf_path("adr/knowledge-plane/ADR-okf.md", src, bundle, None) == target
    # Traversal outside bundle_root and external URLs return None
    assert mc.resolve_okf_path("../../../../secret.md", src, bundle, "0.3") is None
    assert mc.resolve_okf_path("https://example.com/foo.md", src, bundle, "0.3") is None


def test_load_subsystems_formats(tmp_path):
    bundle = tmp_path / "docs/memory"
    bundle.mkdir(parents=True)
    assert mc.load_subsystems(bundle) == []

    # List of strings under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  - knowledge-plane\n  - factory-runtime\n", encoding="utf-8"
    )
    assert mc.load_subsystems(bundle) == ["knowledge-plane", "factory-runtime"]

    # List of objects under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  - name: knowledge-plane\n    owner: platform\n  - slug: agent-harness\n",
        encoding="utf-8",
    )
    assert mc.load_subsystems(bundle) == ["knowledge-plane", "agent-harness"]

    # Mapping under subsystems:
    (bundle / "subsystems.yml").write_text(
        "subsystems:\n  knowledge-plane:\n    description: Memory\n  cli:\n    description: CLI\n",
        encoding="utf-8",
    )
    assert mc.load_subsystems(bundle) == ["knowledge-plane", "cli"]

