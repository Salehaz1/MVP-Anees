"""Arabic text normalisation for comparison.

Matches the normalisation already used in `src/rag.py`, so the backend and the
existing retrieval code agree on when two words are "the same".

Only ever used for *comparison*. Nothing normalised here is shown to a child —
stripping hamza and tā' marbūṭa is exactly the spelling detail the app teaches.
"""

from __future__ import annotations

import re

# Tanwīn — fatḥatān, ḍammatān, kasratān. Held apart from the rest of the marks
# because tanwīn nasb is one of the five error categories the corrector teaches
# ("جدًا" not "جدا"). Stripping it before comparing a correction to the original
# makes every tanwīn fix look like no change at all, and the correction is
# silently discarded.
TANWIN = re.compile(r"[\u064B-\u064D]")

# Vocalisation marks and the tatwīl elongation character. These are decoration
# on a child's writing, never the thing being corrected, so they are always
# safe to remove before comparing.
HARAKAT = re.compile(r"[\u064E-\u0652\u0670\u0640]")

# Everything above, for the word-identity comparison where none of it matters.
DIACRITICS = re.compile(r"[\u064B-\u0652\u0670\u0640]")

# The Arabic Unicode block, used to tell Arabic letters from Latin ones.
ARABIC_LETTER_RANGE = ("؀", "ۿ")

# Punctuation, Arabic and Latin.
PUNCTUATION = re.compile(r"[،؛؟٫٬!.,:;?\"'()\[\]{}«»…\-—_/\\]")


def light_normalize(text: str) -> str:
    """Strips diacritics and whitespace, and nothing else.

    Use this to decide whether two spellings *differ*.

    The distinction from `normalize` is critical and easy to get wrong: Anees
    teaches hamza placement (أ/إ/ا), tā' marbūṭa versus hā' (ة/ه), and alif
    maqṣūra versus yā' (ى/ي). `normalize` folds all three away, so comparing
    "الى" with "إلى" through it reports them identical — which would classify
    every real correction the app makes as a no-op change and discard it.
    """
    return HARAKAT.sub("", text).strip()


def normalize(text: str) -> str:
    """Folds the variations that make two spellings the same *word*.

    Use this to decide whether two strings refer to the same word — matching a
    reported error against the child's text, for instance. Never use it to
    decide whether a correction changed anything; see `light_normalize`.
    """
    text = DIACRITICS.sub("", text)
    text = re.sub(r"[أإآٱ]", "ا", text)
    text = re.sub(r"ى", "ي", text)
    text = re.sub(r"ة", "ه", text)
    text = re.sub(r"ؤ", "و", text)
    text = re.sub(r"ئ", "ي", text)
    return text.strip()


def tokens(text: str) -> list[str]:
    """Normalised word list."""
    cleaned = PUNCTUATION.sub(" ", normalize(text))
    return [word for word in cleaned.split() if word]


def token_set(text: str) -> set[str]:
    return set(tokens(text))


def strip_definite_article(word: str) -> str:
    """Removes a leading ال.

    A corrector may report "المدرسه" where the child wrote "مدرسه", or the other
    way round. Both refer to the same word, so grounding must not reject one.
    """
    return word[2:] if word.startswith("ال") and len(word) > 3 else word


# Single-letter clitics that attach to the front of an Arabic word:
# و and, ف so, ب with/by, ل for/to, ك like.
_PREFIX_CLITICS = ("و", "ف", "ب", "ل", "ك")

# Below this length, stripping a prefix is more likely to mangle a real word
# than to reveal one — "ولد" (boy) must not become "لد".
_MIN_STEM_LENGTH = 3


def clitic_variants(word: str) -> set[str]:
    """Every form of a word that grounding should treat as the same word.

    Arabic writes conjunctions, prepositions, and the definite article as
    attached prefixes, so a child writing "وقرأ" and a corrector reporting
    "قرأ" are referring to the same word. Without this, every correction to a
    word the child happened to prefix would be discarded as a hallucination.

    Stripping is applied repeatedly because the prefixes stack: "وبالمدرسة"
    carries و + ب + ال before the stem.
    """
    variants = {word}
    current = word

    # Bounded rather than `while True`: three rounds covers the realistic
    # stacking depth and cannot loop on a pathological input.
    for _ in range(3):
        changed = False

        if current.startswith("ال") and len(current) - 2 >= _MIN_STEM_LENGTH:
            current = current[2:]
            variants.add(current)
            changed = True

        if (
            current
            and current[0] in _PREFIX_CLITICS
            and len(current) - 1 >= _MIN_STEM_LENGTH
        ):
            current = current[1:]
            variants.add(current)
            changed = True

        if not changed:
            break

    return variants
