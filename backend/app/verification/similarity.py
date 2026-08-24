"""Similarity checks on proposed corrections.

The build spec's Phase 8 pipeline names a "similarity verification" step. This
is it, and the reason it matters is specific to teaching spelling.

A spelling correction is a small edit: a hamza moved, a tā' marbūṭa restored, a
plural ending fixed. When a model instead returns a *different word* — "ذهب"
corrected to "سافر" — it has rewritten the sentence rather than corrected it.
That is worse than unhelpful for a child: they are told a word they spelled
correctly is wrong, and shown a synonym as the "right spelling".

The grounding checks in `grounding.py` catch corrections aimed at words the child
never wrote. This catches corrections aimed at the right word that replace it
with a different one.
"""

from __future__ import annotations

from app.verification.arabic import ARABIC_LETTER_RANGE, light_normalize


def edit_distance(left: str, right: str) -> int:
    """Levenshtein distance.

    Written out rather than pulled from a dependency: it is fifteen lines, the
    inputs are single words, and the backend has no other use for a fuzzy-string
    package.
    """
    if left == right:
        return 0
    if not left:
        return len(right)
    if not right:
        return len(left)

    previous = list(range(len(right) + 1))

    for i, left_char in enumerate(left, start=1):
        current = [i]
        for j, right_char in enumerate(right, start=1):
            current.append(
                min(
                    previous[j] + 1,          # deletion
                    current[j - 1] + 1,       # insertion
                    previous[j - 1] + (left_char != right_char),  # substitution
                )
            )
        previous = current

    return previous[-1]


def similarity_ratio(left: str, right: str) -> float:
    """1.0 for identical strings, 0.0 for completely different ones."""
    longest = max(len(left), len(right))
    if longest == 0:
        return 1.0
    return 1.0 - (edit_distance(left, right) / longest)


def is_plausible_correction(
    wrong: str,
    correct: str,
    *,
    max_absolute_edits: int = 2,
    minimum_ratio: float = 0.5,
) -> bool:
    """Is `correct` a correction of `wrong`, or a replacement for it?

    Two ways to pass, because one rule alone fails at the extremes:

    - **At most two edits.** Short Arabic words are where most corrections
      happen — "قرا" → "قرأ", "ذهب" → "ذهبوا" — and a ratio test punishes them
      for being short. "ذهب" → "ذهبوا" is only 0.6 by ratio despite being a
      single legitimate plural fix.
    - **At least half the word preserved.** Longer words can absorb more than
      two edits and still be the same word, but not an unbounded number.

    Comparison uses `light_normalize`, which strips diacritics but keeps hamza,
    tā' marbūṭa, and alif maqṣūra — the distinctions being corrected. Folding
    them would make every real correction look like zero edits.
    """
    normalized_wrong = light_normalize(wrong)
    normalized_correct = light_normalize(correct)

    if not normalized_wrong or not normalized_correct:
        return False

    distance = edit_distance(normalized_wrong, normalized_correct)
    if distance <= max_absolute_edits:
        return True

    return similarity_ratio(normalized_wrong, normalized_correct) >= minimum_ratio


def is_arabic_word(text: str) -> bool:
    """Is this plausibly an Arabic word at all?

    A weak check, and deliberately labelled as such. It catches a correction
    that came back as Latin text, an empty string, or punctuation — not one that
    is Arabic-shaped but not a real word.

    Proper lexical validation needs an Arabic dictionary resource, which the
    repository does not contain: the only word list is
    `datasets/Anees_Curated_Word_Bank.csv`, 102 curated entries chosen for the
    word game rather than for coverage. Validating against it would reject
    almost every correct word in the language. The spec's "Arabic dictionary
    verification" step is therefore not implemented — see docs/writing.md.
    """
    stripped = light_normalize(text)
    if not stripped:
        return False

    letters = [ch for ch in stripped if ch.isalpha()]
    if not letters:
        return False

    return all(
        ARABIC_LETTER_RANGE[0] <= ch <= ARABIC_LETTER_RANGE[1] for ch in letters
    )
