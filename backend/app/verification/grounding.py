"""Grounding checks — is the model's answer actually about the input?

Distinct from safety. Safety asks "could this harm a child?". Grounding asks
"is this true of what the child wrote?". For a teaching app the second matters
just as much: a corrector that invents an error in a word the child never typed
teaches them to distrust it, and a child who is told they misspelled something
they spelled correctly learns the wrong lesson.

These also close the loop on prompt injection. The strongest defence is not
detecting an attack in the input — it is that a response which no longer matches
the child's text fails these checks and is discarded.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field

from app.verification.arabic import (
    clitic_variants,
    light_normalize,
    normalize,
    token_set,
)

logger = logging.getLogger(__name__)


@dataclass(frozen=True, slots=True)
class GroundingVerdict:
    """The result of checking a model response against its input.

    `kept` and `dropped` exist because grounding is usually partial: a corrector
    may find four real errors and invent a fifth. Discarding the whole response
    would throw away four correct corrections, so ungrounded items are dropped
    and the rest is kept.
    """

    ok: bool
    kept: list[dict] = field(default_factory=list)
    dropped: list[dict] = field(default_factory=list)
    reasons: list[str] = field(default_factory=list)


def verify_writing_errors(
    original_text: str,
    errors: list[dict],
    *,
    wrong_key: str = "wrong",
    correct_key: str = "correct",
) -> GroundingVerdict:
    """Keeps only corrections that refer to words the child actually wrote.

    Three ways an item is dropped:

    - the "wrong" word does not appear in the child's text at all, so the model
      invented it
    - the correction is identical to the original, so it corrects nothing and
      would confuse a child shown both
    - either side is empty

    Matching is done on normalised tokens expanded through their clitic forms,
    because Arabic attaches conjunctions, prepositions, and the definite article
    to the front of a word. A corrector legitimately reports "المدرسة" for a
    child's "مدرسه", or "قرأ" for their "وقرأ".
    """
    source = _expanded_tokens(original_text)

    kept: list[dict] = []
    dropped: list[dict] = []
    reasons: list[str] = []

    for error in errors:
        wrong = str(error.get(wrong_key, "")).strip()
        correct = str(error.get(correct_key, "")).strip()

        if not wrong or not correct:
            dropped.append(error)
            reasons.append("incomplete")
            continue

        # Compared with `light_normalize`, which preserves hamza, tā' marbūṭa,
        # and alif maqṣūra. Using the folding `normalize` here would treat
        # "الى" → "إلى" as no change and discard the app's single most common
        # correction.
        if light_normalize(correct) == light_normalize(wrong):
            dropped.append(error)
            reasons.append("no_change")
            continue

        normalized_wrong = normalize(wrong)

        if not (clitic_variants(normalized_wrong) & source):
            dropped.append(error)
            reasons.append("not_in_source")
            logger.info("dropped ungrounded correction: word absent from input")
            continue

        kept.append(error)

    return GroundingVerdict(ok=not dropped, kept=kept, dropped=dropped, reasons=reasons)


def verify_question(
    question: str,
    correct_answer: str,
    wrong_answers: list[str],
    *,
    expected_wrong: int = 3,
) -> GroundingVerdict:
    """Checks a generated multiple-choice question is answerable and fair.

    A question fails if:

    - the answer key is missing, or there is not exactly the expected number of
      distractors, which would break the UI's four-option layout
    - the correct answer also appears among the distractors, so two options are
      right
    - two distractors are the same, which quietly makes it a three-option
      question
    - the question text contains the answer, which `aneeswordgame.py` already
      guards against for the word game and which applies equally to story
      comprehension
    """
    reasons: list[str] = []

    if not question.strip():
        reasons.append("empty_question")
    if not correct_answer.strip():
        reasons.append("empty_answer")
    if len(wrong_answers) != expected_wrong:
        reasons.append("wrong_distractor_count")

    normalized_correct = normalize(correct_answer)
    normalized_wrong = [normalize(answer) for answer in wrong_answers]

    if normalized_correct in normalized_wrong:
        reasons.append("answer_duplicated_in_distractors")
    if len(set(normalized_wrong)) != len(normalized_wrong):
        reasons.append("duplicate_distractors")
    if any(not answer.strip() for answer in wrong_answers):
        reasons.append("empty_distractor")

    if normalized_correct and normalized_correct in normalize(question):
        reasons.append("question_leaks_answer")

    return GroundingVerdict(ok=not reasons, reasons=reasons)


def verify_story_vocabulary(story: str, vocabulary: list[dict]) -> GroundingVerdict:
    """Keeps only glossary entries for words the story actually contains.

    `StoryGenerator.explain_words` is instructed to pick words from the story,
    but instruction is not enforcement — a model will occasionally gloss a word
    it expected to be there. A child looking for that word and not finding it
    learns the glossary is unreliable.
    """
    source = _expanded_tokens(story)

    kept: list[dict] = []
    dropped: list[dict] = []

    for item in vocabulary:
        word = str(item.get("word", "")).strip()
        meaning = str(item.get("meaning", "")).strip()

        if not word or not meaning:
            dropped.append(item)
            continue

        if clitic_variants(normalize(word)) & source:
            kept.append(item)
        else:
            dropped.append(item)

    return GroundingVerdict(
        ok=not dropped,
        kept=kept,
        dropped=dropped,
        reasons=["not_in_story"] * len(dropped),
    )


def _expanded_tokens(text: str) -> set[str]:
    """Every token of `text`, plus each token's clitic-stripped forms."""
    expanded: set[str] = set()
    for token in token_set(text):
        expanded |= clitic_variants(token)
    return expanded
