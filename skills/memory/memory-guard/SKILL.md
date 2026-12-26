---
name: memory-guard
description: Layer 5 pre-tool-use deterministic policy evaluator hook skill — wraps memory-tools' memory-guard.{sh,ps1} for .hooks.json pre_tool_use wiring; evaluates a mutating tool call against the compiled bundle docs/memory/policies/memory-guard.yml and prints exactly one verdict line. mode (log-only|enforce) lives in .hooks.json, never here.
disable-model-invocation: true
scripts:
  sh: ../memory-tools/scripts/bash/memory-guard.sh --check
  ps: ../memory-tools/scripts/powershell/memory-guard.ps1 -Check
---

# memory-guard (hook wrapper)

Thin hook entrypoint for `.hooks.json` `pre_tool_use` entries of the form:

```json
{ "skill": "memory-guard", "matcher": "write|edit|bash", "timeout": 10, "mode": "log-only" }
```

The dispatcher runs the sibling `memory-tools` guard script (skill-local per
ADR-deterministic-pre-tool-policy-guard-for-memory; no script duplication —
this skill only declares the `scripts:` entry the dispatcher requires).
The guard reads one tool call JSON on stdin, evaluates the compiled policy
bundle, and prints one verdict line:
`{"decision":"deny|allow|warn","reason":"...","record":"..."}`.

- Exit codes: 0 allow/warn, 1 deny, 2 usage error.
- `mode` (`log-only|enforce`) is read from `.hooks.json` by the harness
  plugin (`adlc-cli/src/hooks.mjs`), never from the bundle.
- Flip to `enforce` only after a clean `memory-guard-replay` trace.
