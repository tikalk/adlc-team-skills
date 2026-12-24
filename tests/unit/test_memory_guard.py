"""Layer 5 Task 2 — memory-guard clause matcher core.

Contract 3 verdict grammar; matcher evaluates a tool call against the compiled
bundle. Precedence is allow > warn > deny across matching clauses. Brace
globs ({adr,pdr}/**) expand, never match literally.
"""

import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/bash/memory-guard.sh"
PS_SCRIPT = Path(__file__).parents[2] / "skills/memory/memory-tools/scripts/powershell/memory-guard.ps1"

BUNDLE = """\
# Compiled policy bundle — do not hand-edit (source of truth: x-adlc-policy frontmatter).
# Compiled by memory-index. mode lives in .hooks.json, never here (Contract 3).
# skipped (judgment-heavy, not mechanical): adr/ADR-policy-carrier.md\tunnamed-prose-clause
version: 1
clauses:
  - id: allow-clarify-promotion
    match:
      command_glob: "*move_adr*"
      tool: "bash"
    action: allow
  - id: allow-doctor-commands
    match:
      command_glob: "*memory-doctor*"
      tool: "bash"
    action: allow
  - id: deny-accepted-record-writes-unattended
    match:
      path_glob: "docs/memory/{adr,pdr,chdr,cdr}/**"
      tool: "write|edit"
      attended: false
    action: deny
    reason: "Accepted records are immutable in unattended runs (Constitution #6)"
    record: adr/ADR-immutable.md
  - id: deny-env-writes
    match:
      path_glob: "**/*.env"
      tool: "write|edit"
    action: deny
    reason: "Secret files never pass through the agent loop"
    record: adr/ADR-policy-carrier.md
  - id: deny-policy-self-edit
    match:
      path_glob: "docs/memory/policies/**"
      tool: "write|edit|bash"
    action: deny
    reason: "The compiled bundle is machine-only"
    record: adr/ADR-policy-carrier.md
  - id: warn-draft-writes
    match:
      path_glob: ".adlc/drafts/**"
    action: warn
    reason: "Draft writes are audited"
    record: cdr/CDR-caps.md
version: 1
"""


def mg_sh(call_json: str, bundle: Path, func: str = "mg_match") -> str:
    """Invoke a matcher function from memory-guard.sh with stdin JSON."""
    r = subprocess.run(
        ["bash", "-c",
         f'source "{SCRIPT}" >/dev/null 2>&1; {func} "$1" "$2"',
         "mg", call_json, str(bundle)],
        capture_output=True,
        text=True,
    )
    assert r.returncode == 0, r.stderr
    return r.stdout.strip()


def test_mg_globmatch_brace_expansion():
    r = subprocess.run(
        ["bash", "-c",
         f'source "{SCRIPT}" >/dev/null 2>&1; '
         'mg_globmatch "docs/memory/adr/core/ADR-1.md" "docs/memory/{adr,pdr,chdr,cdr}/**" && echo HIT'],
        capture_output=True, text=True,
    )
    assert r.returncode == 0
    assert "HIT" in r.stdout


def test_mg_globmatch_literal_and_star():
    r = subprocess.run(
        ["bash", "-c",
         f'source "{SCRIPT}" >/dev/null 2>&1; '
         'mg_globmatch "docs/memory/policies/memory-guard.yml" "docs/memory/policies/**" && echo HIT1; '
         'mg_globmatch "a/b/c.yml" "a/*/*.yml" && echo HIT2; '
         'mg_globmatch "a/b.yml" "a/*/*.yml" && echo HIT3'],
        capture_output=True, text=True,
    )
    assert "HIT1" in r.stdout
    assert "HIT2" in r.stdout
    assert "HIT3" not in r.stdout


def test_mg_match_deny_for_env_write(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    out = mg_sh('{"tool":"write","path":"services/api/.env"}', bundle)
    data = __import__("json").loads(out)
    assert data["decision"] == "deny"
    assert data["record"] == "adr/ADR-policy-carrier.md"
    assert data["reason"]


def test_mg_match_allow_overrides_deny_same_call(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    # bash call matches allow-clarify-promotion; no deny clause matches a bash
    # move_adr command. allow wins.
    out = mg_sh('{"tool":"bash","command":"bash skills/... move_adr /adr/x.md"}', bundle)
    data = __import__("json").loads(out)
    assert data["decision"] == "allow"


def test_mg_match_no_clause_allow_empty(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    out = mg_sh('{"tool":"write","path":"src/main.py"}', bundle)
    data = __import__("json").loads(out)
    assert data["decision"] == "allow"
    assert data["record"] == ""
    assert data["reason"] == ""


def test_mg_match_deny_plus_allow_precedence_allow(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    # A bash command that matches both an allow clause and no deny: allow wins.
    # Now a crafted command matching allow AND deny via path glob is impossible
    # in this bundle; pin precedence with a synthetic bundle instead.
    b2 = tmp_path / "b2.yml"
    b2.write_text(
        "version: 1\nclauses:\n"
        "  - id: deny-all-writes\n    match:\n      tool: \"write\"\n    action: deny\n"
        "    reason: \"no writes\"\n    record: adr/x.md\n"
        "  - id: allow-src-writes\n    match:\n      tool: \"write\"\n"
        "      path_glob: \"src/**\"\n    action: allow\n"
    )
    out = mg_sh('{"tool":"write","path":"src/main.py"}', b2)
    data = __import__("json").loads(out)
    assert data["decision"] == "allow"


def test_mg_match_warn_for_drafts(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    out = mg_sh('{"tool":"write","path":".adlc/drafts/adr/ADR-new.md"}', bundle)
    data = __import__("json").loads(out)
    assert data["decision"] == "warn"
    assert data["record"] == "cdr/CDR-caps.md"


def test_mg_match_attended_field_gates_clause(tmp_path):
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    # attended:true call: deny-accepted-record-writes-unattended must not fire.
    out = mg_sh(
        '{"tool":"write","path":"docs/memory/adr/core/ADR-1.md","attended":true}',
        bundle,
    )
    data = __import__("json").loads(out)
    assert data["decision"] == "allow"  # only warn-drafts doesn't match; nothing matches


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_mg_match_powershell_parity(tmp_path):
    """PowerShell twin reaches identical verdicts on the same calls."""
    bundle = tmp_path / "memory-guard.yml"
    bundle.write_text(BUNDLE)
    calls = [
        '{"tool":"write","path":"services/api/.env"}',
        '{"tool":"bash","command":"run move_adr now"}',
        '{"tool":"write","path":"src/main.py"}',
        '{"tool":"write","path":".adlc/drafts/adr/ADR-new.md"}',
    ]
    for call in calls:
        r_sh = subprocess.run(
            ["bash", "-c",
             f'source "{SCRIPT}" >/dev/null 2>&1; mg_match "$1" "$2"',
             "mg", call, str(bundle)],
            capture_output=True, text=True,
        )
        r_ps = subprocess.run(
            ["pwsh", "-NoProfile", "-Command",
             f'. "{PS_SCRIPT}" -SourceOnly; '
             f'Mg-Match -CallJson {json_quote(call)} -BundlePath "{bundle}" | Write-Output'],
            capture_output=True, text=True,
        )
        assert r_sh.returncode == 0, r_sh.stderr
        assert r_ps.returncode == 0, r_ps.stderr
        assert r_ps.stdout.strip() == r_sh.stdout.strip(), f"parity mismatch for {call}"


def json_quote(s: str) -> str:
    return "'" + s.replace("'", "''") + "'"
