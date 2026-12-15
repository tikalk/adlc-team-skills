#!/usr/bin/env pwsh
# check-pointer-bump.ps1 — the mechanical review of a workspace pointer-bump
# MR (PowerShell twin of bash/check-pointer-bump.sh; ADR "The workspace
# pointer-bump MR gets a mechanical review check, not a full code review",
# adlc-workspace#346). One behavior, two platform scripts: the checks are the
# same script text as CHECK_JS in the bash twin, run by node. Input, output
# and cases are documented in the bash twin and pinned by
# tests/unit/test_factory_review_pointer_bump.py, which runs both twins.
#
# Usage:
#   check-pointer-bump.ps1 <payload.json> [--body-file <file> --iter <k>]
#   ... | check-pointer-bump.ps1 [--body-file <file> --iter <k>]

$ErrorActionPreference = 'Stop'

function Die([string]$Message) {
    [Console]::Error.WriteLine("check-pointer-bump: $Message")
    exit 2
}

if ($args.Count -ge 1 -and ($args[0] -eq '-h' -or $args[0] -eq '--help')) {
    Write-Output 'check-pointer-bump.ps1 <payload.json> [--body-file <file> --iter <k>] — see bash/check-pointer-bump.sh for input and output'
    exit 0
}
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { Die 'node is required' }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Die 'git is required' }

$inputPath = $null; $bodyFile = $null; $iter = $null
for ($i = 0; $i -lt $args.Count; $i++) {
    switch -Exact ($args[$i]) {
        '--body-file' { if ($i + 1 -ge $args.Count) { Die '--body-file requires a value' }; $bodyFile = $args[++$i] }
        '--iter'      { if ($i + 1 -ge $args.Count) { Die '--iter requires a value' }; $iter = $args[++$i] }
        default {
            if ($args[$i].StartsWith('-')) { Die "unknown option: $($args[$i])" }
            if ($inputPath) { Die 'expected at most one payload JSON path' }
            $inputPath = $args[$i]
        }
    }
}
if ($bodyFile -and -not $iter) { Die '--body-file requires --iter <k>' }

if ($inputPath) {
    if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) { Die "cannot read input: $inputPath" }
    $raw = Get-Content -Raw -LiteralPath $inputPath
} else {
    $raw = [Console]::In.ReadToEnd()
}

# The same script text as CHECK_JS in the bash twin.
$checkJs = @'
const { spawnSync } = require("child_process");
const fs = require("fs"), os = require("os"), path = require("path");
let s = ""; process.stdin.on("data", d => s += d).on("end", () => {
  const fail = m => { process.stderr.write("check-pointer-bump: " + m + "\n"); process.exit(2); };
  const git = (dir, args, okCodes) => {
    const r = spawnSync("git", ["-C", dir, ...args], { encoding: "utf8" });
    if (r.error) fail("git: " + r.error.message);
    if (!(okCodes || [0]).includes(r.status)) fail(safe("git " + args.join(" ") + ": " + (r.stderr || "").trim()));
    return { code: r.status, out: (r.stdout || "").trim() };
  };
  const isAncestor = (dir, a, b) => spawnSync("git", ["-C", dir, "merge-base", "--is-ancestor", a, b]).status === 0;
  const low = x => String(x || "").toLowerCase();
  const shaEq = (a, b) => { a = low(a); b = low(b); return a.length >= 7 && b.length >= 7 && (a.startsWith(b) || b.startsWith(a)); };
  const short = x => low(x).slice(0, 12);

  let p;
  try { p = JSON.parse(s); } catch (e) { fail("invalid payload JSON"); }
  if (!p || typeof p !== "object" || Array.isArray(p)) fail("expected a JSON object payload");
  for (const k of ["workspace_dir", "base", "head"]) if (typeof p[k] !== "string" || !p[k]) fail(k + " is required");
  if (!fs.existsSync(p.workspace_dir)) fail("workspace_dir does not exist: " + p.workspace_dir);
  const ws = p.workspace_dir;
  const base = git(ws, ["rev-parse", "--verify", p.base + "^{commit}"]).out;
  const head = git(ws, ["rev-parse", "--verify", p.head + "^{commit}"]).out;
  const mission = p.mission;
  if (mission !== null && mission !== undefined) {
    if (typeof mission !== "object" || !Array.isArray(mission.children)) fail("mission.children must be an array");
    for (const e of mission.children) if (!e || typeof e.submodule_path !== "string") fail("each child needs submodule_path");
  }

  const out = (o) => { process.stdout.write(JSON.stringify(Object.assign(
    { mode: "mechanical", reason: "", outcome: null, merge_risk: null, head, rows: [], findings: [], notes: [], body: "" }, o)) + "\n"); process.exit(0); };

  // The diff, raw: ":<old mode> <new mode> <old sha> <new sha> <status>\t<path>"
  const moved = [], riders = [], addRemove = [];
  let gitmodules = false;
  for (const line of git(ws, ["-c", "diff.ignoreSubmodules=none", "diff-tree", "-r", "--raw", "--no-renames", "--no-abbrev", "--ignore-submodules=none", base, head]).out.split("\n")) {
    if (!line) continue;
    const [meta, file] = line.split("\t");
    const [om, nm, os_, ns] = meta.slice(1).split(" ");
    if (om === "160000" || nm === "160000") {
      if (om !== "160000" || nm !== "160000") addRemove.push(file);
      else moved.push({ path: file, old: os_, new: ns });
    } else if (file === ".gitmodules") gitmodules = true;
    else riders.push(file);
  }
  if (riders.length) return out({ mode: "full-review", reason: "not a pointer-bump MR: the diff changes " + riders.join(", ") + " besides submodule pointers" });
  if (!moved.length && !addRemove.length) return out({ mode: "full-review", reason: "not a pointer-bump MR: no submodule pointer moves in the diff" });
  if (mission === null || mission === undefined) return out({ mode: "full-review",
    reason: "pointer-bump MR with no factory-mission:mr_urls marker: the mechanical check needs the run mr_urls child entries (submodule_path, merged_sha); run the full review, and add the marker to get the mechanical check" });

  const findings = [], notes = [], rows = [];
  const find = (check, pth, message, fix) => findings.push({ check, path: pth, message, fix: fix || "" });

  // 4 — no riders
  if (gitmodules) {
    if (mission.gitmodules_change_allowed === true) notes.push(".gitmodules changed: the issue asks for a submodule URL/branch change, so a person must read that hunk");
    else find(4, ".gitmodules", ".gitmodules changed, and the issue does not ask for a submodule URL or branch change", "drop the .gitmodules change from the bump MR, or state the URL/branch change in the issue");
  }
  for (const f of addRemove) find(4, f, "the MR adds or removes the submodule " + f + ", which is not a pointer move", "add or remove submodules in their own MR");

  // 2 — the moved set equals the mission child entries
  const byPath = new Map();
  for (const e of mission.children) { if (!byPath.has(e.submodule_path)) byPath.set(e.submodule_path, []); byPath.get(e.submodule_path).push(e); }
  const movedPaths = new Set(moved.map(m => m.path));
  for (const [pth, es] of byPath) if (!movedPaths.has(pth))
    find(2, pth, "child entry " + es[es.length - 1].url + " is in the run mr_urls, but the bump does not move " + pth, "move " + pth + " to " + (es[es.length - 1].merged_sha || "its merged commit"));

  const tmp = [];
  // git error text may echo a URL: mask userinfo up to the last @ of the authority.
  const safe = (x) => String(x || "").replace(/([a-z][a-z0-9+.-]*:\/*)[^\/\s]*@/gi, "$1");
  // The child MR web URL → "host[:port]/project" (GitLab: before /-/; GitHub: before /pull/<n>).
  const mrProject = (u) => {
    let x; try { x = new URL(String(u || "")); } catch (e) { return null; }
    if (x.protocol !== "https:") return null;
    let pth = x.pathname.split("/-/")[0].replace(/\/pull\/\d+\/?$/, "").replace(/^\/+|\/+$/g, "");
    return pth ? low(x.host) + "/" + low(pth) : null;
  };
  // A clone URL, validated on the raw string (no URL parser in between) →
  // { key: "host[:port]/project", clone: a canonical URL rebuilt from the parts }.
  // Refused: whitespace, control characters, %-escapes, ?, #, backslash, empty or
  // dot path segments, an ssh port other than 22, and anything not https/ssh/scp.
  const cloneProject = (u) => {
    u = String(u || "");
    if (/[\s\x00-\x1f\x7f%?#\\]/.test(u)) return null;
    let scheme, user = "", hostport, pth;
    const m = u.match(/^(https|ssh):\/\/([^\/]+)(\/.*)$/i);
    if (m) {
      scheme = low(m[1]); let auth = m[2]; pth = m[3];
      const at = auth.lastIndexOf("@");
      if (at >= 0) { user = auth.slice(0, at); auth = auth.slice(at + 1); }
      hostport = auth;
    } else {
      const s = u.match(/^([A-Za-z0-9._-]+)@([A-Za-z0-9.-]+):([^\/].*)$/);
      if (!s) return null;
      scheme = "ssh"; user = s[1]; hostport = s[2]; pth = s[3];
    }
    const hp = hostport.match(/^([A-Za-z0-9.-]+)(?::(\d+))?$/);
    if (!hp) return null;
    const host = low(hp[1]), port = hp[2];
    if (scheme === "ssh" && port && port !== "22") return null;
    if (scheme === "ssh" && !/^[A-Za-z0-9._-]+$/.test(user)) return null;
    const segs = pth.replace(/^\//, "").replace(/\/$/, "").split("/");
    if (!segs.length || segs.some(x => x === "" || x === "." || x === "..")) return null;
    const project = low(segs.join("/").replace(/\.git$/i, ""));
    const hostKey = scheme === "https" && port && port !== "443" ? host + ":" + port : host;
    const clone = scheme === "https" ? "https://" + hostKey + "/" + project + ".git" : "ssh://" + user + "@" + host + "/" + project + ".git";
    return { key: hostKey + "/" + project, clone };
  };
  // git resolves ./ and ../ against the superproject URL.
  const resolveRelative = (rel, origin) => {
    const scp = origin.match(/^([^@\/:\s]+@[^\/:\s]+):(?!\/)(.+)$/);
    if (scp) return scp[1] + ":" + path.posix.normalize(path.posix.join(scp[2], rel));
    try { const x = new URL(origin.replace(/\/+$/, "") + "/"); return new URL(rel, x).toString().replace(/\/+$/, ""); } catch (e) { return null; }
  };
  const childDir = (pth, es, entry) => {
    const own = es.find(e => e.repo_dir);
    if (own) return own.repo_dir;
    const local = path.join(ws, pth);
    if (fs.existsSync(path.join(local, ".git"))) return local;
    const src = (mission.gitmodules_change_allowed === true ? head : base) + ":.gitmodules";
    const names = git(ws, ["config", "--blob", src, "--get-regexp", "^submodule\\..*\\.path$"], [0, 1]).out;
    const hit = names.split("\n").find(l => l.split(" ").slice(1).join(" ") === pth);
    if (!hit) return { error: "no .gitmodules entry for " + pth + " in " + src };
    const name = hit.split(" ")[0].replace(/^submodule\./, "").replace(/\.path$/, "");
    let url = git(ws, ["config", "--blob", src, "--get", "submodule." + name + ".url"]).out;
    if (url.startsWith("./") || url.startsWith("../")) {
      const origin = git(ws, ["config", "--get", "remote.origin.url"], [0, 1]).out;
      if (!origin) fail("relative submodule URL for " + pth + " and the workspace has no origin");
      const abs = resolveRelative(url, origin);
      if (!abs) return { error: "cannot resolve the relative submodule URL for " + pth };
      url = abs;
    }
    const got = cloneProject(url), want = mrProject(entry && entry.url);
    if (!got) return { error: "the submodule URL for " + pth + " is not a plain https or ssh repository URL" };
    if (!want || want !== got.key) return { error: "the submodule URL for " + pth + " names " + got.key + ", not the child MR project (" + (want || "unknown") + ")" };
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "pointer-bump-"));
    tmp.push(dir);
    const r = spawnSync("git", ["clone", "-q", "--bare", "--filter=blob:none", "--", got.clone, dir],
      { encoding: "utf8", env: Object.assign({}, process.env, { GIT_ALLOW_PROTOCOL: "https:ssh", GIT_TERMINAL_PROMPT: "0" }) });
    if (r.status !== 0) return { error: "cannot clone " + got.key + ": " + safe((r.stderr || "").trim()) };
    return dir;
  };

  for (const m of moved) {
    const es = byPath.get(m.path);
    const row = { path: m.path, old: m.old, new: m.new, mr: "-", verdict: "-", result: "pass" };
    const before = findings.length;
    if (!es) {
      find(2, m.path, "the bump moves " + m.path + ", but no child entry for it is in the run mr_urls", "move only the submodules the mission changed");
    } else {
      const match = es.find(e => shaEq(e.merged_sha, m.new));
      const entry = match || es[es.length - 1];
      row.mr = entry.url || "-";
      if (!match) find(2, m.path, "new pointer " + m.new + " is not the merged commit of the child MR (merged_sha " + (entry.merged_sha || "none: not merged") + ")", "move " + m.path + " to the merged commit the child MR reports");
      // 1 and 3 — read from the child repository, fetched
      const cd = childDir(m.path, es, entry);
      const dir = typeof cd === "string" ? cd : null;
      if (!dir) { find(1, m.path, "cannot read the child repository: " + cd.error, "check the submodule URL in .gitmodules against the child MR"); }
      let branch = entry.target_branch;
      if (dir && !branch) {
        const sym = git(dir, ["ls-remote", "--symref", "origin", "HEAD"], [0, 2]).out.match(/^ref: refs\/heads\/(\S+)\s+HEAD/m);
        if (!sym) fail("cannot read the default branch of " + m.path);
        branch = sym[1];
      }
      const ref = "refs/remotes/origin/" + branch;
      if (dir && p.fetch !== false) git(dir, ["fetch", "-q", "origin", "+refs/heads/" + branch + ":" + ref]);
      if (dir && !isAncestor(dir, m.new, ref)) find(1, m.path, "new pointer " + m.new + " is not reachable from origin/" + branch + ": a PR head or an orphaned commit, not a merged one", "move " + m.path + " to the commit the merge put on " + branch);
      if (dir && !isAncestor(dir, m.old, m.new)) find(3, m.path, "the pointer does not move forward: " + m.old + " is not an ancestor of " + m.new, "move " + m.path + " only to a descendant of its current commit");
      // 5 — the child has a merge-ready verdict on its last head or merged commit
      if (match) {
        const heads = [entry.last_head, entry.merged_sha].filter(Boolean);
        const vs = [];
        for (const c of entry.verdicts || []) {
          if (!c || typeof c !== "object" || c.trusted !== true) continue;
          const first = String(c.body || "").split("\n").find(l => l.trim() !== "") || "";
          const mk = first.trim().match(/^<!--\s*factory-review:step=review\b([^>]*)-->$/);
          if (!mk) continue;
          const t = {}; for (const kv of mk[1].trim().split(/\s+/)) { const i = kv.indexOf("="); if (i > 0) t[kv.slice(0, i)] = kv.slice(i + 1); }
          if (!/^[0-9a-f]{40}$/.test(t.head || "")) continue;
          if (t.outcome === "merge-ready" && (t.status !== "completed" || t.important !== "0")) t.outcome = "not-merge-ready";
          if (heads.some(h => shaEq(h, t.head))) vs.push(t);
        }
        const v = vs[vs.length - 1];
        if (!v) {
          row.verdict = "none";
          find(5, m.path, "child MR " + entry.url + " has no factory-review verdict on its last head or its merged commit: child code merged unreviewed", "/factory-review --pr " + entry.url + " --head " + entry.merged_sha + " (a post-merge audit verdict on the merged commit)");
        } else {
          row.verdict = v.outcome + " @ " + short(v.head);
          if (v.outcome !== "merge-ready") find(5, m.path, "the newest verdict on child MR " + entry.url + " (head " + v.head + ") is " + v.outcome, "merge a follow-up child MR that fixes it with its own merge-ready verdict, then move " + m.path + " to that merged commit");
        }
      }
    }
    if (findings.length > before) row.result = "fail (check " + [...new Set(findings.slice(before).map(f => f.check))].sort().join(", ") + ")";
    rows.push(row);
  }
  for (const d of tmp) fs.rmSync(d, { recursive: true, force: true });

  findings.sort((a, b) => a.check - b.check);
  const ok = findings.length === 0;
  const outcome = ok ? "merge-ready" : "not-merge-ready";
  const names = { 1: "reachable and merged", 2: "matches the mission", 3: "fast-forward only", 4: "no riders", 5: "child verdicts exist" };
  const L = [];
  L.push("## Verdict", "", "**Outcome:** " + outcome, "");
  L.push("Pointer-bump MR, checked mechanically by `check-pointer-bump.sh` (no LLM pass): " + rows.length + " submodule pointer(s) moved; " +
    (ok ? "all five checks pass." : findings.length + " check failure(s), listed below."), "");
  L.push("## Pointer bump", "", "| Submodule | Old → new | Child MR | Child verdict | Result |", "|--|--|--|--|--|");
  for (const r of rows) L.push("| " + r.path + " | `" + short(r.old) + "` → `" + short(r.new) + "` | " + r.mr + " | " + r.verdict + " | " + r.result + " |");
  L.push("");
  for (const n of notes) L.push("- " + n);
  if (notes.length) L.push("");
  L.push(ok ? "**Merge risk: low** (the code was scored on the child MRs)" : "**Merge risk: high** (pointer checks failed)", "");
  L.push("## Important findings", "");
  if (ok) L.push("None.", "");
  findings.forEach((f, i) => L.push("### " + (i + 1) + ". Check " + f.check + " (" + names[f.check] + "): " + f.path, "", f.message + ".", "", "Required correction: " + f.fix + ".", ""));
  L.push("## Nits", "", "None.");
  out({ mode: "mechanical", reason: "gitlink-only diff with a mission record", outcome, merge_risk: ok ? "low" : "high", rows, findings, notes, body: L.join("\n") + "\n" });
});
'@

$result = $raw | node -e $checkJs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
$result = ($result -join "`n")

if ($bodyFile) {
    $o = $result | ConvertFrom-Json
    if ($o.mode -eq 'mechanical') {
        $schema = Join-Path $PSScriptRoot 'verdict-schema.ps1'
        $mk = & pwsh -NoProfile -File $schema marker --iter $iter --important "$($o.findings.Count)" --nits 0 --head $o.head
        if ($LASTEXITCODE -ne 0) { Die 'verdict-schema marker failed' }
        $text = ($mk -join "`n") + "`n`n" + $o.body
        [System.IO.File]::WriteAllText($bodyFile, $text)
    } else {
        [Console]::Error.WriteLine('check-pointer-bump: mode full-review; no verdict body written')
    }
}
Write-Output $result
exit 0
