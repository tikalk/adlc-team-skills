#!/usr/bin/env pwsh
# settle-mission.ps1 — decide the terminal lifecycle of a mission from the
# merge state of every MR/PR in its completion record (PowerShell twin of
# bash/settle-mission.sh; ADR "A multi-PR mission is done only when every
# mr_urls entry merges"). One behavior, two platform scripts: the decision is
# the same script text as SETTLE_JS in the bash twin, run by node. Input,
# output and cases are documented in the bash twin and pinned by
# tests/unit/test_settle_mission.py, which runs both twins.
#
# Usage:
#   settle-mission.ps1 <payload.json>
#   ... | settle-mission.ps1          # payload on stdin

$ErrorActionPreference = 'Stop'

function Die([string]$Message) {
    [Console]::Error.WriteLine("settle-mission: $Message")
    exit 2
}

if ($args.Count -eq 1 -and ($args[0] -eq '-h' -or $args[0] -eq '--help')) {
    Write-Output 'settle-mission.ps1 <payload.json> | ... | settle-mission.ps1 — see bash/settle-mission.sh for input and output'
    exit 0
}
if ($args.Count -gt 1) { Die 'expected at most one payload JSON path (or payload on stdin)' }
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Die 'node is required' }

if ($args.Count -eq 1) {
    if (-not (Test-Path -LiteralPath $args[0] -PathType Leaf)) { Die "cannot read input: $($args[0])" }
    $raw = Get-Content -Raw -LiteralPath $args[0]
} else {
    $raw = [Console]::In.ReadToEnd()
}

# The same script text as SETTLE_JS in the bash twin.
$settleJs = @'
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
  // Combined rule (kanfil, adlc-workspace#263; port of chart 880b088):
  // the completion record wins when one exists; only with no record does
  // the close fall back to what closed the issue (last close event in
  // resource_state_events): done iff its source MR merged, or its commit
  // rode with a merged linked MR — else cancelled. Caller passes:
  //   close_context: { last_close_event: { source_merge_request_id, source_commit },
  //                    merged_mr_ids: [<id|iid>, ...] }
  const fallbackNoRecord = () => {
    const ctx = (p.close_context && typeof p.close_context === "object") ? p.close_context : null;
    const ev = (ctx && ctx.last_close_event && typeof ctx.last_close_event === "object") ? ctx.last_close_event : null;
    const mergedIds = (ctx && Array.isArray(ctx.merged_mr_ids))
      ? ctx.merged_mr_ids.map(x => String(x)) : [];
    if (ev !== null) {
      if (ev.source_merge_request_id !== null && ev.source_merge_request_id !== undefined
          && mergedIds.includes(String(ev.source_merge_request_id)))
        return out("done", "closed by merged MR " + ev.source_merge_request_id + " (no completion record)");
      if (typeof ev.source_commit === "string" && ev.source_commit.length > 0 && mergedIds.length > 0)
        return out("done", "close commit rode with merged MR (no completion record)");
    }
    return out("cancelled", "closed with no completion record");
  };
  if (rec === null || rec === undefined) {
    if (closing) return fallbackNoRecord();
    out(null, "no completion record yet");
  }
  if (typeof rec !== "object" || !Array.isArray(rec.mr_urls)) fail("record.mr_urls must be an array");
  const urls = [...new Set(rec.mr_urls.filter(u => typeof u === "string" && u))];
  if (!urls.length) {
    if (closing) return fallbackNoRecord();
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
'@

$raw | node -e $settleJs
exit $LASTEXITCODE
