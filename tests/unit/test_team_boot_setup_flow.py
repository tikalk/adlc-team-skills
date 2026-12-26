from pathlib import Path
import json
import subprocess
import pytest

ROOT = Path(__file__).parent.parent.parent
BOOT = (ROOT / "skills/team/team-boot/SKILL.md").read_text(encoding="utf-8")
DISCOVER = (ROOT / "skills/team/team-discover/SKILL.md").read_text(encoding="utf-8")
SETUP = (ROOT / "skills/team/team-setup/SKILL.md").read_text(encoding="utf-8")
BOOT_SH = (ROOT / "skills/team/team-boot/scripts/bash/boot.sh").read_text(encoding="utf-8")
BOOT_PS1 = (ROOT / "skills/team/team-boot/scripts/powershell/boot.ps1").read_text(encoding="utf-8")
HOOKS = (ROOT / ".hooks.json").read_text(encoding="utf-8")
RADAR_SH = (ROOT / "skills/tech-radar/tech-radar-boot/scripts/bash/radar-search.sh").read_text(encoding="utf-8")
RADAR_PS1 = (ROOT / "skills/tech-radar/tech-radar-boot/scripts/powershell/radar-search.ps1").read_text(encoding="utf-8")
TECH_RADAR = (ROOT / "skills/tech-radar/tech-radar-boot/SKILL.md").read_text(encoding="utf-8")
# AGENTS.md is gitignored (machine-injected with local paths) — may not exist in CI.
_AGENTS_PATH = ROOT / "AGENTS.md"
AGENTS = _AGENTS_PATH.read_text(encoding="utf-8") if _AGENTS_PATH.exists() else ""


def test_team_boot_has_scripts_frontmatter():
    """team-boot must declare scripts: so the dispatcher runs the script path."""
    assert "scripts:" in BOOT
    assert "sh: scripts/bash/boot.sh" in BOOT
    assert "ps: scripts/powershell/boot.ps1" in BOOT


def test_team_boot_script_files_exist():
    """Both boot.sh and boot.ps1 must exist."""
    assert (ROOT / "skills/team/team-boot/scripts/bash/boot.sh").exists()
    assert (ROOT / "skills/team/team-boot/scripts/powershell/boot.ps1").exists()


def test_team_boot_sh_is_executable():
    """boot.sh must have execute permission."""
    import os
    assert os.access(ROOT / "skills/team/team-boot/scripts/bash/boot.sh", os.X_OK)


def test_team_boot_sh_has_extremely_important_marker():
    """boot.sh must wrap output in EXTREMELY_IMPORTANT tags."""
    assert "<EXTREMELY_IMPORTANT>" in BOOT_SH
    assert "</EXTREMELY_IMPORTANT>" in BOOT_SH


def test_team_boot_ps1_has_extremely_important_marker():
    """boot.ps1 must wrap output in EXTREMELY_IMPORTANT tags."""
    assert "<EXTREMELY_IMPORTANT>" in BOOT_PS1
    assert "</EXTREMELY_IMPORTANT>" in BOOT_PS1


def test_team_boot_sh_lean_orientation():
    """boot.sh must output lean orientation, not full context."""
    assert "Constitution" in BOOT_SH
    assert "CDR Index" in BOOT_SH
    assert "Available Skills" in BOOT_SH
    assert "MCP Servers" in BOOT_SH
    assert "Every response MUST include" in BOOT_SH
    assert "Team Context & Decisions" in BOOT_SH
    # Should NOT cat full files
    assert "cat \"$TEAM_AI_DIRECTIVES/context_modules/constitution.md\"" not in BOOT_SH
    assert "cat \"$TEAM_AI_DIRECTIVES/.skills.json\"" not in BOOT_SH


def test_team_boot_ps1_lean_orientation():
    """boot.ps1 must output lean orientation, not full context."""
    assert "Constitution" in BOOT_PS1
    assert "CDR Index" in BOOT_PS1
    assert "Available Skills" in BOOT_PS1
    assert "Every response MUST include" in BOOT_PS1


def test_boot_sh_example_row_is_placeholder():
    """boot.sh Team Context example row must be a placeholder, not a real CDR ID.

    A real example row (e.g. CDR-2026-003) anchors the model to cargo-cult that
    specific CDR into every response instead of searching for a genuine match.
    """
    assert "CDR-2026-003 | Cloud-Native Platform Architect" not in BOOT_SH
    assert "CDR-YYYY-NNN" in BOOT_SH


def test_boot_sh_context_contract_integrity():
    """boot.sh must enforce counts-line integrity, canonical heading, and exploration guidance."""
    # J must equal row count (prevents "1 matched" copy-paste with a 2-row table)
    assert "J MUST equal the number of rows" in BOOT_SH
    # Canonical heading standardizes the section across models
    assert "## Team Context & Decisions" in BOOT_SH
    # Exploration efficiency guidance
    assert "targeted file searches" in BOOT_SH


def test_boot_ps1_example_row_is_placeholder():
    """boot.ps1 Team Context example row must be a placeholder, not a real CDR ID."""
    assert "CDR-2026-003 | Cloud-Native Platform Architect" not in BOOT_PS1
    assert "CDR-YYYY-NNN" in BOOT_PS1


def test_boot_ps1_context_contract_integrity():
    """boot.ps1 must enforce counts-line integrity, canonical heading, and exploration guidance."""
    assert "J MUST equal the number of rows" in BOOT_PS1
    assert "## Team Context & Decisions" in BOOT_PS1
    assert "targeted file searches" in BOOT_PS1


def test_boot_sh_class_boots_catalog():
    """boot.sh must surface the Class Boots catalog instead of inline class indexes.

    The record classes (ADR/PDR/ChDR/CDR deep-dive) and tech selection load on
    demand through the class boots; team-boot injects only the always-relevant
    team context plus the catalog that routes to them.
    """
    assert "## Class Boots" in BOOT_SH
    for boot in ("architect-boot", "product-boot", "change-boot", "team-levelup", "tech-radar-boot"):
        assert boot in BOOT_SH
    # Class index paths are named in the catalog rows
    assert ".adlc/memory/adr/" in BOOT_SH
    assert ".adlc/memory/chdr.md" in BOOT_SH
    # Inline class index sections must be gone (moved to the class boots)
    assert "## PDR Index" not in BOOT_SH
    assert "## ADR Index" not in BOOT_SH
    assert "## ChDR Index" not in BOOT_SH


def test_boot_ps1_class_boots_catalog():
    """boot.ps1 must surface the same Class Boots catalog as boot.sh (parity)."""
    assert "## Class Boots" in BOOT_PS1
    for boot in ("architect-boot", "product-boot", "change-boot", "team-levelup", "tech-radar-boot"):
        assert boot in BOOT_PS1
    assert "## PDR Index" not in BOOT_PS1
    assert "## ADR Index" not in BOOT_PS1
    assert "## ChDR Index" not in BOOT_PS1


def test_boot_scope_line_covers_all_record_classes():
    """The scope line reports the whole always-available inventory, not only CDRs.

    Counts are cheap globs (no content loading), so naming ADR/PDR/ChDR/evals
    does not break progressive disclosure. J = section-1 row count.
    """
    assert "Scope:" in BOOT_SH
    for token in ("CDRs ·", "ADRs ·", "PDRs ·", "ChDRs ·", "evals ·", "skills", "J rows shown"):
        assert token in BOOT_SH, f"scope line missing {token}"
    for var in ("$CDR_COUNT", "$ADR_COUNT", "$PDR_COUNT", "$CHDR_COUNT", "$EVAL_COUNT", "$SKILL_TOTAL"):
        assert var in BOOT_SH, f"scope counter {var} missing"
    assert "Scope:" in BOOT_PS1
    for var in ("$CdrCount", "$AdrCount", "$PdrCount", "$ChdrCount", "$EvalCount", "$SkillTotal"):
        assert var in BOOT_PS1, f"scope counter {var} missing"
    # unified 6-col tables at every emission site
    for source in (BOOT_SH, BOOT_PS1):
        assert "| ID | Name | Type | Rel | Status | Clarify |" in source
    # consolidated pending table; no per-class pending sections
    assert "## Pending Decisions" in BOOT_SH
    for old in ("## Pending ADRs", "## Pending PDRs", "## Pending ChDRs", "## Pending CDRs", "## Pending EVALs"):
        assert old not in BOOT_SH, f"stale per-class block: {old}"


def test_boot_sh_compact_decision_capture():
    """boot.sh must keep compact decision-capture triggers + the ledger contract."""
    assert "## Decision Capture" in BOOT_SH
    assert "/architect-clarify" in BOOT_SH
    assert "/product-clarify" in BOOT_SH
    assert "/team-levelup" in BOOT_SH
    assert "/change-clarify" in BOOT_SH
    assert "/evals-clarify" in BOOT_SH
    assert "Team Context & Decisions" in BOOT_SH
    assert "Unrecorded: N pending" in BOOT_SH
    assert "Unclarified: M captured drafts" in BOOT_SH
    assert "task-list todo" in BOOT_SH
    assert "trailing todo" in BOOT_SH
    assert "Unrecorded: 0 pending" in BOOT_SH


def test_boot_ps1_compact_decision_capture():
    """boot.ps1 must keep compact decision-capture triggers + the ledger contract (parity)."""
    assert "## Decision Capture" in BOOT_PS1
    assert "/architect-clarify" in BOOT_PS1
    assert "/team-levelup" in BOOT_PS1
    assert "Team Context & Decisions" in BOOT_PS1
    assert "Unrecorded: N pending" in BOOT_PS1
    assert "Unclarified: M captured drafts" in BOOT_PS1
    assert "task-list todo" in BOOT_PS1
    assert "trailing todo" in BOOT_PS1
    assert "Unrecorded: 0 pending" in BOOT_PS1


def _ledger_todo_surfaces():
    """Every surface that carries the Session Decision Ledger contract."""
    return {
        "boot.sh": BOOT_SH,
        "boot.ps1": BOOT_PS1,
        "team-boot SKILL.md": BOOT,
        "team-boot decision-capture.md": (ROOT / "skills/team/team-boot/references/decision-capture.md").read_text(encoding="utf-8"),
        "team-helpers.sh": (ROOT / "skills/team/team-setup/scripts/bash/team-helpers.sh").read_text(encoding="utf-8"),
        "team-helpers.ps1": (ROOT / "skills/team/team-setup/scripts/powershell/team-helpers.ps1").read_text(encoding="utf-8"),
        "architect-boot": (ROOT / "skills/architect/architect-boot/SKILL.md").read_text(encoding="utf-8"),
        "product-boot": (ROOT / "skills/product/product-boot/SKILL.md").read_text(encoding="utf-8"),
        "change-boot": (ROOT / "skills/change/change-boot/SKILL.md").read_text(encoding="utf-8"),
        "tech-radar-boot": TECH_RADAR,
        "team-levelup": (ROOT / "skills/team/team-levelup/SKILL.md").read_text(encoding="utf-8"),
        "post-setup-agents.md": (
            ROOT / "skills/team/team-setup/references/post-setup-agents.md"
        ).read_text(encoding="utf-8"),
    }


def test_ledger_todo_contract_on_all_surfaces():
    """The ledger→todo contract must appear on every decision-capture surface.

    PR #40 shipped the per-decision task-list todo + trailing ledger-sweep
    only in the injected AGENTS.md managed section; the event-hook output
    and skill bodies must carry the same contract or agents on either
    surface drift apart.
    """
    for name, source in _ledger_todo_surfaces().items():
        assert "task-list todo" in source, f"{name}: missing task-list todo contract"
        assert "trailing todo" in source, f"{name}: missing trailing ledger-sweep todo"
        assert "Unrecorded: 0 pending" in source, f"{name}: missing sweep target"
        assert "Unclarified: 0 drafts" in source, f"{name}: missing unclarified-drafts target"
        assert "handed off" in source, f"{name}: missing handoff exit"
        assert "clarify prompt" in source, f"{name}: missing session-end clarify prompt"
        assert "execute skill" in source, f"{name}: handoff must allow a named execute-skill target"


def test_no_stale_inline_4col_ledger_grammar():
    """No ledger surface may regress to the 4-column inline ledger grammar."""
    for name, source in _ledger_todo_surfaces().items():
        assert "Decision | Type |" not in source, f"{name}: stale 4-col ledger grammar"
        assert "Captured? | Skill" not in source, f"{name}: stale 4-col ledger grammar"


def test_team_boot_sh_unconfigured_warns_user():
    """boot.sh unconfigured output must warn the user, not instruct the LLM."""
    assert "not configured" in BOOT_SH
    assert "/team-setup" in BOOT_SH
    assert "Invoke the team-setup skill" not in BOOT_SH
    assert "MANDATORY" not in BOOT_SH
    assert "Do NOT rationalize" not in BOOT_SH
    assert "Do not proceed" not in BOOT_SH


def test_team_boot_ps1_unconfigured_warns_user():
    """boot.ps1 unconfigured output must warn the user, not instruct the LLM."""
    assert "not configured" in BOOT_PS1
    assert "/team-setup" in BOOT_PS1
    assert "Invoke the team-setup skill" not in BOOT_PS1
    assert "MANDATORY" not in BOOT_PS1
    assert "Do NOT rationalize" not in BOOT_PS1


def test_team_boot_sh_extracts_init_options():
    """boot.sh must read .adlc/init-options.json and extract team_ai_directives."""
    assert ".adlc/init-options.json" in BOOT_SH
    assert "team_ai_directives" in BOOT_SH
    assert "grep" in BOOT_SH


def test_team_boot_sh_handles_unconfigured():
    """boot.sh must output guidance when init-options.json is missing."""
    assert "Team AI directives not configured" in BOOT_SH
    assert "team-setup" in BOOT_SH


def test_team_boot_sh_handles_null_optout():
    """boot.sh must silently exit on null marker (user opted out)."""
    assert "null" in BOOT_SH


def test_team_boot_sh_assembles_context():
    """boot.sh must assemble constitution, CDR index, skills, and MCP."""
    assert "constitution" in BOOT_SH
    assert "CDR" in BOOT_SH
    assert "skills.json" in BOOT_SH
    assert "mcp.json" in BOOT_SH


def test_team_boot_ps1_assembles_context():
    """boot.ps1 must assemble constitution, CDR index, skills, and MCP."""
    assert "constitution" in BOOT_PS1
    assert "CDR" in BOOT_PS1
    assert "skills.json" in BOOT_PS1 or "skillsPath" in BOOT_PS1
    assert "mcp.json" in BOOT_PS1 or "mcpPath" in BOOT_PS1


def test_team_boot_sh_extracts_cdr_index_only():
    """boot.sh must extract only CDR index entries (not body documentation)."""
    assert "awk" in BOOT_SH
    assert "CDR" in BOOT_SH


def test_team_boot_ps1_uses_convertfrom_json():
    """boot.ps1 must use native PowerShell JSON parsing."""
    assert "ConvertFrom-Json" in BOOT_PS1
    assert "node" not in BOOT_PS1


def test_team_boot_body_mentions_team_setup():
    """team-boot body must mention team-setup for unconfigured projects."""
    assert "team-setup" in BOOT


def test_team_boot_body_mentions_cdr_index():
    """team-boot body must mention CDR index."""
    assert "CDR index" in BOOT


def test_team_boot_body_no_anti_rationalization():
    """Anti-rationalization table is obsolete with event hook — must be removed."""
    assert "Common Rationalizations" not in BOOT
    assert "Red Flags" not in BOOT
    assert "MANDATORY in build mode" not in BOOT
    assert "Do NOT second-guess" not in BOOT


def test_team_boot_body_no_per_prompt_discovery():
    """Per-prompt discovery directive must be removed."""
    assert "every prompt" not in BOOT.lower()
    assert "no continuation exemption" not in BOOT.lower()
    assert "Step 4" not in BOOT


def test_team_discover_is_manual_only():
    """team-discover must be described as manual re-scan, not auto-invoked."""
    assert "manually" in DISCOVER.lower() or "manual" in DISCOVER.lower()
    assert "/team-discover" in DISCOVER


def test_team_discover_no_persistence_logic():
    """team-discover must not have persistence/delta/modes logic."""
    assert "team-context.md" not in DISCOVER
    assert "Persist" not in DISCOVER
    assert "delta" not in DISCOVER.lower()
    assert "no-write" not in DISCOVER


def test_team_discover_no_scripts_frontmatter():
    """team-discover must not have scripts: — it's body-path only."""
    assert "scripts:" not in DISCOVER


def test_team_setup_is_model_invocable():
    """team-setup must not disable model invocation so team-boot can self-install."""
    assert "disable-model-invocation: true" not in SETUP
    assert "Model-invoked by `team-boot`" in SETUP or "model-invoked by `team-boot`" in SETUP


def test_team_setup_decline_handling_documented():
    """team-setup must handle user decline with a session-scoped skip and a persistent opt-out marker."""
    assert "Decline Handling" in SETUP
    assert "team_ai_directives: null" in SETUP
    assert "session-scoped" in SETUP


def test_no_stale_parent_walk_remnants():
    """v0.16.3 removed the parent-directory walk-up; only the explicit 'Do NOT walk up' prohibition may remain."""
    assert "Do NOT walk up parent directories" in BOOT
    assert "up to 4" not in BOOT
    assert "Default fallback" not in BOOT


def test_hooks_json_no_user_prompt_submit():
    """.hooks.json must not have user_prompt_submit — injection events are session_start + session_compact."""
    assert "session_start" in HOOKS
    assert "user_prompt_submit" not in HOOKS


def test_hooks_json_declares_session_compact():
    """.hooks.json must declare session_compact → team-boot: the index must be
    re-injectable after harness compaction (the dedup guard lives in the
    generated plugin; this is the declaration side of the contract)."""
    import json
    manifest = json.loads(HOOKS)
    assert "session_start" in manifest["hooks"]
    compact = manifest["hooks"].get("session_compact")
    assert isinstance(compact, list) and compact, "session_compact must declare handlers"
    assert compact[0]["skill"] == "team-boot", "session_compact handler must be team-boot"
    assert compact[0].get("timeout", 60) <= 60


def test_hooks_json_only_team_boot():
    """.hooks.json handlers must be team-boot, team-levelup and factory-orchestrator only."""
    manifest = json.loads(HOOKS)
    handlers = {e["skill"] for entries in manifest["hooks"].values() for e in entries}
    assert handlers == {"team-boot", "team-levelup", "factory-orchestrator"}
    assert "team-discover" not in HOOKS


def test_agents_md_simplified():
    """AGENTS.md must not have anti-rationalization table or per-prompt discovery."""
    if not AGENTS:
        return  # AGENTS.md is gitignored — skip in CI
    assert "team-boot" in AGENTS
    assert "CDR" in AGENTS
    assert "Team Context & Decisions" in AGENTS
    assert "Every response MUST include" in AGENTS
    assert "_Searched" in AGENTS
    assert "Class Boots" in AGENTS
    assert "architect-boot" in AGENTS
    assert "tech-radar-boot" in AGENTS
    assert "Decision Capture" in AGENTS
    assert "Common Rationalizations" not in AGENTS
    assert "Anti-pattern" not in AGENTS
    assert "every message" not in AGENTS
    assert "First-Tool-Call Gate" not in AGENTS
    assert "CDR-2026-003 | Cloud-Native Platform Architect" not in AGENTS
    assert "CDR-YYYY-NNN" in AGENTS
    assert "## Team Context & Decisions" in AGENTS
    assert "J MUST equal the number of rows" in AGENTS


def test_boot_and_helpers_on_demand_table_and_rule_bodies():
    """Team Context table is emitted only when a record grounded the answer or
    a pending decision emerged; rule bodies are pulled on demand."""
    surfaces = {
        "boot.sh": (ROOT / "skills/team/team-boot/scripts/bash/boot.sh").read_text(encoding="utf-8"),
        "boot.ps1": (ROOT / "skills/team/team-boot/scripts/powershell/boot.ps1").read_text(encoding="utf-8"),
        "team-helpers.sh": (ROOT / "skills/team/team-setup/scripts/bash/team-helpers.sh").read_text(encoding="utf-8"),
        "team-helpers.ps1": (ROOT / "skills/team/team-setup/scripts/powershell/team-helpers.ps1").read_text(encoding="utf-8"),
    }
    for label, text in surfaces.items():
        lowered = text.lower()
        assert "grounded the answer" in lowered, f"{label}: missing grounded-answer condition"
        assert "pull rule bodies on demand" in lowered, f"{label}: missing on-demand rule-body rule"


def test_radar_search_sh_uses_jq():
    """radar-search.sh must use jq for JSON parsing, no Python."""
    assert "jq" in RADAR_SH
    assert "python3" not in RADAR_SH
    assert "python" not in RADAR_SH


def test_radar_search_ps1_uses_convertfrom_json():
    """radar-search.ps1 must use native PowerShell JSON parsing."""
    assert "ConvertFrom-Json" in RADAR_PS1


def test_radar_search_py_deleted():
    """radar-search.py must not exist (replaced by .sh/.ps1)."""
    assert not (ROOT / "skills/tech-radar/tech-radar-boot/scripts/radar-search.py").exists()
    # tech-radar-context was absorbed by tech-radar-boot — the old dir must be gone
    assert not (ROOT / "skills/tech-radar/tech-radar-context").exists()


def test_tech_radar_skill_references_sh_and_ps1():
    """tech-radar SKILL.md must reference .sh and .ps1, not .py."""
    assert "radar-search.sh" in TECH_RADAR
    assert "radar-search.ps1" in TECH_RADAR
    assert "radar-search.py" not in TECH_RADAR


def test_team_setup_no_python():
    """team-setup must not reference python3."""
    assert "python3" not in SETUP


# ---------------------------------------------------------------------------
# boot.sh jq robustness — graceful degradation on malformed .skills.json
# ---------------------------------------------------------------------------

def _setup_boot_sandbox(tmp_path, skills_json_content):
    """Create a minimal sandbox: init-options.json + team-ai-directives with
    a .skills.json whose content the caller controls. Returns the project
    root Path (cwd for boot.sh execution)."""
    directives = tmp_path / "directives"
    directives.mkdir()
    (directives / "context_modules").mkdir(parents=True)
    (directives / "context_modules" / "constitution.md").write_text(
        "1. Test Principle\n"
    )
    (directives / "CDR.md").write_text("# CDR\n\n| CDR-2026-001 | Rule | test |\n")
    (directives / ".skills.json").write_text(skills_json_content)
    (directives / ".mcp.json").write_text(json.dumps({"mcpServers": {}}))

    project = tmp_path / "project"
    project.mkdir()
    (project / ".adlc").mkdir()
    (project / ".adlc" / "init-options.json").write_text(
        json.dumps({"team_ai_directives": str(directives)})
    )
    return project


BOOT_SH_PATH = ROOT / "skills/team/team-boot/scripts/bash/boot.sh"

# The exact corruption that caused the production incident: a duplicate
# closing brace after the last external skill entry. jq exits 4 (parse
# error) but still emits partial stdout, which used to concatenate with
# the fallback "0" in $(jq || echo "0") and break the arithmetic.
_MALFORMED_DUPLICATE_BRACE = """{
  "default": ["skill-a", "skill-b"],
  "external": {
    "tech-radar-context": {
      "description": "test",
      "source": "https://example.com",
      "url": "https://example.com/SKILL.md"
    }
    }
  },
  "blocked": []
}
"""

_MALFORMED_TRUNCATED = '{"default": ["skill-a"], "external": {'

_MALFORMED_EMPTY = ""


@pytest.mark.requires_bash
def test_boot_sh_survives_malformed_skills_json_duplicate_brace(tmp_path):
    """boot.sh must exit 0 and render skills section even when .skills.json
    has a duplicate closing brace (the production incident scenario)."""
    project = _setup_boot_sandbox(tmp_path, _MALFORMED_DUPLICATE_BRACE)
    result = subprocess.run(
        ["bash", str(BOOT_SH_PATH)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert result.returncode == 0, f"boot.sh failed:\n{result.stderr}"
    assert "syntax error" not in result.stderr
    assert "syntax error" not in result.stdout
    assert "## Available Skills" in result.stdout
    assert "_Total:" in result.stdout


@pytest.mark.requires_bash
def test_boot_sh_survives_truncated_skills_json(tmp_path):
    """boot.sh must exit 0 on truncated JSON (jq emits nothing, exits 4)."""
    project = _setup_boot_sandbox(tmp_path, _MALFORMED_TRUNCATED)
    result = subprocess.run(
        ["bash", str(BOOT_SH_PATH)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert result.returncode == 0, f"boot.sh failed:\n{result.stderr}"
    assert "syntax error" not in result.stderr
    assert "## Available Skills" in result.stdout
    assert "_Total: 0 skills available." in result.stdout


@pytest.mark.requires_bash
def test_boot_sh_survives_empty_skills_json(tmp_path):
    """boot.sh must exit 0 on empty .skills.json file."""
    project = _setup_boot_sandbox(tmp_path, _MALFORMED_EMPTY)
    result = subprocess.run(
        ["bash", str(BOOT_SH_PATH)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert result.returncode == 0, f"boot.sh failed:\n{result.stderr}"
    assert "syntax error" not in result.stderr
    assert "_Total: 0 skills available." in result.stdout


@pytest.mark.requires_bash
def test_boot_sh_valid_skills_json_counts_correctly(tmp_path):
    """boot.sh must report correct skill count on valid .skills.json."""
    valid = json.dumps({
        "default": ["skill-a", "skill-b", "skill-c"],
        "external": {
            "ext-1": {"description": "external one"},
        },
        "blocked": [],
    })
    project = _setup_boot_sandbox(tmp_path, valid)
    result = subprocess.run(
        ["bash", str(BOOT_SH_PATH)],
        cwd=project,
        capture_output=True,
        text=True,
        timeout=10,
    )
    assert result.returncode == 0, f"boot.sh failed:\n{result.stderr}"
    assert "_Total: 4 skills available." in result.stdout


def test_boot_sh_no_fragile_jq_or_pattern():
    """boot.sh must NOT use the fragile $(jq ... || echo "0") pattern that
    concatenates partial jq output with the fallback on parse errors."""
    assert '|| echo "0"' not in BOOT_SH
    assert "|| echo '0'" not in BOOT_SH


def test_boot_sh_validates_skill_count_is_integer():
    """boot.sh must validate jq output is a pure integer before arithmetic."""
    assert "^[0-9]+$" in BOOT_SH


CONTRACT_FILES = [
    "skills/team/team-boot/scripts/bash/boot.sh",
    "skills/team/team-boot/scripts/powershell/boot.ps1",
    "skills/team/team-setup/scripts/bash/team-helpers.sh",
    "skills/team/team-setup/scripts/powershell/team-helpers.ps1",
]


def test_contract_does_not_prime_single_line_collapse():
    for rel in CONTRACT_FILES:
        text = (ROOT / rel).read_text(encoding="utf-8")
        assert "collapses into unrendered single-line markdown" not in text, rel
        assert "one table row per line" in text.lower(), rel
        assert "never a table header" in text.lower() or "no table" in text.lower(), rel
