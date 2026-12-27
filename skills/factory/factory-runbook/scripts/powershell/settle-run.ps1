#!/usr/bin/env pwsh
# settle-run.ps1 — the run-end check for lifecycle row 8 (PowerShell twin of
# settle-run.sh; adlc-workspace#254). Every runner calls it once at run end
# (adlc-workspace#468); when it moves, its usage, exit codes and why it is
# never called from inside a mission: see the bash twin.
#
# Usage: settle-run.ps1 --run-status <succeeded|failed> --checks <passed|failed|none>
#          --since <ISO time> [--issue <group>/<project>#<iid>]

$ErrorActionPreference = 'Stop'
$script:ErrorView = 'ConciseView'

function Die([string]$Message) {
    [Console]::Error.WriteLine("settle-run: $Message")
    exit 2
}
# json <node-script> [args...] — node is the JSON engine (same as the bash twin).
function json([string]$Script, [string[]]$JArgs = @()) {
    if ($JArgs.Count -gt 0) { node -e $Script @JArgs } else { node -e $Script }
}

$issue = ''; $status = ''; $checks = ''; $since = ''
for ($i = 0; $i -lt $args.Count; $i += 2) {
    if ($i + 1 -ge $args.Count) { Die "missing value for $($args[$i])" }
    $value = $args[$i + 1]
    switch -CaseSensitive ([string]$args[$i]) {
        '--issue' { $issue = [string]$value }
        '--run-status' { $status = [string]$value }
        '--checks' { $checks = [string]$value }
        '--since' { $since = [string]$value }
        default { Die "unknown argument '$($args[$i])'" }
    }
}
if (@('succeeded', 'failed') -cnotcontains $status) { Die '--run-status must be succeeded or failed' }
if (@('passed', 'failed', 'none') -cnotcontains $checks) { Die '--checks must be passed, failed or none (none = this runner has no checks step)' }
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Die 'node is required' }
json 'process.exit(/^\d{4}-\d\d-\d\dT/.test(process.argv[1]) && Date.parse(process.argv[1]) ? 0 : 1)' @($since)
if ($LASTEXITCODE -ne 0) { Die '--since must be an ISO-8601 time' }
# A failing run takes edge 12 instead of edge 8.
$reason = ''
if ($checks -ceq 'failed') { $reason = 'checks-failed' }
if ($status -ceq 'failed') { $reason = 'step-failed' }

. (Join-Path $PSScriptRoot 'run-context.ps1')
if ($env:ADLC_RUN_ID -and -not ($env:ADLC_RUN_ID -cmatch '^[A-Za-z0-9][A-Za-z0-9._-]*\z')) { Die 'invalid ADLC_RUN_ID' }
$runId = if ($env:ADLC_RUN_ID) { $env:ADLC_RUN_ID } else { 'run-end' }
if (-not $issue) { $issue = [string]$env:ADLC_ISSUE_REF }
if (-not $issue) { Die '--issue <group>/<project>#<iid> is required (no issue in the run context)' }
if ($issue -like '*..*') { Die 'invalid --issue' }
if (-not ($issue -cmatch '^(([A-Za-z0-9_][A-Za-z0-9._-]*/)+([A-Za-z0-9_][A-Za-z0-9._-]*))#([0-9]+)\z')) {
    Die '--issue must be <group>/<project>#<iid>'
}
$project = $Matches[1]; $iid = $Matches[4]; $branch = "factory/mission/$($Matches[3])-$iid"

$provider = if ($env:ISSUE_PROVIDER) { $env:ISSUE_PROVIDER } else { 'gitlab' }
if ($provider -eq 'gitlab') {
    if (-not $env:GITLAB_HOST) { Die 'GITLAB_HOST is not set (the token is never sent to a guessed host)' }
    $glHost = ($env:GITLAB_HOST -replace '^https://', '').TrimEnd('/')
    $p = json 'console.log(encodeURIComponent(process.argv[1]))' @($project)
    $issueGet = "projects/$p/issues/$iid"
    $notesPath = "projects/$p/issues/$iid/notes"
    $notesGet = "${notesPath}?sort=desc&order_by=created_at&per_page=100"
    $mrsGet = "projects/$p/issues/$iid/related_merge_requests?per_page=100"
} elseif ($provider -eq 'github') {
    $issueGet = "repos/$project/issues/$iid"
    $notesPath = "repos/$project/issues/$iid/comments"
    $utc = json 'console.log(new Date(process.argv[1]).toISOString())' @($since)
    $notesGet = "${notesPath}?since=$utc&per_page=100"
    $mrsGet = "repos/$project/pulls?head=$($project.Split('/')[0]):$branch&state=all&per_page=100"
} else {
    Die "unsupported ISSUE_PROVIDER: $provider"
}
function Invoke-Api {
    if ($provider -eq 'gitlab') { $input | glab api --hostname $glHost @args } else { $input | gh api @args }
}

$issueFile = [System.IO.Path]::GetTempFileName()
$notesFile = [System.IO.Path]::GetTempFileName()
$mrsFile = [System.IO.Path]::GetTempFileName()

# Prints "move <noted|listed|unlisted> <done|recovery> <url>,<url>", "fail <noted|unnoted>"
# (a failing run on an issue still on `executing`), "stray <labels>" or "leave <reason>". The
# same script text as DECIDE_JS in the bash twin.
$decideJs = @'
const fs = require("fs");
const [issueFile, notesFile, mrsFile, since, branch, run, reason] = process.argv.slice(1);
// --paginate prints one JSON array per page, back to back.
const pages = f => {
  const s = fs.readFileSync(f, "utf8"), out = []; let depth = 0, inStr = false, esc = false, from = -1;
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (inStr) { if (esc) esc = false; else if (c === "\\") esc = true; else if (c === "\"") inStr = false; }
    else if (c === "\"") inStr = true;
    else if (c === "[" || c === "{") { if (!depth) from = i; depth++; }
    else if (c === "]" || c === "}") { if (!--depth) out.push(JSON.parse(s.slice(from, i + 1))); }
  }
  if (!out.length || !out.every(Array.isArray)) process.exit(2);
  return out.flat();
};
const issue = JSON.parse(fs.readFileSync(issueFile, "utf8"));
const states = ["intent", "spec-gated", "executing", "parked", "validation", "done", "cancelled"];
const labels = (issue.labels || []).map(l => typeof l === "string" ? l : l.name);
// A half-done move leaves the target of the edge beside `executing`; a retry must finish it.
const target = reason === "-" ? "validation" : "spec-gated";
const on = labels.filter(l => states.includes(l) && l !== target).join(",");
const when = n => Date.parse(n.created_at || "") || 0;
const notes = pages(notesFile);
const fresh = notes.filter(n => when(n) >= Date.parse(since));
const record = fresh
  .filter(n => /<!--\s*(factory-mission:step=complete|factory-run:ended)\s/.test(n.body || ""))
  .sort((a, b) => when(b) - when(a) || (b.id || 0) - (a.id || 0))[0];
const stopped = record && /<!--\s*factory-run:ended\s|<!--\s*factory-mission:step=complete\s[^>]*(status=failed|outcome=(blocked|failed|no-op))/.test(record.body);
const mine = pages(mrsFile)
  .map(m => m.head ? { source_branch: m.head.ref, state: m.merged_at ? "merged" : m.state === "open" ? "opened" : m.state, web_url: m.html_url, source_project_id: m.head.repo && m.head.repo.full_name, target_project_id: m.base.repo.full_name } : m)
  .filter(m => m.source_branch === branch && m.source_project_id === m.target_project_id && (m.state === "opened" || m.state === "merged"));
// This run already listed its MRs (its record may name other hosts too): a
// newer, shorter list would let the issue settle too early.
const listed = fresh.some(n => /<!--\s*factory-mission:mr_urls\s/.test(n.body || ""));
const noted = fresh.some(n => (n.body || "").includes("<!-- factory-settle-run run=" + run + " -->"));
// A failing run (reason is not "-") already has its ended note when one names this run.
const ended = fresh.some(n => [...(n.body || "").matchAll(/<!--\s*factory-run:ended(?=\s)([^>]*?)\s*-->/g)].some(m => m[1].trim().split(/\s+/).includes("run=" + run)));
// A record that says "done" is the normal way here; anything else is a recovery move.
const done = !!record && /<!--\s*factory-mission:step=complete\s[^>]*outcome=done\s/.test(record.body);
if (on.split(",").includes("executing") && on !== "executing") console.log("stray " + on);
else if (on !== "executing") console.log("leave not on executing alone (lifecycle: " + (on || (labels.includes(target) ? target : "none")) + ")");
else if (reason !== "-") console.log("fail " + (ended ? "noted" : "unnoted"));
else if (stopped) console.log("leave the run recorded that it ended without a code change to review");
else if (!mine.some(m => m.state === "opened")) console.log("leave no open code MR from " + branch);
else console.log("move " + (noted ? "noted" : listed ? "listed" : "unlisted") + " " + (done ? "done" : "recovery") + " " + mine.map(m => m.web_url).join(","));
'@
function Read-Into([string]$File, [string[]]$ApiArgs, [string]$What) {
    $raw = Invoke-Api @ApiArgs
    if ($LASTEXITCODE -ne 0) { Die "cannot read $What" }
    Set-Content -LiteralPath $File -Value (@($raw) -join "`n")
}
try {
    Read-Into $issueFile @($issueGet) $issue
    Read-Into $notesFile @('--paginate', $notesGet) "the notes of $issue"
    if ($reason) { Set-Content -LiteralPath $mrsFile -Value '[]' }  # edge 12 does not look at MRs
    else { Read-Into $mrsFile @('--paginate', $mrsGet) "the merge requests of $issue" }
    $decision = [string](@(json $decideJs @($issueFile, $notesFile, $mrsFile, $since, $branch, $runId, $(if ($reason) { $reason } else { '-' }))) -join '')
    if ($LASTEXITCODE -ne 0) { Die "the tracker's answer for $issue is not the expected JSON" }
} finally {
    Remove-Item -LiteralPath $issueFile, $notesFile, $mrsFile -Force -ErrorAction SilentlyContinue
}
if ($decision.StartsWith('stray ')) {
    [Console]::Error.WriteLine("settle-run: FAIL — $issue carries '$($decision.Substring(6))', not 'executing' alone, so it was not moved")
    exit 1
}
if (-not ($decision.StartsWith('move ') -or $decision.StartsWith('fail '))) {
    Write-Output "settle-run: OK — ${issue}: $($decision -replace '^leave ', ''), left as is"
    exit 0
}
if ($reason) { $null, $said = $decision -split ' ', 2 } else { $null, $said, $how, $urls = $decision -split ' ', 4 }

# The note goes first: a refused note moves nothing, so calling again does both.
function Post-Note([string]$Note) {
    $payload = json 'console.log(JSON.stringify({body: process.argv[1]}))' @($Note)
    $payload | Invoke-Api -X POST $notesPath -H 'Content-Type: application/json' --input - | Out-Null
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine("settle-run: FAIL — the note on $issue was refused, so it was not moved")
        exit 1
    }
}
$setLifecycle = Join-Path $PSScriptRoot 'set-lifecycle.ps1'
if ($reason) {
    # Edge 12. `--from executing` leaves an issue the runtime already moved alone.
    if ($said -cne 'noted') {
        $why = if ($reason -ceq 'step-failed') { 'the run did not succeed' } else { 'the checks failed' }
        Post-Note ("<!-- factory-run:ended reason=$reason run=$runId -->`n`nThe run-end check is moving this issue back to ``spec-gated``: $why, so nothing is running on it.")
    }
    & (Get-Process -Id $PID).Path -NoProfile -File $setLifecycle --issue $issue --from executing --to spec-gated
    if ($LASTEXITCODE -ne 0) { exit 1 }
    exit 0
}
# Edge 8. The mr_urls marker lets rows 9 and 10 settle the issue later.
if ($said -cne 'noted') {
    $list = if ($said -ceq 'listed') { '' } else { "<!-- factory-mission:mr_urls run=$runId urls=$urls -->" }
    $why = if ($how -ceq 'done') { 'the run finished, its checks did not fail and its code MR/PR is open.' }
           else { 'the run finished and its code MR/PR is open, but no "done" record was found for it. Check that the work is complete; if the label still says `executing`, the move failed.' }
    Post-Note (@(
        "<!-- factory-settle-run run=$runId -->"
        $list
        ''
        "The run-end check is moving this issue to ``validation``: $why"
        ''
        "**Code MR:** $($urls -replace ',', ', ')"
    ) -join "`n")
}
# --from: only an issue still on `executing` moves.
& (Get-Process -Id $PID).Path -NoProfile -File $setLifecycle --issue $issue --from executing --to validation
if ($LASTEXITCODE -ne 0) { exit 1 }
