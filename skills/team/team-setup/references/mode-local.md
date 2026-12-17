# team-setup reference: Mode 2 — Point to Existing Local Path

Part of the `team-setup` skill. Load this file only when the user chose Mode 2 (wire an existing local team-ai-directives directory).
Shared context lives in `SKILL.md` (Goal, Input Validation, Mode Selection Flow, Post-Setup checklist).

---

### Mode 2: Point to Existing Local Path

Wire an existing local team-ai-directives directory into the project.

**Explore**:
1. Ask the user for the path to their existing team AI directives directory
2. Validate the path exists
3. Validate the team AI directives structure (same checks as Mode 1 post-clone)
4. If validation fails, explain what's missing and ask the user to fix it or choose a different mode

**Present**:
Show the user:
- Resolved absolute path
- Validation results (which required files/dirs exist and which are missing)

**Confirm**:
```
Use existing team-ai-directives at {ABSOLUTE_PATH}?
[Y/n]
```

**Write/Execute**:
Record the path with the wire script, which validates the folder and writes `team_ai_directives` safely with `jq` — never interpolate user input into shell source. Inside the project it stores a project-relative path in the tracked `.adlc/init-options.json`; outside it, the absolute path goes only to the untracked `.adlc/init-options.local.json` (see `SKILL.md`, Where the path is stored).

```bash
# Resolve to an absolute path and validate (see Input Validation)
ABSOLUTE_PATH="$(realpath "$USER_PATH")"

# PowerShell twin: team-helpers.ps1 -Wire <dir>
bash scripts/bash/team-helpers.sh --wire "$ABSOLUTE_PATH"
```

Ensure the `adlc` orphan branch exists (create if missing):
```bash
git -C "$ABSOLUTE_PATH" show-ref --verify --quiet refs/heads/adlc || {
  cd "$ABSOLUTE_PATH"
  git checkout --orphan adlc
  mkdir -p drafts/cdr reports/sessions reports/projects
  echo '{}' > reports/confidence-scores.json
  touch drafts/cdr/.gitkeep reports/sessions/.gitkeep reports/projects/.gitkeep
  git add -A && git commit -m "Initialize adlc orphan branch (drafts + reports)"
  git checkout main
}
```

*On success: complete Post-Setup Configuration — the path is already recorded above; run the health check (`SKILL.md`), check the `.gitignore` convention (Gitignore Convention Check, `SKILL.md`), inject `AGENTS.md` (`references/post-setup-agents.md`), install MCP config (`references/post-setup-mcp.md`).*
