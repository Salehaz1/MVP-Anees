"""The corrector's prompt must stay identical to the original.

`app/prompts/writing.py` is a copy of `SpellChecker.SYSTEM_PROMPT`. The copy
exists because the backend cannot import `src/spell_checker.py` — that module
carries a direct OpenAI client, and Phase 7 requires every model call to go
through `ai_service`.

A copy drifts. This fails when it has, so the divergence is caught in CI rather
than as two subtly different correctors in production.
"""

from __future__ import annotations

import ast
import pathlib

import pytest

from app.prompts import WRITING_SYSTEM_PROMPT

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
ORIGINAL = REPO_ROOT / "src" / "spell_checker.py"


def extract_original_prompt() -> str:
    tree = ast.parse(ORIGINAL.read_text())
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef) and node.name == "SpellChecker":
            for item in node.body:
                if isinstance(item, ast.Assign) and any(
                    getattr(target, "id", None) == "SYSTEM_PROMPT"
                    for target in item.targets
                ):
                    return ast.literal_eval(item.value)
    pytest.fail(f"SYSTEM_PROMPT not found in {ORIGINAL}")


@pytest.mark.skipif(not ORIGINAL.exists(), reason="original module not present")
def test_prompt_matches_the_original_exactly():
    assert WRITING_SYSTEM_PROMPT == extract_original_prompt(), (
        "The backend copy has drifted from src/spell_checker.py. "
        "Run: python scripts/sync-writing-prompt.py"
    )


def test_prompt_still_covers_the_five_error_categories():
    """Guards against an edit that quietly removes a category.

    Each of these is a category the corrector is scoped to, and each is
    something `test_writing_service.py` has a case for.
    """
    for marker in ["الإملاء", "التنوين", "أل التعريف", "المثنى", "الجمع"]:
        assert marker in WRITING_SYSTEM_PROMPT, f"missing category: {marker}"


def test_prompt_still_forbids_inventing_corrections():
    """The instruction that stops the corrector marking correct writing wrong.
    Removing it would multiply exactly the false positives Phase 8 measured."""
    assert "لا تصححي شيء صحيح أصلًا" in WRITING_SYSTEM_PROMPT


def test_prompt_still_demands_json_only():
    """`ai_service` validates the response against a schema, so a prompt that
    stops asking for JSON turns every request into three failed attempts."""
    assert "JSON" in WRITING_SYSTEM_PROMPT


def test_prompt_protects_the_five_nouns():
    """The rule added in Phase 19, and why it exists.

    Phase 8 measured the corrector "fixing" أخيها to أخها — on the sentence the
    prompt already used as a few-shot example of *no* errors. أخيها is correct:
    the five nouns (أب، أخ، حم، فو، ذو) change their ending by grammatical
    position, and after a preposition the ي is right.

    A false correction is worse than a missed one here. It tells a child that
    correct Arabic is wrong and teaches them the wrong form.

    Re-measured after adding this rule: 0 errors across 3/3 passes on both
    "لعبت هياء مع أخيها" and "ذهبت مع أخي إلى السوق", while the control
    sentence still returned both of its real errors 3/3 — so the corrector was
    not made timid.
    """
    assert "الأسماء الخمسة" in WRITING_SYSTEM_PROMPT
    assert "أخيها" in WRITING_SYSTEM_PROMPT
    for noun in ["أب", "أخ", "حم", "فو", "ذو"]:
        assert noun in WRITING_SYSTEM_PROMPT, noun
