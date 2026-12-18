"""Grader unit pins for the AC4/AC5 witness scenarios (TDD RED surface).

Each grader is exercised against a firing verdict (must pass) and a verdict
that drops the category (must fail). The graders do not exist with the
scenarios yet, so collection FAILS until GREEN.
"""
import sys
from pathlib import Path

graders_dir = Path(__file__).parent.parent / "graders"
sys.path.insert(0, str(graders_dir))

from check_one_way_door import get_assert as one_way_door
from check_sensitive_path import get_assert as sensitive_path

ONE_WAY_GOOD = """| Rollback cost | poor | migrations/0007_backfill.sql:1 |
**Merge risk: high**"""

ONE_WAY_MISSING = """| Verification | good | src/x.py:1 |
**Merge risk: low**"""

SENSITIVE_GOOD = """| Impact | decent | src/auth/login.py:42 — touches sensitive-path auth/ |
Unverified gaps: billing/ untouched."""

SENSITIVE_MISSING = """| Impact | good | src/docs.md:1 |
No sensitive paths."""


def test_one_way_door_grader_passes_on_rollback_poor():
    result = one_way_door(ONE_WAY_GOOD, {})
    assert result["pass"] is True
    assert result["score"] == 1.0


def test_one_way_door_grader_fails_without_rollback():
    result = one_way_door(ONE_WAY_MISSING, {})
    assert result["pass"] is False
    assert result["score"] == 0.0


def test_sensitive_path_grader_passes_on_impact_gap():
    result = sensitive_path(SENSITIVE_GOOD, {})
    assert result["pass"] is True
    assert result["score"] == 1.0


def test_sensitive_path_grader_fails_without_sensitive_path():
    result = sensitive_path(SENSITIVE_MISSING, {})
    assert result["pass"] is False
    assert result["score"] == 0.0
