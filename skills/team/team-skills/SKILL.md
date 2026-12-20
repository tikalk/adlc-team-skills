---
name: team-skills
description: Use when listing, adding, or onboarding team skills from the directives repo to the agent's skills directory; --all installs every default and external skill at once.
disable-model-invocation: true
---

# team-skills

> **Scope rule**: scripts stay skill-local — never source a script from another skill. For another skill's operations, invoke that skill (e.g. `team-setup`, `team-levelup`, `architect-clarify`) via the Skill tool; for its documents, follow the `Requires` line. `scripts/` and `references/` below are relative to this skill. `{REPO_ROOT}` denotes the project root (where `.adlc/` lives).

## Overview

Browse available skills from the team AI directives and install
selected ones to the current agent's skills directory. Use `--all` to
install every `default` and `external` skill in one pass. Skills are
installed under their **original names** (no prefix) so they stay in sync
with the manifest.

## When to Use

- When the user asks to browse, list, or install team skills.
- When the input names a specific skill to install.
- When extending the agent's capabilities with team-shared skills.
- When `team-setup` delegates `/team-skills --all` after initial configuration.

```text
$ARGUMENTS
```

## Core Process

### Setup

Read the file `.adlc/init-options.json` directly. Do NOT use glob, find,
or any file-search tool to locate it — search tools may silently skip
dotfile-prefixed path segments. Read the file at the exact relative path
`.adlc/init-options.json` from the current working directory.

If that read fails (file not found), walk up parent directories by reading
`../.adlc/init-options.json`, then `../../.adlc/init-options.json`,
and so on — up to 4 levels. Stop at the first successful read.

From the JSON, extract the `team_ai_directives` field:

```json
{
  "team_ai_directives": "/path/to/team-ai-directives"
}
```

The environment variable `TEAM_AI_DIRECTIVES` wins over the file. Next comes
`team_ai_directives` in `.adlc/init-options.local.json` (beside the file above,
untracked), then the tracked file. A relative value is relative to the project
root (the folder holding `.adlc/`).

If none of these sets `team_ai_directives`, STOP:

```
Team AI directives not configured.
Run: /team-setup
```

Path resolution is skill-local:

- `bash scripts/bash/setup-team.sh --json`
- `pwsh scripts/powershell/setup-team.ps1 -Json`

### Step 1: Read Skills Manifest

Read `{REPO_ROOT}/.skills.json` (where `{REPO_ROOT}` denotes the project
root — the directory where `.adlc/` lives) and `{TEAM_AI_DIRECTIVES}/.skills.json`
(team directives manifest). Merge both, with project-root entries taking
precedence. Parse the manifest sections (schema v2.0.0):

| Section | Description | Installed by `--all`? |
|---------|-------------|-----------------------|
| `default` | Local skills (in `skills/{name}/`) auto-installed during setup | Yes |
| `external` | Remote skills fetched by URL, installed on demand | Yes |
| `blocked` | Rejected — must never be installed | Never |

### Step 2: Show Available Skills

Present skills grouped by section. For each skill show:

- Name (the key, e.g. `github-actions` for local, `react-best-practices` for external)
- Description
- Whether it's already installed (check agent skills directory)

Format:

```
Team Skills from {TEAM_AI_DIRECTIVES}

Default (local, installed by --all):
  [installed] dbt-template - DBT project templates and best practices
  [available] github-actions - GitHub Actions CI/CD pipeline patterns
  [available] helm-charts - Helm chart patterns for Kubernetes
  [available] crossplane - Crossplane Composition and XRD patterns
  [available] external-secrets - External Secrets Operator patterns
  [available] gke-workload-identity - GKE Workload Identity patterns

External (remote, installed by --all):
  [available] react-best-practices - React performance optimization
  [available] web-design-guidelines - Web interface best practices
```

### Step 3: Validate and Install Selected Skills

Determine the install target from the arguments:

- **`--all`**: Install every `default` skill **and** every `external` skill,
  skipping anything in `blocked` and anything already installed.
- **A skill name**: Install that one skill directly.
- **No input**: Ask the user which skills to install.

Determine the agent's skills directory:
1. Read `.adlc/integration.json` to get the current agent
2. Use `{agent_folder}/skills/` as the destination

#### Security Validation (apply before any install)

For **every skill name** (local or external), validate the name is a safe plain
filename — reject and report any that:

- Contain path separators (`/`, `\`)
- Contain `..` traversal components
- Start with `.` or `..`
- Are absolute paths (`/abs`, `C:\`, `\\server\share`)
- Contain null bytes (`\0`)
- Contain colons (`:`) or Windows drive letters

**Fail closed**: if a skill name fails validation, skip that skill, report it as
`[unsafe]`, and exit non-zero after processing all skills. Do not install any
skills if validation fails for any requested skill — partial installs are not
allowed when security checks fail.

For **destination paths**, verify the resolved path stays inside the agent's
skills directory:

1. Resolve `{skills_dir}/{name}` to an absolute path
2. Compute the relative path from `{skills_dir}` to the resolved path
3. Reject if the relative path starts with `..` or escapes the skills directory
4. Reject if the destination or any parent directory is a symlink that resolves
   outside the project root

#### Install under the original name (no prefix)

For **local skills** (`default` list — names map to `skills/{name}/`):

1. Check the name against `blocked` first — refuse immediately if listed.
2. Validate the skill name is a safe plain filename (see Security Validation).
3. Validate the destination path stays within the skills directory.
4. Locate `{TEAM_AI_DIRECTIVES}/skills/{name}/SKILL.md`
5. Copy `SKILL.md` to `{skills_dir}/{name}/SKILL.md`

For **external skills** (`external` map — entries have a `url`):

1. Check the name against `blocked` first — refuse immediately if listed.
2. Validate the skill name is a safe plain filename (see Security Validation).
3. Validate the destination path stays within the skills directory.
4. Verify the entry's `url` starts with `https://` — refuse any other
   scheme (`http://`, `file://`, bare paths) and report it.
5. Validate the URL host is from a trusted source. Reject URLs with:
   - IP addresses (e.g., `https://1.2.3.4/`)
   - Localhost (`https://localhost/`)
   - Private/internal hostnames
6. Show the user the URL and destination, and ask for confirmation
   before downloading (preview first, no silent network fetch).
7. Download `SKILL.md` from the entry's `url` field with bounded reads:
   - Maximum download size: 1 MB (skills are text files)
   - Abort and report if the download exceeds the limit
8. Save to `{skills_dir}/{name}/SKILL.md`.
9. Never execute downloaded content — install means copy the file only.

Never install any skill listed in `blocked`. Skip skills already present at the
destination (report them as `[installed]`).

### Step 4: Confirm

```
Installed: github-actions
Location: .opencode/skills/github-actions/SKILL.md
Source: default (local:./skills/github-actions)
```

### Notes

- Default skills are installed via `--all`, typically invoked by `team-setup`
  after initial configuration or run manually at any time.
- Skills are installed under their original names — no `team-` prefix — so the
  on-disk name matches the manifest key.
- Skills from the `blocked` list are never installed.
- External skills are fetched over HTTPS from the URL in the manifest.

## Common Rationalizations

| Rationalization | Why it's wrong | Do this instead |
|---|---|---|
| "I'll add a `team-` prefix to installed skills" | Diverges the on-disk name from the manifest key, breaking lookups | Install under the original name; frontmatter `name` stays unchanged |
| "Search tools will find `.adlc/init-options.json`" | Glob/find silently skip dotfile-prefixed path segments | Read the exact relative path directly |
| "Blocked skills are just strong recommendations" | `blocked` means explicitly rejected on install | Never install blocked skills |
| "Default skills already auto-installed elsewhere" | Only `--all` (via team-setup or manual) installs them | Run `/team-skills --all` to onboard the default set |
| "I'll skip merging the project-root manifest" | Project entries are meant to override team defaults | Merge both manifests; project-root wins conflicts |
| "Skill names from the manifest are trustworthy" | Third-party frontmatter `name` is untrusted input — path traversal writes outside the project | Validate every skill name is a safe plain filename before use |
| "The destination path is obviously safe" | Symlinks and path normalization can escape the skills directory | Resolve and verify the absolute path stays inside the skills directory |
| "I'll just skip the unsafe skill and continue" | Partial installs after security failures leave the project in an inconsistent state | Fail closed: abort the entire install if any skill fails security validation |
| "HTTPS is enough for external skills" | Malicious hosts, oversized payloads, and SSRF are still possible | Validate the host, enforce download size bounds (1 MB), and preview before fetch |

## Red Flags

- Using glob, find, or grep to locate `.adlc/init-options.json` instead of reading the exact path.
- Renaming a skill or adding a `team-` prefix on install — install under the original name so it matches the manifest.
- Installing a skill listed under the `blocked` section.
- Writing skills to any directory other than the agent's configured skills folder.
- Proceeding past an unset `team_ai_directives` field instead of stopping with the config message.
- Fetching an external skill over a non-HTTPS URL.
- Installing a skill with a path-traversal name (e.g., `../../../etc/passwd`) without validation.
- Allowing a destination path to escape the skills directory via symlinks or traversal.
- Downloading external skills without size bounds or host validation.
- Continuing with partial installs after a security validation failure (must fail closed).

## Verification

- `.adlc/init-options.json` was read directly (no search tool) and `team_ai_directives` resolved to a path.
- Both `{REPO_ROOT}/.skills.json` and `{TEAM_AI_DIRECTIVES}/.skills.json` were merged; project-root entries won any conflicts.
- Each installed skill lives at `{skills_dir}/{name}/SKILL.md` with its original `name` in frontmatter (no prefix).
- No skill from the `blocked` section was installed.
- `--all` installed every `default` and `external` skill (skipping `blocked` and already-installed).
- A confirmation block was emitted showing the installed name, on-disk location, and source.
- Every skill name was validated as a safe plain filename (no path traversal, separators, or escape sequences).
- Every destination path was resolved and verified to stay within the agent's skills directory.
- External skill downloads used HTTPS only, with host validation and a 1 MB size bound.
- If any security validation failed, the install aborted with a non-zero exit and no partial install state.

## Configuration

- `TEAM_AI_DIRECTIVES` — Path to the team AI directives (overrides `.adlc/init-options.json`).
- `.adlc/init-options.json` — Project-level config file with `team_ai_directives` field.
- Default fallback: `team-ai-directives/` relative to project root.
- `scripts/bash/setup-team.sh` / `scripts/powershell/setup-team.ps1` — Skill-local path resolution (`--json` / `-Json`).

## 12-Factor Alignment

Factor XII (Team Capability) — manages team skill catalog and installation.
