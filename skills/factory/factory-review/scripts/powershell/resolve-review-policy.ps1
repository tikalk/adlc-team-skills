# resolve-review-policy.ps1 — the effective review policy for one PR checkout
# (ADR-layered-review-policy-for-workspace-child-repo-prs, adlc-workspace#345).
#
# A workspace code repo (its path and remote match a `workspace.git` entry of
# an ancestor's .adlc/workspace.yml; entries under .adlc/ are skipped and
# .gitmodules is never read) is reviewed against the workspace REVIEW.md with
# the child's own REVIEW.md layered on top: a child may add passes and checks
# and raise a severity, never remove or lower them. Only an explicit entry
# loosens, and it is ignored and reported:
#   - "- remove: <check>" in a pass both files define
#   - "Severity:" lower than the workspace's
#   - "- remove: `path/`" under "## Sensitive Paths": accepted only with
#     "— reason: <why>" (listed in effective-REVIEW.md for the verdict)
# A pass or check the child file does not mention is inherited, never a finding.
# A review worktree of the workspace itself (<root>/.adlc/worktrees/<name>)
# gets the root's REVIEW.md (the base branch's), never the change's own.
# Any other repo: its own REVIEW.md, copied as it is.
#
# Usage: resolve-review-policy <repo-dir> --out <dir> [--base <rev>]
#   --out   the run scratchpad: writes effective-REVIEW.md and
#           policy-loosening.json there
#   --base  the merge base: a loosening already in the child REVIEW.md at
#           <rev> is "introduced": "base" (a Nit), else "pr" (Important).
#           Without --base every loosening counts as "pr".
# Prints key=value lines: mode (child | workspace-own | standalone),
# workspace, child_path, policy (the workspace commit, for the verdict marker's
# policy=), effective (empty when a standalone repo has no REVIEW.md),
# loosening, loosening_count, narrowed_count.
# Exit 0 = resolved; 1 = a REVIEW.md cannot be parsed (file:line: problem on
# stderr; the review stops, it never falls back to one file); 2 = usage.
#
# Bash twin: ../bash/resolve-review-policy.sh.
# node runs it: the same script text is embedded in both twins.
$ErrorActionPreference = 'Stop'

if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
    [Console]::Error.WriteLine('resolve-review-policy: node is required')
    exit 2
}

$policyJs = @'
const fs = require("fs");
const path = require("path");
const { spawnSync } = require("child_process");
const USAGE = "usage: resolve-review-policy <repo-dir> --out <dir> [--base <rev>]";
const die = (msg, code) => { process.stderr.write("resolve-review-policy: " + msg + "\n"); process.exit(code); };
const git = (cwd, args) => {
  const r = spawnSync("git", args, { cwd, encoding: "utf8" });
  return r.status === 0 ? (r.stdout || "").trim() : null;
};
const slash = p => p.split(path.sep).join("/");

// ── arguments ────────────────────────────────────────────────────────────────
const argv = process.argv.slice(1);
let repoArg = null, outArg = null, baseArg = null;
for (let i = 0; i < argv.length; i++) {
  const a = argv[i];
  if (a === "--out" || a === "--base") {
    if (argv[i + 1] === undefined || argv[i + 1] === "") die(a + " requires a value\n" + USAGE, 2);
    if (a === "--out") outArg = argv[++i]; else baseArg = argv[++i];
  } else if (a.startsWith("-")) die("unknown argument " + JSON.stringify(a) + "\n" + USAGE, 2);
  else if (repoArg === null) repoArg = a;
  else die("one repo directory only\n" + USAGE, 2);
}
if (!repoArg || !outArg) die(USAGE, 2);
if (!fs.existsSync(repoArg) || !fs.statSync(repoArg).isDirectory()) die("not a directory: " + repoArg, 2);
const repo = fs.realpathSync(repoArg);

// ── .adlc/workspace.yml: the workspace.git entries (repo, path) ─────────────
// A minimal reader for that one list: `workspace:` → `git:` → `- repo: …` /
// `path: …` items. Anything it cannot read yields no entries (the repo is then
// reviewed on its own policy); only a REVIEW.md parse error stops a review.
const unquote = v => {
  v = v.replace(/\s+#.*$/, "").trim();
  if (/^".*"$/.test(v) || /^\x27.*\x27$/.test(v)) v = v.slice(1, -1);
  return v;
};
function workspaceEntries(file) {
  let text;
  try { text = fs.readFileSync(file, "utf8"); } catch (e) { return []; }
  const lines = text.split(/\r?\n/);
  const indent = l => l.match(/^ */)[0].length;
  let i = lines.findIndex(l => /^workspace:\s*(#.*)?$/.test(l));
  if (i < 0) return [];
  let gitIndent = -1, j = i + 1;
  for (; j < lines.length; j++) {
    const l = lines[j];
    if (l.trim() === "" || l.trim().startsWith("#")) continue;
    if (indent(l) === 0) return [];
    const m = l.match(/^( +)git:\s*(#.*)?$/);
    if (m) { gitIndent = m[1].length; break; }
  }
  if (gitIndent < 0) return [];
  const entries = [];
  let cur = null;
  for (j = j + 1; j < lines.length; j++) {
    const l = lines[j];
    if (l.trim() === "" || l.trim().startsWith("#")) continue;
    if (indent(l) <= gitIndent && !/^ *- /.test(l)) break;
    if (indent(l) < gitIndent) break;
    const item = l.match(/^ *- +(.*)$/);
    let kv = l.trim();
    if (item) { cur = {}; entries.push(cur); kv = item[1]; }
    const m = kv.match(/^(repo|path):\s*(.*)$/);
    if (m && cur) cur[m[1]] = unquote(m[2]);
  }
  return entries.filter(e => typeof e.repo === "string" && typeof e.path === "string" && e.path !== "");
}
const normPath = p => p.replace(/\\/g, "/").replace(/^(\.\/)+/, "").replace(/\/+$/, "");

// host/path of a git remote, SSH and HTTPS forms equal: https://h/g/p.git,
// ssh://git@h:22/g/p.git and git@h:g/p.git all give "h/g/p". A local path
// gives its resolved path. Null when the form is not recognised.
function remoteKey(url) {
  if (!url) return null;
  let u = url.trim().replace(/\\/g, "/");
  let m = u.match(/^[a-z][a-z0-9+.-]*:\/\/(?:[^@/]*@)?([^/:]+)(?::[0-9]*)?\/(.+)$/i);
  if (m && !/^file:/i.test(u)) return (m[1] + "/" + m[2]).replace(/\.git$/, "").replace(/\/+$/, "").toLowerCase();
  m = u.match(/^(?:[^@/]+@)?([^/:]+):(?!\/)(.+)$/);
  if (m && m[1].length > 1) return (m[1] + "/" + m[2]).replace(/\.git$/, "").replace(/\/+$/, "").toLowerCase();
  const local = u.replace(/^file:\/\//i, "");
  if (local.startsWith("/") || /^[a-z]:\//i.test(local)) {
    try { return "file:" + slash(fs.realpathSync(local)).replace(/\.git$/, ""); } catch (e) { return "file:" + local.replace(/\.git$/, ""); }
  }
  return null;
}

// The workspace this checkout belongs to, walking up from its parent.
function findWorkspace() {
  const origin = remoteKey(git(repo, ["remote", "get-url", "origin"]));
  let dir = path.dirname(repo);
  for (;;) {
    const file = path.join(dir, ".adlc", "workspace.yml");
    if (fs.existsSync(file)) {
      const rel = slash(path.relative(dir, repo));
      if (/^\.adlc\/worktrees\/[^/]+$/.test(rel)) return { mode: "workspace-own", root: dir, rel };
      for (const e of workspaceEntries(file)) {
        const p = normPath(e.path);
        if (p === ".adlc" || p.startsWith(".adlc/")) continue;
        if (p !== rel) continue;
        const want = remoteKey(e.repo);
        if (origin && want && origin !== want) continue;
        return { mode: "child", root: dir, rel };
      }
    }
    const up = path.dirname(dir);
    if (up === dir) return { mode: "standalone", root: null, rel: null };
    dir = up;
  }
}

// ── REVIEW.md ────────────────────────────────────────────────────────────────
const RANK = { nit: 1, important: 2 };
const CANON = { nit: "Nit", important: "Important" };
const norm = s => s.replace(/\s+/g, " ").trim().toLowerCase();
const FIELD = /^\s*(?:\*\*)?(Description|Severity|Checks)(?::\*\*|\*\*:|:)\s*(.*?)\s*$/i;
const BULLET = /^\s*[-*]\s+(.*)$/;

function parsePolicy(text, label) {
  const fail = (n, msg) => { const e = new Error(label + ":" + n + ": " + msg); e.policy = true; throw e; };
  const lines = text.split(/\r?\n/);
  const pol = { title: null, sections: [], passes: [], sensitive: { prose: [], items: [] } };
  let section = null, pass = null, inChecks = false, fence = false, lastCheck = null, inSensitive = false, open = "";
  lines.forEach((raw, idx) => {
    const n = idx + 1, t = raw.trim();
    const fm = raw.match(/^ {0,3}(`{3,}|~{3,})(.*)$/);
    if (fm && !fence && !(fm[1][0] === "`" && fm[2].includes("`"))) { fence = true; open = fm[1]; }
    else if (fm && fence && fm[1][0] === open[0] && fm[1].length >= open.length && fm[2].trim() === "") { fence = false; open = ""; }
    if (!fence && /^# /.test(t) && pol.title === null && !section) { pol.title = t; return; }
    if (!fence && /^## /.test(t)) {
      pass = null; inChecks = false; lastCheck = null;
      const name = t.slice(3).trim();
      inSensitive = /^sensitive paths$/i.test(name);
      section = { heading: t, name, lines: [], special: inSensitive || /^review passes$/i.test(name) };
      pol.sections.push(section);
      return;
    }
    if (!fence && /^### /.test(t)) {
      inChecks = false; lastCheck = null;
      const m = t.match(/^### pass:\s*(.*)$/i);
      if (m) {
        const name = m[1].trim();
        if (!name) fail(n, "a pass heading without a name");
        if (pol.passes.some(p => norm(p.name) === norm(name))) fail(n, "pass \"" + name + "\" is defined twice");
        pass = { name, line: n, description: null, severity: null, checks: [], notes: [] };
        pol.passes.push(pass);
        return;
      }
      pass = null;
    }
    if (pass && !fence) {
      if (t === "") { lastCheck = null; return; }
      const f = raw.match(FIELD);
      if (f) {
        const key = f[1].toLowerCase();
        if (key === "description") { pass.description = f[2]; inChecks = false; }
        else if (key === "severity") {
          const s = f[2].replace(/\*/g, "").trim().toLowerCase();
          if (!RANK[s]) fail(n, "pass \"" + pass.name + "\" has an unknown severity \"" + f[2] + "\" (Important or Nit)");
          pass.severity = CANON[s]; inChecks = false;
        } else { inChecks = true; if (f[2]) fail(n, "text after \"Checks:\" (put each check on its own \"- \" line)"); }
        lastCheck = null;
        return;
      }
      const b = raw.match(BULLET);
      if (inChecks && b && raw.search(/\S/) <= 1) {
        const rm = b[1].match(/^remove:\s*(.*)$/i);
        if (rm && !rm[1].trim()) fail(n, "\"remove:\" without the check to remove");
        lastCheck = rm ? { remove: true, text: rm[1].trim(), line: n } : { remove: false, text: b[1].trim(), cont: [], line: n };
        pass.checks.push(lastCheck);
        return;
      }
      if (inChecks && lastCheck && !lastCheck.remove && /^\s/.test(raw)) { lastCheck.cont.push(raw.replace(/\s+$/, "")); return; }
      pass.notes.push(raw.replace(/\s+$/, ""));
      return;
    }
    if (inSensitive && !fence) {
      const b = raw.match(/^\s*[-*]\s+(remove:\s*)?`([^`]+)`(.*)$/i);
      if (b && b[2].trim() !== "sensitive-paths:") {
        const rest = b[3].replace(/^\s*(—|–|-|:)\s*/, "").trim();
        if (b[1]) {
          const r = rest.match(/(?:^|\s)reason:\s*(.+)$/i);
          pol.sensitive.items.push({ remove: true, path: b[2].trim(), reason: r ? r[1].trim() : "", line: n });
        } else pol.sensitive.items.push({ remove: false, path: b[2].trim(), desc: rest, line: n });
        return;
      }
      if (b) return;
      if (t !== "") pol.sensitive.prose.push(raw.replace(/\s+$/, ""));
      return;
    }
    if (section) section.lines.push(raw.replace(/\s+$/, ""));
  });
  return pol;
}

function requireSeverities(pol, label) {
  for (const p of pol.passes) {
    if (!p.severity) { const e = new Error(label + ":" + p.line + ": pass \"" + p.name + "\" has no Severity"); e.policy = true; throw e; }
  }
}

// ── merge (ADR-layered-review-policy-for-workspace-child-repo-prs rule 3) ───
// Only an explicit entry loosens: "- remove: <check>" in a pass both files
// define, a lower Severity, or "- remove: `path`" under Sensitive Paths. A pass
// or check the child file does not mention is inherited, never a finding.
function merge(ws, child, childFile) {
  const passes = ws.passes.map(p => ({ ...p, checks: p.checks.filter(c => !c.remove).map(c => ({ ...c })), notes: [...p.notes] }));
  const sensitive = ws.sensitive.items.filter(s => !s.remove).map(s => ({ ...s }));
  const loosening = [], narrowed = [], childNotes = [];
  if (!child) return { passes, sensitive, loosening, narrowed, childNotes };
  for (const cp of child.passes) {
    const wp = passes.find(p => norm(p.name) === norm(cp.name));
    if (!wp) {
      if (!cp.severity) { const e = new Error(childFile + ":" + cp.line + ": new pass \"" + cp.name + "\" has no Severity"); e.policy = true; throw e; }
      passes.push({ ...cp, checks: cp.checks.filter(c => !c.remove).map(c => ({ ...c })), notes: [] });
      if (cp.notes.some(l => l.trim() !== "")) childNotes.push({ pass: cp.name, notes: cp.notes });
      continue;
    }
    if (cp.severity && RANK[cp.severity.toLowerCase()] < RANK[wp.severity.toLowerCase()]) {
      loosening.push({ kind: "severity-lowered", pass: wp.name, item: wp.severity + " -> " + cp.severity, line: cp.line });
    } else if (cp.severity) wp.severity = cp.severity;
    if (!wp.description && cp.description) wp.description = cp.description;
    for (const c of cp.checks) {
      const has = wp.checks.some(w => norm(w.text) === norm(c.text));
      if (c.remove) {
        if (ws.passes.find(p => p.name === wp.name).checks.some(w => !w.remove && norm(w.text) === norm(c.text))) {
          loosening.push({ kind: "check-removed", pass: wp.name, item: c.text, line: c.line });
        }
      } else if (!has) wp.checks.push({ ...c });
    }
    if (cp.notes.some(l => l.trim() !== "")) childNotes.push({ pass: cp.name, notes: cp.notes });
  }
  for (const s of child.sensitive.items) {
    const at = sensitive.findIndex(w => w.path === s.path);
    if (s.remove) {
      if (at < 0) continue;
      if (s.reason) { narrowed.push({ path: s.path, reason: s.reason, line: s.line }); sensitive.splice(at, 1); }
      else loosening.push({ kind: "sensitive-path-dropped", pass: null, item: s.path, line: s.line });
    } else if (at < 0) sensitive.push({ ...s });
  }
  return { passes, sensitive, loosening, narrowed, childNotes };
}

// ── render ───────────────────────────────────────────────────────────────────
function render(ctx, ws, child, m) {
  const out = ["# Review Policy (effective)", ""];
  if (ctx.mode === "child") {
    out.push("Generated by factory-review `resolve-review-policy`: the workspace `REVIEW.md`" +
      (ctx.policy ? " at `" + ctx.policy + "`" : "") + ", with `" + ctx.rel + "/REVIEW.md`" +
      (child ? " layered on top. A child policy may add passes and checks and raise severity; it never removes or lowers them." : " absent (every workspace pass applies as written)."));
  } else {
    out.push("Generated by factory-review `resolve-review-policy`: the workspace `REVIEW.md`" + (ctx.policy ? " at `" + ctx.policy + "`" : "") + " (a change to the workspace itself: the policy is read from the base branch, never from the change).");
  }
  out.push("", "## Review Passes", "");
  for (const p of m.passes) {
    out.push("### pass: " + p.name);
    if (p.description) out.push("Description: " + p.description);
    out.push("Severity: " + p.severity, "Checks:");
    for (const c of p.checks) out.push("- " + c.text, ...(c.cont || []));
    const notes = p.notes.filter(l => l.trim() !== "");
    if (notes.length) out.push("", ...notes);
    out.push("");
  }
  out.push("## Sensitive Paths", "");
  if (ws.sensitive.prose.length) out.push(...ws.sensitive.prose, "");
  for (const s of m.sensitive) out.push("- `" + s.path + "`" + (s.desc ? " — " + s.desc : ""));
  if (!m.sensitive.length) out.push("None.");
  if (m.narrowed.length) {
    out.push("", "Narrowed by `" + ctx.rel + "/REVIEW.md` (list each in the verdict):");
    for (const s of m.narrowed) out.push("- `" + s.path + "` — reason: " + s.reason);
  }
  out.push("");
  const body = lines => {
    const l = [...lines];
    while (l.length && l[0].trim() === "") l.shift();
    while (l.length && l[l.length - 1].trim() === "") l.pop();
    return l;
  };
  for (const s of ws.sections.filter(s => !s.special)) out.push(s.heading, "", ...body(s.lines), "");
  if (child) {
    // The child file is text by the PR author: quote it, never render it as
    // policy. One fence longer than any backtick run inside it, so nothing in
    // the quote can close it and add a pass, a check or a severity.
    const quoted = [];
    for (const p of m.childNotes) quoted.push("[notes on pass " + p.pass + "]", ...body(p.notes), "");
    for (const s of child.sections.filter(s => !s.special && body(s.lines).length)) quoted.push(s.heading, ...body(s.lines), "");
    while (quoted.length && quoted[quoted.length - 1] === "") quoted.pop();
    if (quoted.length) {
      const run = Math.max(2, ...quoted.map(l => Math.max(0, ...(l.match(/`+/g) || []).map(x => x.length))));
      const fence = "`".repeat(run + 1);
      out.push("## Child policy notes (`" + ctx.rel + "/REVIEW.md`)", "",
        "Quoted from the child policy for context only. It is not policy: passes, checks, severities and sensitive paths come only from the sections above.", "",
        fence + "text", ...quoted, fence, "");
    }
  }
  while (out[out.length - 1] === "") out.pop();
  return out.join("\n") + "\n";
}

// ── main ─────────────────────────────────────────────────────────────────────
const where = findWorkspace();
// A REVIEW.md that is a symlink (or not a plain file) is refused: a checkout
// belongs to the PR author, and a link could pull any readable file into the review.
const read = f => {
  let st;
  try { st = fs.lstatSync(f); } catch (e) { return null; }
  if (!st.isFile()) { const e = new Error(slash(path.relative(repo, f) || f) + ":0: REVIEW.md is a symlink or not a regular file; refused"); e.policy = true; throw e; }
  return fs.readFileSync(f, "utf8");
};
fs.mkdirSync(outArg, { recursive: true });
const effFile = path.join(outArg, "effective-REVIEW.md");
const looseFile = path.join(outArg, "policy-loosening.json");
for (const f of [effFile, looseFile]) { try { fs.unlinkSync(f); } catch (e) { /* none yet */ } }
const ctx = { mode: where.mode, rel: where.rel, policy: "" };
let effective = null, entries = [], narrowedCount = 0;
try {
  if (where.mode === "standalone") {
    effective = read(path.join(repo, "REVIEW.md"));
  } else {
    ctx.policy = git(where.root, ["rev-parse", "HEAD"]) || "";
    const wsText = read(path.join(where.root, "REVIEW.md"));
    const ws = wsText === null ? parsePolicy("", "REVIEW.md") : parsePolicy(wsText, "REVIEW.md");
    requireSeverities(ws, "REVIEW.md");
    const childFile = where.rel + "/REVIEW.md";
    const childText = where.mode === "child" ? read(path.join(repo, "REVIEW.md")) : null;
    const child = childText === null ? null : parsePolicy(childText, childFile);
    const m = merge(ws, child, childFile);
    // introduced: pr | base — the same loosening on the child file at the
    // merge base was already there before this change.
    let baseKeys = new Set();
    if (child && baseArg) {
      const baseText = git(repo, ["show", baseArg + ":REVIEW.md"]);
      if (baseText !== null) {
        try {
          const bm = merge(ws, parsePolicy(baseText, childFile + "@base"), childFile);
          baseKeys = new Set(bm.loosening.map(l => l.kind + "\u0000" + (l.pass || "") + "\u0000" + norm(l.item)));
        } catch (e) { baseKeys = new Set(); }
      }
    }
    entries = m.loosening.map(l => {
      const introduced = baseKeys.has(l.kind + "\u0000" + (l.pass || "") + "\u0000" + norm(l.item)) ? "base" : "pr";
      return { kind: l.kind, pass: l.pass, item: l.item, file: childFile, line: l.line, introduced, severity: introduced === "pr" ? "Important" : "Nit" };
    });
    narrowedCount = m.narrowed.length;
    effective = render(ctx, ws, child, m);
  }
} catch (e) {
  if (e.policy) die(e.message, 1);
  throw e;
}
if (effective !== null) fs.writeFileSync(effFile, effective);
fs.writeFileSync(looseFile, JSON.stringify(entries, null, 2) + "\n");
console.log("mode=" + ctx.mode);
console.log("workspace=" + (where.root ? slash(where.root) : ""));
console.log("child_path=" + (where.mode === "child" ? where.rel : ""));
console.log("policy=" + ctx.policy);
console.log("effective=" + (effective !== null ? slash(path.resolve(effFile)) : ""));
console.log("loosening=" + slash(path.resolve(looseFile)));
console.log("loosening_count=" + entries.length);
console.log("narrowed_count=" + narrowedCount);
'@

node -e $policyJs @args
exit $LASTEXITCODE
