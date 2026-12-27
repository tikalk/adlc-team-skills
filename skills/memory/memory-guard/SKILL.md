---
name: memory-guard
description: Use when the .hooks.json pre_tool_use policy hook fires — evaluates one mutating tool call against the compiled bundle docs/adlc/memory/policies/memory-guard.yml and prints exactly one verdict line; mode (log-only|enforce) lives in .hooks.json, never here.
disable-model-invocation: true
scripts:
  sh: scripts/bash/guard.sh
  ps: scripts/powershell/guard.ps1
---

# memory-guard (hook wrapper)

Thin hook entrypoint for `.hooks.json` `pre_tool_use` entries of the form:

```json
{ "skill": "memory-guard", "matcher": "write|edit|bash", "timeout": 10, "mode": "log-only" }
```

The dispatcher runs this skill's shim, which executes the canonical
`memory-tools` guard implementation (single source of truth stays
skill-local in `memory-tools` per the runbook-scripts-stay-skill-local ADR —
this skill owns no guard logic, only the dispatcher bridge).

The guard reads one tool call JSON on stdin
(`{"tool":"write|edit|bash","path":"...","command":"...","attended":bool}`),
evaluates the compiled policy bundle, and prints exactly one verdict line:
`{"decision":"deny|allow|warn","reason":"...","record":"..."}`.

- Exit codes: 0 allow/warn, 1 deny, 2 usage error.
- `mode` (`log-only|enforce`) is read from `.hooks.json` by the harness
  plugin (`adlc-cli` `hooks.mjs`), never from the bundle.
- Flip to `enforce` only after a clean `memory-guard-replay` trace
  (replay sources the same canonical matcher, so replay and live
  evaluation can never diverge).
