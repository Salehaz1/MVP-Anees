"""Classifies a spelling correction into the category it teaches.

The parent dashboard's "أكثر الأخطاء تكرارًا" panel groups mistakes by *kind* —
الهمزة, التاء المربوطة, الألف اللينة — not by individual word. That grouping is
what makes the panel useful: knowing a child wrote الى wrong once is noise;
knowing they get hamza wrong fourteen times is a thing to practise.

`common_writing_errors` stores word pairs, so the category has to be derived.
It is derived by *comparing the two spellings* rather than by asking a model:
the difference between المدرسه and المدرسة is exactly one character, and which
character it is says precisely which rule was missed. That is cheaper, instant,
and cannot hallucinate.

The five categories match the ones `src/spell_checker.py`'s prompt is scoped to,
so the dashboard reports against the same taxonomy the corrector works from.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

from app.verification.arabic import HARAKAT, TANWIN


class ErrorCategory(StrEnum):
    HAMZA = "hamza"
    TA_MARBUTA = "ta_marbuta"
    ALIF_MAQSURA = "alif_maqsura"
    TANWIN = "tanwin"
    DEFINITE_ARTICLE = "definite_article"
    AGREEMENT = "agreement"
    OTHER = "other"

    @property
    def title(self) -> str:
        return {
            ErrorCategory.HAMZA: "الهمزة (أ / إ / ء)",
            ErrorCategory.TA_MARBUTA: "التاء المربوطة (ة)",
            ErrorCategory.ALIF_MAQSURA: "الألف اللينة (ى)",
            ErrorCategory.TANWIN: "التنوين (ـً)",
            ErrorCategory.DEFINITE_ARTICLE: "أل التعريف",
            ErrorCategory.AGREEMENT: "المطابقة (المفرد والمثنى والجمع)",
            ErrorCategory.OTHER: "أخطاء أخرى",
        }[self]

    @property
    def hint(self) -> str:
        """What a parent can actually do about it.

        A count without a next step is a report card. The panel exists so a
        parent knows what to practise this week.
        """
        return {
            ErrorCategory.HAMZA:
                "تدرّبا على الفرق بين أ و إ و ا في بداية الكلمة",
            ErrorCategory.TA_MARBUTA:
                "اسألاه: هل تُنطق الهاء تاءً عند الوقف؟ إذًا تُكتب ة",
            ErrorCategory.ALIF_MAQSURA:
                "تدرّبا على الكلمات المنتهية بـ ى مقابل ي",
            ErrorCategory.TANWIN:
                "راجعا تنوين النصب على الألف في نهاية الكلمة",
            ErrorCategory.DEFINITE_ARTICLE:
                "راجعا متى تحتاج الكلمة أل التعريف",
            ErrorCategory.AGREEMENT:
                "راجعا مطابقة الفعل للفاعل: مفرد، مثنى، جمع",
            ErrorCategory.OTHER:
                "راجعا هذه الكلمات معًا",
        }[self]


# Characters that distinguish each category. A correction that changes only
# characters from one of these sets is that category.
# Includes bare ا because a *substitution* between ا and a hamza-carrying form
# is a hamza mistake: الى → إلى swaps ا for إ.
_HAMZA_FORMS = set("أإآاءؤئ")

# Excludes bare ا. When a character is *added or removed* rather than swapped,
# a bare alif carries no hamza information — ذهب → ذهبا adds an alif, which is
# the dual verb ending, not a hamza fix. Only the marked forms indicate hamza.
_HAMZA_MARKS = set("أإآءؤئ")
_TA_FORMS = set("ةه")
_ALIF_MAQSURA_FORMS = set("ىي")


@dataclass(frozen=True, slots=True)
class CategorisedError:
    category: ErrorCategory
    wrong: str
    correct: str


def classify(wrong: str, correct: str) -> ErrorCategory:
    """Which rule does this correction teach?

    Checked most specific first. Tanwīn before hamza because a tanwīn fix
    (جدا → جدًا) adds a mark to an alif and would otherwise be read as a hamza
    change; the definite article before the character rules because adding ال
    changes length rather than a single character.
    """
    wrong = wrong.strip()
    correct = correct.strip()

    if not wrong or not correct:
        return ErrorCategory.OTHER

    # Tanwīn: identical once the tanwīn marks come off.
    if _strip(wrong, TANWIN) == _strip(correct, TANWIN) and wrong != correct:
        return ErrorCategory.TANWIN

    bare_wrong = _strip(wrong, HARAKAT)
    bare_correct = _strip(correct, HARAKAT)

    if bare_wrong == bare_correct:
        # Only vocalisation differed, which the corrector does not teach.
        return ErrorCategory.OTHER

    # Definite article added or removed.
    if bare_correct == f"ال{bare_wrong}" or bare_wrong == f"ال{bare_correct}":
        return ErrorCategory.DEFINITE_ARTICLE

    # Same length: the difference is character substitutions, and which
    # characters were swapped names the rule.
    if len(bare_wrong) == len(bare_correct):
        swapped = [
            (a, b) for a, b in zip(bare_wrong, bare_correct) if a != b
        ]
        if swapped:
            changed = {ch for pair in swapped for ch in pair}
            if changed <= _HAMZA_FORMS:
                return ErrorCategory.HAMZA
            if changed <= _TA_FORMS:
                return ErrorCategory.TA_MARBUTA
            if changed <= _ALIF_MAQSURA_FORMS:
                return ErrorCategory.ALIF_MAQSURA

            # An unclassified substitution confined to the last two characters
            # is an ending change, and Arabic endings carry grammar. طالبان →
            # طالبين swaps ا for ي in the dual ending; the characters belong to
            # two different spelling sets, but the change is number agreement,
            # not a spelling variant.
            last_changed = max(
                index for index, (a, b) in enumerate(zip(bare_wrong, bare_correct))
                if a != b
            )
            if last_changed >= len(bare_wrong) - 2:
                return ErrorCategory.AGREEMENT

    else:
        # Length differs. If the characters added or removed are all hamza
        # forms, the rule missed is still hamza — سماء → سما drops a ء, which
        # is a hamza mistake rather than an ending change.
        difference = _symmetric_difference(bare_wrong, bare_correct)
        if difference and difference <= _HAMZA_MARKS:
            return ErrorCategory.HAMZA

        # Otherwise a changed ending, which for the categories this corrector
        # teaches means number or gender agreement — ذهب → ذهبوا.
        if abs(len(bare_wrong) - len(bare_correct)) <= 3:
            shorter, longer = sorted([bare_wrong, bare_correct], key=len)
            if longer.startswith(shorter[: max(1, len(shorter) - 1)]):
                return ErrorCategory.AGREEMENT

    return ErrorCategory.OTHER


def _symmetric_difference(left: str, right: str) -> set[str]:
    """Characters present in one string but not the other, by count."""
    from collections import Counter

    left_counts = Counter(left)
    right_counts = Counter(right)
    return {
        char
        for char in set(left_counts) | set(right_counts)
        if left_counts[char] != right_counts[char]
    }


def _strip(text: str, pattern) -> str:
    return pattern.sub("", text)


def summarise(rows: list[dict], *, limit: int = 5) -> list[dict]:
    """Groups stored error pairs into categories, most frequent first.

    `rows` are `common_writing_errors` records: `wrong`, `correct`,
    `occurrences`.
    """
    totals: dict[ErrorCategory, int] = {}
    examples: dict[ErrorCategory, list[dict]] = {}

    for row in rows:
        wrong = str(row.get("wrong", ""))
        correct = str(row.get("correct", ""))
        count = int(row.get("occurrences", 0) or 0)
        if not count:
            continue

        category = classify(wrong, correct)
        totals[category] = totals.get(category, 0) + count

        # Two examples per category. A parent needs to recognise the pattern,
        # not read a list of every word their child has ever misspelled.
        stored = examples.setdefault(category, [])
        if len(stored) < 2:
            stored.append({"wrong": wrong, "correct": correct})

    ordered = sorted(totals.items(), key=lambda pair: pair[1], reverse=True)

    return [
        {
            "category": category.value,
            "title": category.title,
            "hint": category.hint,
            "occurrences": count,
            "examples": examples.get(category, []),
        }
        for category, count in ordered[:limit]
    ]
