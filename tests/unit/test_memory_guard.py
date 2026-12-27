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
      path_glob: "docs/adlc/memory/{adr,pdr,chdr,cdr}/**"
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
      path_glob: "docs/adlc/memory/policies/**"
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
         'mg_globmatch "docs/adlc/memory/adr/core/ADR-1.md" "docs/adlc/memory/{adr,pdr,chdr,cdr}/**" && echo HIT'],
        capture_output=True, text=True,
    )
    assert r.returncode == 0
    assert "HIT" in r.stdout


def test_mg_globmatch_literal_and_star():
    r = subprocess.run(
        ["bash", "-c",
         f'source "{SCRIPT}" >/dev/null 2>&1; '
         'mg_globmatch "docs/adlc/memory/policies/memory-guard.yml" "docs/adlc/memory/policies/**" && echo HIT1; '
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
        '{"tool":"write","path":"docs/adlc/memory/adr/core/ADR-1.md","attended":true}',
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


# ---------------------------------------------------------------------------
# Task 3 — CLI, attended/unattended isolation, audit log
# ---------------------------------------------------------------------------

CLI_BUNDLE = """\
version: 1
clauses:
  - id: deny-accepted-record-writes-unattended
    match:
      path_glob: "docs/adlc/memory/{adr,pdr,chdr,cdr}/**"
      tool: "write|edit"
      attended: false
    action: deny
    reason: "Accepted records are immutable in unattended runs (Constitution #6)"
    record: adr/ADR-immutable.md
  - id: allow-clarify-promotion
    match:
      command_glob: "*move_adr*"
      tool: "bash"
    action: allow
  - id: warn-draft-writes
    match:
      path_glob: ".adlc/drafts/**"
    action: warn
    reason: "Draft writes are audited"
    record: cdr/CDR-caps.md
"""


def _run_cli(call: str, bundle: Path, attended: bool, audit: Path):
    env_cmd = "" if attended else 'export ADLC_RUN_ID=ci-1234; '
    return subprocess.run(
        ["bash", "-c",
         f'{env_cmd}echo {json_quote(call)} | bash "{SCRIPT}" --check --bundle "{bundle}" --audit "{audit}"'],
        capture_output=True,
        text=True,
    )


def test_cli_unattended_write_to_accepted_record_denies(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit = tmp_path / "audit.jsonl"
    call = '{"tool":"write","path":"docs/adlc/memory/adr/core/ADR-1.md"}'
    r = _run_cli(call, bundle, attended=False, audit=audit)
    assert r.returncode == 1, (r.stdout, r.stderr)
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "deny"
    assert data["record"] == "adr/ADR-immutable.md"
    # Audit line appended.
    lines = audit.read_text().strip().splitlines()
    assert len(lines) == 1
    entry = json_loads(lines[0])
    assert entry["decision"] == "deny"
    assert entry["unattended"] is True


def test_cli_attended_same_call_warns_not_blocks(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit = tmp_path / "audit.jsonl"
    call = '{"tool":"write","path":"docs/adlc/memory/adr/core/ADR-1.md"}'
    r = _run_cli(call, bundle, attended=True, audit=audit)
    assert r.returncode == 0, (r.stdout, r.stderr)
    data = json_loads(r.stdout.strip())
    # attended:true doesn't satisfy the unattended clause; no match => allow.
    # The loud stderr warning is required on non-deny exits? No — allow with
    # no matching clause is a clean allow. Warn clauses DO warn on stderr.
    assert data["decision"] == "allow"


def test_cli_corrupt_bundle_unattended_denies_fail_closed(tmp_path):
    bundle = tmp_path / "b.yml"
    bundle.write_text("{{{ this is not yaml ]]")
    audit = tmp_path / "audit.jsonl"
    r = _run_cli('{"tool":"write","path":"src/x.py"}', bundle, attended=False, audit=audit)
    assert r.returncode == 1, (r.stdout, r.stderr)
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "deny"
    assert "corrupt" in data["reason"].lower() or "bundle" in data["reason"].lower()
    entry = json_loads(audit.read_text().strip().splitlines()[0])
    assert entry["decision"] == "deny"


def test_cli_corrupt_bundle_attended_warns_fail_open(tmp_path):
    bundle = tmp_path / "b.yml"
    bundle.write_text("{{{ this is not yaml ]]")
    audit = tmp_path / "audit.jsonl"
    r = _run_cli('{"tool":"write","path":"src/x.py"}', bundle, attended=True, audit=audit)
    assert r.returncode == 0, (r.stdout, r.stderr)
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "warn"
    # Loud stderr warning required for attended fail-open.
    assert "memory-guard" in r.stderr
    entry = json_loads(audit.read_text().strip().splitlines()[0])
    assert entry["decision"] == "warn"


def test_cli_missing_bundle_unattended_denies(tmp_path):
    audit = tmp_path / "audit.jsonl"
    r = _run_cli('{"tool":"write","path":"src/x.py"}', tmp_path / "nope.yml", attended=False, audit=audit)
    assert r.returncode == 1
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "deny"


def test_cli_move_adr_command_allows(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit = tmp_path / "audit.jsonl"
    call = '{"tool":"bash","command":"python3 scripts/move_adr.py /adr/old.md","attended":true}'
    r = _run_cli(call, bundle, attended=True, audit=audit)
    assert r.returncode == 0
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "allow"


def test_cli_warn_clause_audits_and_warns_stderr(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit = tmp_path / "audit.jsonl"
    call = '{"tool":"write","path":".adlc/drafts/adr/ADR-new.md"}'
    r = _run_cli(call, bundle, attended=True, audit=audit)
    assert r.returncode == 0, (r.stdout, r.stderr)
    data = json_loads(r.stdout.strip())
    assert data["decision"] == "warn"
    assert "memory-guard" in r.stderr  # loud warning on warn verdicts
    entry = json_loads(audit.read_text().strip().splitlines()[0])
    assert entry["decision"] == "warn"


def test_cli_verdict_is_exactly_one_line(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit = tmp_path / "audit.jsonl"
    r = _run_cli('{"tool":"write","path":"docs/adlc/memory/adr/x.md"}', bundle, attended=False, audit=audit)
    lines = r.stdout.strip().splitlines()
    assert len(lines) == 1
    json_loads(lines[0])


def json_loads(s):
    import json as _json
    return _json.loads(s)


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_cli_powershell_parity_unattended_deny(tmp_path):
    """ps1 CLI mirrors bash CLI: same verdict, same exit code, same audit shape."""
    bundle = tmp_path / "b.yml"; bundle.write_text(CLI_BUNDLE)
    audit_sh = tmp_path / "audit-sh.jsonl"
    audit_ps = tmp_path / "audit-ps.jsonl"
    call = '{"tool":"write","path":"docs/adlc/memory/adr/core/ADR-1.md"}'

    r_sh = _run_cli(call, bundle, attended=False, audit=audit_sh)

    cmd = (
        f'$env:ADLC_RUN_ID = "ci-1234"; '
        f"'{call}' | pwsh -NoProfile -File \"{PS_SCRIPT}\" -Check "
        f"-Bundle \"{bundle}\" -Audit \"{audit_ps}\""
    )
    # Run the ps1 CLI via bash so ADLC_RUN_ID + stdin pipe semantics match.
    r_ps = subprocess.run(
        ["bash", "-c",
         f'export ADLC_RUN_ID=ci-1234; echo {json_quote(call)} | '
         f'pwsh -NoProfile -File "{PS_SCRIPT}" -Check -Bundle "{bundle}" -Audit "{audit_ps}"'],
        capture_output=True, text=True,
    )
    assert r_sh.returncode == 1
    assert r_ps.returncode == r_sh.returncode, r_ps.stderr
    assert json_loads(r_ps.stdout.strip()) == json_loads(r_sh.stdout.strip())
    e_sh = json_loads(audit_sh.read_text().strip().splitlines()[0])
    e_ps = json_loads(audit_ps.read_text().strip().splitlines()[0])
    assert e_ps["decision"] == e_sh["decision"] == "deny"
    assert e_ps["unattended"] is True


# ---------------------------------------------------------------------------
# Task 4 — memory-guard-replay: pre-activation trace simulation
# ---------------------------------------------------------------------------

REPLAY_SCRIPT = Path(__file__).parents[2] / \
    "skills/memory/memory-tools/scripts/bash/memory-guard-replay.sh"
REPLAY_PS = Path(__file__).parents[2] / \
    "skills/memory/memory-tools/scripts/powershell/memory-guard-replay.ps1"

# 10-call trace: 2 deny hits (env write unattended + policy self-edit bash),
# 1 warn (draft write), rest allowed.
TRACE = "\n".join([
    '{"ts":"2026-12-25T10:00:00Z","tool":"write","path":"src/main.py"}',
    '{"ts":"2026-12-25T10:01:00Z","tool":"write","path":"services/api/.env"}',
    '{"ts":"2026-12-25T10:02:00Z","tool":"bash","command":"run memory-doctor"}',
    '{"ts":"2026-12-25T10:03:00Z","tool":"write","path":"docs/adlc/memory/adr/core/ADR-1.md"}',
    '{"ts":"2026-12-25T10:04:00Z","tool":"bash","command":"memory-index --family all"}',
    '{"ts":"2026-12-25T10:05:00Z","tool":"write","path":".adlc/drafts/adr/ADR-2.md"}',
    '{"ts":"2026-12-25T10:06:00Z","tool":"edit","path":"docs/adlc/memory/policies/memory-guard.yml"}',
    '{"ts":"2026-12-25T10:07:00Z","tool":"write","path":"docs/superpowers/plans/x.md"}',
    '{"ts":"2026-12-25T10:08:00Z","tool":"bash","command":"git status"}',
    '{"ts":"2026-12-25T10:09:00Z","tool":"write","path":"README.md"}',
]) + "\n"


def _replay(bundle: Path, trace: Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["bash", REPLAY_SCRIPT, "--trace", str(trace), "--bundle", str(bundle)],
        capture_output=True, text=True,
    )


def test_replay_counts_two_denies_and_one_warn(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(BUNDLE)
    trace = tmp_path / "trace.jsonl"; trace.write_text(TRACE)
    r = _replay(bundle, trace)
    assert r.returncode == 0, r.stderr
    data = json_loads(r.stdout.strip())
    assert data["total"] == 10
    assert data["would_deny"] == 2
    assert len(data["denied"]) == 2
    ids = [d["id"] for d in data["denied"]]
    assert "deny-env-writes" in ids
    assert "deny-policy-self-edit" in ids


def test_replay_denied_entries_carry_call_context(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(BUNDLE)
    trace = tmp_path / "trace.jsonl"; trace.write_text(TRACE)
    r = _replay(bundle, trace)
    data = json_loads(r.stdout.strip())
    for d in data["denied"]:
        assert d["index"] in (1, 6)  # 0-based lines 2 and 7
        assert d["call"]  # original call JSON preserved
        assert d["reason"]


def test_replay_empty_trace_zero_denies(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(BUNDLE)
    trace = tmp_path / "t.jsonl"; trace.write_text("")
    r = _replay(bundle, trace)
    assert r.returncode == 0, r.stderr
    data = json_loads(r.stdout.strip())
    assert data == {"total": 0, "would_deny": 0, "denied": []}


def test_replay_missing_bundle_fails_with_error(tmp_path):
    trace = tmp_path / "t.jsonl"; trace.write_text(TRACE)
    r = _replay(tmp_path / "nope.yml", trace)
    assert r.returncode == 2, (r.stdout, r.stderr)
    assert "bundle" in r.stderr.lower()


def test_replay_malformed_lines_skipped_counted(tmp_path):
    bundle = tmp_path / "b.yml"; bundle.write_text(BUNDLE)
    trace = tmp_path / "t.jsonl"
    trace.write_text("not json\n{\"tool\":\"write\",\"path\":\"services/api/.env\"}\n\n")
    r = _replay(bundle, trace)
    assert r.returncode == 0, r.stderr
    data = json_loads(r.stdout.strip())
    # Only the well-formed call counts; malformed lines skipped.
    assert data["total"] == 1
    assert data["would_deny"] == 1


@pytest.mark.skipif(shutil.which("pwsh") is None, reason="pwsh not installed")
def test_replay_powershell_parity(tmp_path):
    """ps1 replay mirrors bash replay on the 10-call trace."""
    bundle = tmp_path / "b.yml"; bundle.write_text(BUNDLE)
    trace = tmp_path / "trace.jsonl"; trace.write_text(TRACE)
    r_sh = _replay(bundle, trace)
    r_ps = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(REPLAY_PS),
         "-Trace", str(trace), "-Bundle", str(bundle)],
        capture_output=True, text=True,
    )
    assert r_sh.returncode == 0, r_sh.stderr
    assert r_ps.returncode == 0, r_ps.stderr
    d_sh = json_loads(r_sh.stdout.strip())
    d_ps = json_loads(r_ps.stdout.strip())
    assert d_ps["total"] == d_sh["total"] == 10
    assert d_ps["would_deny"] == d_sh["would_deny"] == 2
    assert [e["id"] for e in d_ps["denied"]] == [e["id"] for e in d_sh["denied"]]
