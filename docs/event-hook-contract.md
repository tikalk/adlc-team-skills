# Event Hook Contract (`.hooks.json`)

Two sides, two repos:

- **This repo** declares the event and provides the handler's output
  (`.hooks.json` + `team-boot`'s boot scripts).
- **[adlc-cli](https://github.com/tikalk/adlc-cli)** implements
  and owns the injection side: the dispatcher, the generated per-agent
  plugins, injection mechanics, caching, and compaction re-injection.
  Requirements and bugs for that side belong there — not here.

> `.hooks.json` (top-level `hooks` key) is the canonical manifest name.
> `.events.json` with a top-level `events` key still reads as a deprecated
> alias until adlc-cli v3, and `.hooks.json` wins when both exist
> (adlc-cli#112).

## What this repo owns

**`.hooks.json`** (tracked):

```json
{
  "hooks": {
    "session_start":   [ { "skill": "team-boot", "timeout": 60 } ],
    "session_compact": [ { "skill": "team-boot", "timeout": 60 } ],
    "session_end":     [ { "skill": "team-levelup", "timeout": 120 } ],
    "file_edited":     [ { "skill": "team-boot", "timeout": 10, "matcher": "Edit|Write" } ]
  }
}
```

- Declares which skill handles each event and the handler timeout.
- Repos without it get commands only (no event wiring) on install.
- **`session_compact` is the compaction contract**: harness compaction can
  summarize the injected index away mid-session; declaring the event makes
  re-injection expected behavior rather than an accident. adlc-cli's
  adapters translate canonical event names per agent — an agent whose
  adapter has no `session_compact` mapping skips it (no wiring, no
  failure) until the CLI adds one. The double-injection guard is the
  plugin's job (CLI side).
- **`file_edited` is the draft-nudge contract** (see below). `matcher` is
  consumed only by agents that support it (e.g. claude-code `Edit|Write`);
  others ignore it.

**`team-boot`'s `scripts/boot.sh` / `boot.ps1`** — the handler:

- **Input**: CWD = project root; reads `.adlc/init-options.json`
  (relative path) and resolves `team_ai_directives` (`TEAM_AI_DIRECTIVES`
  overrides it).
- **Output** (stdout): the lean directives index wrapped in
  `<EXTREMELY_IMPORTANT>` tags — constitution titles, scope counts, the CDR
  count + topic map with one "Use when" trigger per record (no CDR rows), the skills registry, MCP servers and
  pending decisions. The static contract (Class Boots catalog, Team Context &
  Decisions, Decision Capture, Proportionality Gate, Trust Model) is emitted
  only when the project `AGENTS.md` lacks the lean-v1 contract section.
- **Degradation**: missing config or a broken directives path → a short
  "run /team-setup" notice, exit 0. Never blocks the session.
- **Dependency**: `jq` for the skills-registry section.

The handler's contract is exercised end-to-end by
`scripts/acceptance-test.sh` (scratch install → configure → assert the
emitted index).

## `file_edited`: the draft-nudge contract

Capture skills write decisions as drafts in `.adlc/drafts/{type}/` (class
boots only suggest the capture skill — they never write).
`file_edited` is only the **timely nudge toward the existing clarify skill**
— no counters, no state files, no new capture logic:

- **Trigger**: dispatcher sets `ADLC_EVENT=file_edited` and forwards the
  event payload (JSON) on stdin.
- **Filter**: the payload's file path must match `.adlc/drafts/**`; every
  other edit is silent (boot scripts echo nothing).
- **Output**: one `[pending-drafts]` line naming the matching skill —
  `adr→/architect-clarify`, `pdr→/product-clarify`, `chdr→/change-clarify`,
  `cdr→/team-levelup`, `evals→/evals-clarify`.
- **Payload shapes**: opencode `{file}` (flat), nested `{properties:{file}}`,
  claude-code `{tool_input:{file_path}}` — all extracted, fail-open silence
  on anything unparseable.

Per-agent delivery (adlc-cli owns the mechanics — this table documents the
contract each side must meet):

| Agent | Native hook | Nudge delivery |
|-------|------------|----------------|
| opencode | `file.edited` (generic `event` subscription — no named hook key) | stdout stashed by the plugin, injected into the last user message on the next `messages.transform` pass, before the session-start dedup guard |
| claude-code | `PostToolUse` + `matcher` | `hookSpecificOutput.additionalContext` (direct) |
| codex | `PostToolUse` | suppressed envelope — safe no-op until Codex documents a tool-hook output sink |
| cursor | `postToolUse` | suppressed envelope — safe no-op until Cursor documents a tool-hook output sink |

Session-start output must remain byte-identical when `ADLC_EVENT` is unset
— payload mode is additive only.

## Diagnosing a broken chain

In order:

1. `.adlc/init-options.json` exists and points at a real directory?
2. `jq` on PATH?
3. `bash .agents/skills/team-boot/scripts/boot.sh` from the project root —
   does it emit the index?
4. If yes but nothing appears in the session: the injection side failed —
   that's adlc-cli's territory (generated plugin not loaded, agent
   event wiring). File it there.
5. `scripts/acceptance-test.sh` verifies the whole loop from scratch.
