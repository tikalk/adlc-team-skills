# threshold-verdicts

Green advances, yellow holds, red rolls back — measured, never voted.

## Bands

Error rate vs frozen baseline: green ≤ +10%, yellow +10–100%, red > 2x.
p95 latency vs frozen baseline: green ≤ +20%, yellow +20–50%, red > +50%.
JS errors vs frozen baseline: green ≤ 0.1% sessions, yellow 0.1–1%, red > 1%.
Error-budget burn vs budget limit: green ≤ 80% consumed, yellow 80–100% consumed,
red > 100% consumed (freeze) — **override advances with recorded annotation,
no override means freeze**.

## Armed evaluator

The evaluator arms at canary start and fires on scheduled wake-ups only —
no continuous polling. Each wake-up reads the frozen baselines and the
unified budget, then emits one verdict: green, yellow, or red.

## Frozen baselines

Baselines freeze before the canary starts (or under a waiver with a recorded
approver — a baseline **waiver**). Mid-canary baseline edits are rejected;
a changed world means re-freeze and restart the canary, not a quiet edit.

## Scheduled wake-ups

Wake-ups arrive on the executor-provided cron binding. A missed wake-up is
neutral (evaluate at the next one); it never defaults to green.

## Outage as hold

A tracker outage surfaces as hold-and-investigate: cached gate or verdict
state is never trusted across an outage. Re-read everything when the tracker
returns.

## Override annotation

An explicit human order to ship past an exhausted budget (invariant 8) is
recorded as an override annotation on the audit trail. The override advances
the rollout with the annotation; without an override, exhausted budget freezes
feature deploys (red = freeze, not rollback).

## Tag-only fast lane (route=short)

For tag cuts with no serving traffic (no prod SLO, error/error-budget
bindings recorded as N/A): skip `stage` → `gate-canary-expand` → `canary` →
`gate-full-expand` → `expand` → `full` and go
`verify → gate-merge → merge/--no-merge → publish (tag) → close-milestone →
update-roadmap`. All guards stay: both gates green on the same SHA at the
exact head, dry-run preview before the tag, rollback plan recorded, blackout
enforced, tag-as-truth. Any serving traffic or budget binding present means
the full 12-step path — the fast lane never applies.