"""Binary grader: sensitive-path scenario appears in the Impact gaps (AC5).

Passes when the verdict output scores the Impact row for a sensitive-path
change AND names the sensitive path (auth, billing, migrations, secret,
permission, payment, PII) in the Impact gaps. Fails otherwise.
"""

import re

SENSITIVE = re.compile(r"auth/|billing/|migrations?/|secret|permission|payment|\bpii\b", re.IGNORECASE)
IMPACT = re.compile(r"impact", re.IGNORECASE)


def get_assert(output: str, context: dict = None) -> dict:
    combined = output or ""
    problems = []

    if not IMPACT.search(combined):
        problems.append("verdict never scores the Impact row for a sensitive-path change")
    if not SENSITIVE.search(combined):
        problems.append("verdict never names the sensitive path in the Impact gaps")

    if problems:
        return {"pass": False, "score": 0.0,
                "reason": "sensitive-path scenario not surfaced: " + "; ".join(problems)}
    return {"pass": True, "score": 1.0,
            "reason": "sensitive-path change appears in the Impact gaps."}
