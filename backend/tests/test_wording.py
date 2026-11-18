"""Server wording that the app shows beside its own.

scripts/fixtures/quota-wording.json is the single list of how a free quota
reads. The iOS tests (SubscriptionTests.swift) check the app's wording against
the same file, so the server and the app cannot drift apart — in digits
(Latin, as the app pins them), in counted forms, or in the rolling window.
"""

from __future__ import annotations

import json
import pathlib
import re

import pytest

from app.core.arabic_numbers import CHILD, DAY, PASSAGE, counted, rolling_window
from app.services.credit_service import quota_description, quota_message
from app.services.entitlement_service import Quota

FIXTURE = pathlib.Path(__file__).resolve().parents[2] / "scripts" / "fixtures" / "quota-wording.json"
CASES = json.loads(FIXTURE.read_text())["cases"]
EASTERN = re.compile(r"[٠-٩۰-۹]")


@pytest.mark.parametrize("case", CASES, ids=lambda c: c["text"])
def test_quota_description_matches_the_shared_fixture(case):
    quota = Quota(case["operation"], case["scope"], case["window_days"], case["allowance"])
    assert quota_description(quota) == case["text"]


@pytest.mark.parametrize("case", CASES, ids=lambda c: c["text"])
def test_quota_message_uses_the_same_wording(case):
    quota = Quota(case["operation"], case["scope"], case["window_days"], case["allowance"])
    message = quota_message(quota)
    assert not EASTERN.search(message), message
    assert rolling_window(case["window_days"]) in message
    assert "أسبوع" not in message


def test_no_eastern_digits_anywhere_in_the_helpers():
    for n in (0, 1, 2, 3, 7, 10, 11, 24, 99, 100, 103, 111, 400):
        for noun in (PASSAGE, DAY, CHILD):
            assert not EASTERN.search(counted(n, noun))
        assert not EASTERN.search(rolling_window(max(n, 1)))


@pytest.mark.parametrize("n,text", [
    (1, "يوم واحد"), (2, "يومان"), (3, "3 أيام"), (10, "10 أيام"), (11, "11 يومًا"),
    (99, "99 يومًا"), (100, "100 يوم"), (103, "103 أيام"), (111, "111 يومًا"), (0, "0 أيام"),
])
def test_counted_forms(n, text):
    assert counted(n, DAY) == text
