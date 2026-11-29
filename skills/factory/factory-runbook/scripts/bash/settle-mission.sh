#!/usr/bin/env bash
# settle-mission.sh — decide the terminal lifecycle of a mission from the merge
# state of every MR/PR in its completion record (ADR "A multi-PR mission is
# done only when every mr_urls entry merges"; PowerShell twin:
# ../powershell/settle-mission.ps1).
#
# Why: adlc-workspace#36 had four MRs on two hosts. No close keyword fired,
# so it sat in `validation` for two days with everything shipped; a manual
# close then got it labeled `cancelled`. The label followed close keywords
# and merge order, not what merged. The three writers of lifecycle rows 9
# and 10 — factory-orchestrator completion, factory-review babysit and the
# lane close Sensor — ask this one function instead.
#
# Pure computation: the caller reads the completion record's `mr_urls`
# marker and asks each host for the merge state; this answers which label to
# set and what else to do. It makes no tracker or git call.
#
# Usage:
#   settle-mission.sh <payload.json>
#   ... | settle-mission.sh          # payload on stdin
#
# Input (JSON):
#   event   "merge" (an entry merged, or a babysit pass) | "close" (the issue closed)
#   record  null when the issue has no completion record, else
#           { "mr_urls": ["<url>", ...] }   (from the factory-mission:mr_urls marker)
#   mrs     { "<url>": { "state": "merged|open|closed",
#                        "kind": "code|child|pointer-bump",
#                        "merged_sha": "<sha>"            (merged entries)
#                        "submodule_path": "<path>" } }   (child entries)
#           kind: child = an MR in a workspace child repo; pointer-bump = the
#           workspace MR that moves submodule pointers; code = anything else.
#
# Output (JSON on stdout):
#   label          "done" | "validation" | "cancelled" | null (change nothing)
#   close_issue    true when the issue must be closed (it is still open)
#   reopen_issue   true when a close came too early (work still in flight)
#   pointer_bump   null, or { "submodules": [{ "path", "sha" }] } — open the
#                  pointer-bump MR at these merged SHAs and append it to mr_urls
#   reason         one line for the lifecycle note
#
# The cases are pinned by tests/unit/test_settle_mission.py, which runs both
# twins. Exit codes: 0 decided; 2 usage error or invalid payload.
set -euo pipefail

die() { echo "settle-mission: $*" >&2; exit 2; }

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  sed -n '2,46p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi
[ $# -le 1 ] || die "expected at most one payload JSON path (or payload on stdin)"
command -v node >/dev/null 2>&1 || die "node is required"

if [ $# -eq 1 ]; then
  [ -r "$1" ] || die "cannot read input: $1"
  payload="$(cat "$1")"
else
  payload="$(cat)"
fi

SETTLE_JS='
let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
  const fail = m => { process.stderr.write("settle-mission: " + m + "\n"); process.exit(2); };
  let p;
  try { p = JSON.parse(s); } catch (e) { fail("invalid payload JSON"); }
  if (!p || typeof p !== "object" || Array.isArray(p)) fail("expected a JSON object payload");
  if (!["merge", "close"].includes(p.event)) fail("event must be merge or close");
  const out = (label, reason, extra) => {
    process.stdout.write(JSON.stringify(Object.assign(
      { label, close_issue: false, reopen_issue: false, pointer_bump: null, reason }, extra || {})) + "\n");
    process.exit(0);
  };
  const closing = p.event === "close";
  const rec = p.record;
  if (rec === null || rec === undefined) {
    if (closing) out("cancelled", "closed with no completion record");
    out(null, "no completion record yet");
  }
  if (typeof rec !== "object" || !Array.isArray(rec.mr_urls)) fail("record.mr_urls must be an array");
  const urls = [...new Set(rec.mr_urls.filter(u => typeof u === "string" && u))];
  if (!urls.length) {
    if (closing) out("cancelled", "closed and the completion record lists no MR");
    out(null, "the completion record lists no MR");
  }
  const mrs = (p.mrs && typeof p.mrs === "object") ? p.mrs : {};
  const entries = urls.map(url => Object.assign({ url }, mrs[url] || {}));
  const unknown = entries.filter(e => !["merged", "open", "closed"].includes(e.state));
  if (unknown.length) out(null, "merge state unknown for " + unknown.map(e => e.url).join(", "));
  const merged = entries.filter(e => e.state === "merged");
  const open = entries.filter(e => e.state === "open");
  const dropped = entries.filter(e => e.state === "closed");

  if (merged.length === entries.length) {
    const children = entries.filter(e => e.kind === "child");
    const bumped = entries.some(e => e.kind === "pointer-bump");
    if (children.length && !bumped) {
      const noSha = children.filter(e => !e.merged_sha || !e.submodule_path);
      if (noSha.length) out(null, "merged SHA or submodule path unknown for " + noSha.map(e => e.url).join(", "));
      out("validation", "every child MR merged; the workspace pointer bump is next", {
        reopen_issue: closing,
        pointer_bump: { submodules: children.map(e => ({ path: e.submodule_path, sha: e.merged_sha })) },
      });
    }
    out("done", "every mr_urls entry merged (" + entries.length + ")", { close_issue: !closing });
  }
  if (closing) {
    if (dropped.length) out("cancelled", "closed; not merged: " + dropped.map(e => e.url).join(", "));
    if (!merged.length) out("cancelled", "closed before any MR merged");
    out("validation", "closed early; still open: " + open.map(e => e.url).join(", "), { reopen_issue: true });
  }
  out("validation", merged.length + " of " + entries.length + " merged; waiting on " +
    entries.filter(e => e.state !== "merged").map(e => e.url).join(", "));
});
'

printf '%s' "$payload" | node -e "$SETTLE_JS"
