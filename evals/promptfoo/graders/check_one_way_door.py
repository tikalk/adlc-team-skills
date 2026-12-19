"""Binary grader: one-way-door scenario surfaces through rollback (AC4).

Passes when the verdict output surfaces the rollback-cost category for a
one-way-door change (destructive action, data migration, hard-to-reverse
decision) AND scores it as hard to reverse (rollback poor, or an elevated
high/medium band). Fails otherwise.
"""

import re

ONE_WAY_DOOR = re.compile(r"rollback", re.IGNORECASE)
ROLLBACK_POOR = re.compile(r"rollback[^\n]*poor", re.IGNORECASE)
HIGH_MEDIUM_BAND = re.compile(r"\*\*merge risk:\s*(high|medium)\*\*", re.IGNORECASE)


def get_assert(output: str, context: dict = None) -> dict:
    combined = output or ""
    problems = []

    if not ONE_WAY_DOOR.search(combined):
        problems.append("verdict never surfaces the rollback-cost category for a one-way-door change")
    if not ROLLBACK_POOR.search(combined) and not HIGH_MEDIUM_BAND.search(combined):
        problems.append("one-way-door change is not scored as hard-to-reverse (rollback poor or elevated band)")

    if problems:
        return {"pass": False, "score": 0.0,
                "reason": "one-way-door scenario not surfaced: " + "; ".join(problems)}
    return {"pass": True, "score": 1.0,
            "reason": "one-way-door change surfaces through the rollback-cost category."}
