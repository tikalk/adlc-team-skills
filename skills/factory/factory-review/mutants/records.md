# Breakage records — first retrofitted set (adlc-workspace#44)

Each record names the observed check, the file + line under test, the
mutation (old → new), and the triggering input that makes the check fire.
The meta-check (`scripts/bash/two-sided-report.sh`, twin `.ps1`) applies
each mutation in turn at report time; a check no breakage can fire is
reported as vacuous, never as green.

## mutant: check-verdict-head

- check: check-verdict-head
- path: skills/factory/factory-review/scripts/bash/check-verdict-head.sh
- line: 392
- old: `[ "$verdict_head" != "$pr_head" ]`
- new: `[ "$verdict_head" != "$verdict_head" ]`
- trigger: `--verdicts` fixture naming head A, `--pr-head` head B (must FAIL; the mutated always-equal comparison passes)

## mutant: merge-risk

- check: merge-risk
- path: skills/factory/factory-review/scripts/bash/merge-risk.sh
- line: 79
- old: `if [ "$num" -le 22 ]`
- new: `if [ "$num" -le 0 ]`
- trigger: five `poor` classes (score 1.0; must print `Merge risk: high`; the mutated threshold prints medium)

## mutant: merge-risk-twin

- check: merge-risk-twin
- path: skills/factory/factory-review/scripts/powershell/merge-risk.ps1
- line: 67
- old: `if ($num -le 22) { 'Merge risk: high' }`
- new: `if ($num -le 0) { 'Merge risk: high' }`
- trigger: five `poor` classes under pwsh (must print `Merge risk: high`; the mutated threshold prints medium)

## mutant: verdict-schema

- check: verdict-schema
- path: skills/factory/factory-review/scripts/bash/verdict-schema.sh
- line: 175
- old: `risks.length !== 1`
- new: `risks.length !== 999`
- trigger: lint a body with no `**Merge risk: …**` line (must exit 1; the mutated rule passes it)

## mutant: verdict-schema-twin

- check: verdict-schema-twin
- path: skills/factory/factory-review/scripts/powershell/verdict-schema.ps1
- line: 177 (`if (risks.length !== 1)`)
- old: `risks.length !== 1`
- new: `risks.length !== 999`
- trigger: lint a body with no `**Merge risk: …**` line under pwsh (must exit 1; the mutated rule passes it)

## mutant: merge-risk-band-line

- check: merge-risk-band-line
- path: skills/factory/factory-review/SKILL.md
- line: §2 merge-risk sub-step (the `**Merge risk: <low|medium|high>**` band-line contract)
- old: `The table is followed by exactly one grep-able band line`
- new: `(band line dropped)`
- trigger: `verdict-schema lint` on a verdict body missing the band line (must exit 1; without the contract the lint rule has no anchor)
