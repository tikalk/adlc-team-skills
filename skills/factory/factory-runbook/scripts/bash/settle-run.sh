#!/usr/bin/env bash
# settle-run.sh — the run-end check for lifecycle row 8 (adlc-workspace#254).
# PowerShell twin: ../powershell/settle-run.ps1.
#
# Why: a run that opens its code MR and never posts its "done" record leaves the
# issue on `executing`, and no step inside the agent can cover its own omission.
# The lane or runtime calls this once, after the run ENDED. It never belongs
# inside a mission: while a run works, its early draft MR is already open.
#
# Usage:
#   settle-run.sh --run-status <succeeded|failed> --since <ISO time the run started>
#                 [--issue <group>/<project>#<iid>]
#
# Moves `executing` -> `validation` only when all of these hold: the run
# succeeded; the issue's one lifecycle label is `executing` (a parked run is on
# `parked`); no record written since --since says blocked, failed, no-op or
# ended; a code MR/PR from factory/mission/<repo>-<iid> is open (a draft counts,
# factory MRs open as drafts; the records branch factory/intent/* does not).
# GitLab finds MRs in any project that mention the issue; GitHub looks in the
# issue's own repository. Code on ANOTHER HOST than the issue is not seen: such
# a run is left as is, and a mission spanning both hosts with no record of its
# own lists only the issue-host MRs, so rows 9 and 10 can then settle `done`
# while the other host's MR is still open.
#
# The caller must not call while another run holds the issue: its early draft
# MR would read as this run's.
#
# It posts its note first and moves second, so a failure of either is healed by
# calling again with the same run context.
#
# Exit codes: 0 decided (moved, or left as is — the line says which); 1 the
# move or its note failed; 2 usage error or the tracker could not be read.
set -uo pipefail

die()  { echo "settle-run: $*" >&2; exit 2; }
json() { node -e "$1" "${@:2}"; }
here="$(cd "$(dirname "$0")" && pwd)"

ISSUE="" STATUS="" SINCE=""
while [ "$#" -gt 0 ]; do
  [ "$#" -ge 2 ] || die "missing value for $1"
  case "$1" in
    --issue) ISSUE="$2" ;;
    --run-status) STATUS="$2" ;;
    --since) SINCE="$2" ;;
    *) die "unknown argument '$1'" ;;
  esac
  shift 2
done
case "$STATUS" in succeeded|failed) ;; *) die "--run-status must be succeeded or failed" ;; esac
command -v node >/dev/null 2>&1 || die "node is required"
json 'process.exit(/^\d{4}-\d\d-\d\dT/.test(process.argv[1]) && Date.parse(process.argv[1]) ? 0 : 1)' "$SINCE" \
  || die "--since must be an ISO-8601 time"
if [ "$STATUS" = failed ]; then echo "settle-run: OK — the run did not succeed, left as is"; exit 0; fi

# shellcheck source=run-context.sh
. "$here/run-context.sh"
[ -n "$ISSUE" ] || ISSUE="${ADLC_ISSUE_REF:-}"
[ -n "$ISSUE" ] || die "--issue <group>/<project>#<iid> is required (no issue in the run context)"
case "$ISSUE" in *..*) die "invalid --issue" ;; esac
[[ "$ISSUE" =~ ^(([A-Za-z0-9_][A-Za-z0-9._-]*/)+([A-Za-z0-9_][A-Za-z0-9._-]*))#([0-9]+)$ ]] || die "--issue must be <group>/<project>#<iid>"
project="${BASH_REMATCH[1]}"; iid="${BASH_REMATCH[4]}"; branch="factory/mission/${BASH_REMATCH[3]}-$iid"

provider="${ISSUE_PROVIDER:-gitlab}"
case "$provider" in
  gitlab)
    [ -n "${GITLAB_HOST:-}" ] || die "GITLAB_HOST is not set (the token is never sent to a guessed host)"
    host="${GITLAB_HOST#https://}"; host="${host%/}"
    api() { glab api --hostname "$host" "$@"; }
    p="$(json 'console.log(encodeURIComponent(process.argv[1]))' "$project")"
    issue_get="projects/$p/issues/$iid"
    notes_path="projects/$p/issues/$iid/notes"
    notes_get="$notes_path?sort=desc&order_by=created_at&per_page=100"
    mrs_get="projects/$p/issues/$iid/related_merge_requests?per_page=100"
    ;;
  github)
    api() { gh api "$@"; }
    issue_get="repos/$project/issues/$iid"
    notes_path="repos/$project/issues/$iid/comments"
    notes_get="$notes_path?since=$(json 'console.log(new Date(process.argv[1]).toISOString())' "$SINCE")&per_page=100"
    mrs_get="repos/$project/pulls?head=${project%%/*}:$branch&state=all&per_page=100"
    ;;
  *) die "unsupported ISSUE_PROVIDER: $provider" ;;
esac

issue_file="$(mktemp)"; notes_file="$(mktemp)"; mrs_file="$(mktemp)"
trap 'rm -f "$issue_file" "$notes_file" "$mrs_file"' EXIT
api "$issue_get" > "$issue_file" || die "cannot read $ISSUE"
api --paginate "$notes_get" > "$notes_file" || die "cannot read the notes of $ISSUE"
api --paginate "$mrs_get" > "$mrs_file" || die "cannot read the merge requests of $ISSUE"

# Prints "move <noted|listed|unlisted> <url>,<url>" or "leave <reason>". The
# same script text runs in the PowerShell twin.
DECIDE_JS='
const fs = require("fs");
const [issueFile, notesFile, mrsFile, since, branch, run] = process.argv.slice(1);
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
const on = (issue.labels || []).map(l => typeof l === "string" ? l : l.name).filter(l => states.includes(l) && l !== "validation").join(",");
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
if (on !== "executing") console.log("leave not on executing alone (lifecycle: " + (on || "none") + ")");
else if (stopped) console.log("leave the run recorded that it ended without a code change to review");
else if (!mine.some(m => m.state === "opened")) console.log("leave no open code MR from " + branch);
else console.log("move " + (noted ? "noted" : listed ? "listed" : "unlisted") + " " + mine.map(m => m.web_url).join(","));
'
run="${ADLC_RUN_ID:-run-end}"
decision="$(json "$DECIDE_JS" "$issue_file" "$notes_file" "$mrs_file" "$SINCE" "$branch" "$run")" || die "the tracker's answer for $ISSUE is not the expected JSON"
case "$decision" in
  "move "*) read -r _ said urls <<< "$decision" ;;
  *) echo "settle-run: OK — $ISSUE: ${decision#leave }, left as is"; exit 0 ;;
esac

# The note goes first: a refused note moves nothing, so calling again does both.
# Its mr_urls marker lets rows 9 and 10 settle the issue later.
if [ "$said" != noted ]; then
  list=""; [ "$said" = listed ] || list="$(printf '<!-- factory-mission:mr_urls run=%s urls=%s -->' "$run" "$urls")"
  note="$(printf '<!-- factory-settle-run run=%s -->\n%s\n\nThe run-end check is moving this issue to `validation`: the run finished and its code MR/PR is open, but no "done" record had moved it. Check that the work is complete; if the label still says `executing`, the move failed.\n\n**Code MR:** %s\n' "$run" "$list" "${urls//,/, }")"
  json 'console.log(JSON.stringify({body: process.argv[1]}))' "$note" \
    | api -X POST "$notes_path" -H 'Content-Type: application/json' --input - >/dev/null \
    || { echo "settle-run: FAIL — the note on $ISSUE was refused, so it was not moved" >&2; exit 1; }
fi
# --from: only an issue still on `executing` moves.
bash "$here/set-lifecycle.sh" --issue "$ISSUE" --from executing --to validation || exit 1
