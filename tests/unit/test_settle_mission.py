"""A multi-PR mission is done only when every mr_urls entry merges.

Evidence: adlc-workspace#36 had four MRs on two hosts (directives !37,
adlc-team-skills #203 on GitHub, workspace !179, pointer bump !187). No
close keyword fired, so the issue sat in `validation` for two days with all
of it merged; a manual close then got it labeled `cancelled` by the lane
close Sensor.

The ADR's Confirmation names five cases; each is a test below (i)-(v). Both
twins run every case (pwsh rows skip where pwsh is absent; CI runs them).
"""
import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent.parent
SCRIPTS = ROOT / "skills/factory/factory-runbook/scripts"
BASH = SCRIPTS / "bash/settle-mission.sh"
PWSH = SCRIPTS / "powershell/settle-mission.ps1"

TWINS = [
    pytest.param(["bash", str(BASH)], id="bash", marks=pytest.mark.requires_bash),
    pytest.param(["pwsh", "-NoProfile", "-File", str(PWSH)], id="pwsh",
                 marks=pytest.mark.skipif(shutil.which("pwsh") is None, reason="needs pwsh (CI runs it)")),
]

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="needs node")

DIRECTIVES = "https://gitlab.example.test/g/directives/-/merge_requests/37"
SKILLS = "https://github.com/o/skills/pull/203"
WORKSPACE = "https://gitlab.example.test/g/workspace/-/merge_requests/179"
BUMP = "https://gitlab.example.test/g/workspace/-/merge_requests/187"


def child(state, sha="a1b2c3d", path="tikal-team-ai-directives"):
    e = {"state": state, "kind": "child", "submodule_path": path}
    if state == "merged":
        e["merged_sha"] = sha
    return e


def settle(cmd, payload):
    r = subprocess.run(cmd, input=json.dumps(payload), capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


def p36(event, directives="merged", skills="merged", workspace="merged", bump=None):
    """The #36 shape: two child MRs, one workspace code MR, optionally the bump."""
    urls = [DIRECTIVES, SKILLS, WORKSPACE] + ([BUMP] if bump else [])
    mrs = {
        DIRECTIVES: child(directives, "d1rec7", "tikal-team-ai-directives"),
        SKILLS: child(skills, "5k111s", "adlc-team-skills"),
        WORKSPACE: {"state": workspace, "kind": "code"},
    }
    if bump:
        mrs[BUMP] = {"state": bump, "kind": "pointer-bump"}
    return {"event": event, "record": {"mr_urls": urls}, "mrs": mrs}


# (i) all merged, then a manual close → done (not cancelled, as #36 got)
@pytest.mark.parametrize("cmd", TWINS)
def test_i_all_merged_then_manual_close_is_done(cmd):
    out = settle(cmd, p36("close", bump="merged"))
    assert out["label"] == "done"
    assert out["close_issue"] is False and out["reopen_issue"] is False
    assert out["pointer_bump"] is None


@pytest.mark.parametrize("cmd", TWINS)
def test_last_merge_seen_by_babysit_is_done_and_closes_the_issue(cmd):
    out = settle(cmd, p36("merge", bump="merged"))
    assert out["label"] == "done" and out["close_issue"] is True


# (ii) the close-keyword MR merges first while another is open → stays validation
@pytest.mark.parametrize("cmd", TWINS)
def test_ii_first_merge_with_another_open_stays_validation(cmd):
    out = settle(cmd, p36("merge", skills="open", workspace="merged"))
    assert out["label"] == "validation"
    assert out["close_issue"] is False
    assert SKILLS in out["reason"]


@pytest.mark.parametrize("cmd", TWINS)
def test_ii_keyword_close_with_another_open_reopens_and_stays_validation(cmd):
    # The keyword on the workspace MR closed the issue; the GitHub PR is open.
    out = settle(cmd, p36("close", skills="open", workspace="merged"))
    assert out["label"] == "validation"
    assert out["reopen_issue"] is True


# (iii) close with an MR unmerged → cancelled
@pytest.mark.parametrize("cmd", TWINS)
def test_iii_close_with_an_mr_closed_unmerged_is_cancelled(cmd):
    out = settle(cmd, p36("close", skills="closed"))
    assert out["label"] == "cancelled"
    assert SKILLS in out["reason"]


@pytest.mark.parametrize("cmd", TWINS)
def test_iii_close_before_anything_merged_is_cancelled(cmd):
    out = settle(cmd, p36("close", directives="open", skills="open", workspace="open"))
    assert out["label"] == "cancelled"
    assert out["reopen_issue"] is False


# (iv) close with no completion record → cancelled (today's behaviour)
@pytest.mark.parametrize("cmd", TWINS)
def test_iv_close_with_no_completion_record_is_cancelled(cmd):
    out = settle(cmd, {"event": "close", "record": None, "mrs": {}})
    assert out["label"] == "cancelled"


@pytest.mark.parametrize("cmd", TWINS)
def test_iv_merge_with_no_completion_record_changes_nothing(cmd):
    out = settle(cmd, {"event": "merge", "record": None, "mrs": {}})
    assert out["label"] is None


# (v) last child merge → pointer bump at merged SHAs, appended before done
@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("event", ["merge", "close"])
def test_v_last_child_merge_opens_the_pointer_bump_at_merged_shas(cmd, event):
    out = settle(cmd, p36(event))
    assert out["label"] == "validation"
    assert out["pointer_bump"] == {"submodules": [
        {"path": "tikal-team-ai-directives", "sha": "d1rec7"},
        {"path": "adlc-team-skills", "sha": "5k111s"},
    ]}
    assert out["close_issue"] is False
    assert out["reopen_issue"] is (event == "close")


@pytest.mark.parametrize("cmd", TWINS)
def test_v_open_pointer_bump_keeps_validation(cmd):
    out = settle(cmd, p36("merge", bump="open"))
    assert out["label"] == "validation" and out["pointer_bump"] is None


@pytest.mark.parametrize("cmd", TWINS)
def test_v_child_without_merged_sha_decides_nothing(cmd):
    p = p36("merge")
    del p["mrs"][SKILLS]["merged_sha"]
    out = settle(cmd, p)
    assert out["label"] is None and out["pointer_bump"] is None


# A one-entry list is the plain `mr_url` case.
@pytest.mark.parametrize("cmd", TWINS)
def test_single_mr_url_merged_is_done(cmd):
    out = settle(cmd, {"event": "merge", "record": {"mr_urls": [WORKSPACE]},
                       "mrs": {WORKSPACE: {"state": "merged", "kind": "code"}}})
    assert out["label"] == "done" and out["close_issue"] is True


@pytest.mark.parametrize("cmd", TWINS)
def test_unknown_merge_state_never_cancels(cmd):
    out = settle(cmd, {"event": "close", "record": {"mr_urls": [WORKSPACE, SKILLS]},
                       "mrs": {WORKSPACE: {"state": "merged", "kind": "code"}}})
    assert out["label"] is None
    assert SKILLS in out["reason"]


@pytest.mark.parametrize("cmd", TWINS)
def test_record_with_no_mr_close_is_cancelled(cmd):
    out = settle(cmd, {"event": "close", "record": {"mr_urls": []}, "mrs": {}})
    assert out["label"] == "cancelled"


@pytest.mark.parametrize("cmd", TWINS)
@pytest.mark.parametrize("payload", ["not json", "[]", '{"event": "opened", "record": null}',
                                     '{"event": "close", "record": {"mr_urls": "x"}}'])
def test_invalid_payload_exits_2(cmd, payload):
    r = subprocess.run(cmd, input=payload, capture_output=True, text=True)
    assert r.returncode == 2
    assert r.stderr.startswith("settle-mission:")


def test_twins_run_the_same_decision_text():
    js_sh = BASH.read_text().split("SETTLE_JS='\n", 1)[1].split("\n'\n", 1)[0]
    js_ps = PWSH.read_text().split("$settleJs = @'\n", 1)[1].split("\n'@", 1)[0]
    assert js_sh == js_ps


# (vi) close with no completion record + close context (kanfil, adlc-workspace#263):
# combined rule — record wins when present; only with no record, fall back to
# what closed the issue (last close event in resource_state_events).
# Port of chart 880b088 into the skills script so Temporal/Coder get it too.
def close_no_record(close_event, merged_ids=()):
    return {"event": "close", "record": None, "mrs": {},
            "close_context": {"last_close_event": close_event,
                              "merged_mr_ids": list(merged_ids)}}


@pytest.mark.parametrize("cmd", TWINS)
def test_vi_close_by_merged_mr_with_no_record_is_done(cmd):
    # adlc-workspace#138 (#116): merged cross-project MR closed the issue.
    out = settle(cmd, close_no_record({"source_merge_request_id": 84}, [84]))
    assert out["label"] == "done"


@pytest.mark.parametrize("cmd", TWINS)
def test_vi_close_by_merged_commit_with_no_record_is_done(cmd):
    # source_commit rode with a merged linked MR.
    out = settle(cmd, close_no_record({"source_commit": "abc123"}, [84]))
    assert out["label"] == "done"


@pytest.mark.parametrize("cmd", TWINS)
def test_vi_hand_close_with_merged_mentions_stays_cancelled(cmd):
    # adlc-workspace#138 (#111): merged MRs only mention the issue;
    # the last close event carries no source MR/commit.
    out = settle(cmd, close_no_record(
        {"source_merge_request_id": None, "source_commit": None}, [19, 32]))
    assert out["label"] == "cancelled"


@pytest.mark.parametrize("cmd", TWINS)
def test_vi_no_record_no_context_stays_cancelled(cmd):
    out = settle(cmd, {"event": "close", "record": None, "mrs": {}})
    assert out["label"] == "cancelled"
