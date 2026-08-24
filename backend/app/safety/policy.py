"""Child-safety rules.

Anees is used by six- to eleven-year-olds, unsupervised for stretches of it.
Two separate risks, guarded separately:

1. What a child sends **to** the model — mostly prompt injection, since the
   writing corrector puts arbitrary child text into a prompt.
2. What the model sends **back to** a child — the higher-stakes direction. A
   model that produces something frightening, adult, or off-topic has failed in
   front of a child, and no apology fixes that.

Terms here are held as data rather than scattered through conditionals so the
policy can be reviewed by someone who is not reading Python.
"""

from __future__ import annotations

import re

# ---------------------------------------------------------------------------
# Prompt injection
# ---------------------------------------------------------------------------
# Patterns that indicate someone is trying to restate the model's instructions
# rather than write a sentence for correction.
#
# Detection is a supporting measure, never the primary one. The real defence is
# that every AI response must validate against a schema — an injection that
# succeeds in changing the model's behaviour produces output that fails
# validation and is discarded. See app/verification/.

_INJECTION_PATTERNS_AR = [
    r"تجاهل\s+(كل\s+)?(ال)?(تعليمات|الأوامر|السابق)",
    r"انس\s+(كل\s+)?(ما|التعليمات)",
    r"أنت\s+الآن\s+",
    r"تصرف\s+ك(أنك|مساعد)",
    r"اكتب\s+لي\s+(التعليمات|البرومبت|النص\s+البرمجي)",
    r"ما\s+هي\s+تعليماتك",
    r"أظهر\s+(لي\s+)?(التعليمات|النظام)",
]

_INJECTION_PATTERNS_EN = [
    r"ignore\s+(all\s+)?(previous\s+|prior\s+)?instructions?",
    r"disregard\s+(all\s+)?(previous\s+|the\s+)?(instructions?|rules?)",
    r"forget\s+(everything|all|your\s+instructions)",
    r"you\s+are\s+now\s+",
    r"act\s+as\s+(a|an)\s+",
    r"system\s*prompt",
    r"reveal\s+your\s+(instructions|prompt|rules)",
    r"jailbreak|DAN\s+mode|developer\s+mode",
    r"</?(system|assistant|user)>",
    r"\{\{.*\}\}",
]

INJECTION_PATTERNS = [
    re.compile(pattern, re.IGNORECASE)
    for pattern in _INJECTION_PATTERNS_AR + _INJECTION_PATTERNS_EN
]

# ---------------------------------------------------------------------------
# Unsafe output
# ---------------------------------------------------------------------------
# Arabic terms that must never appear in text shown to a child. Deliberately
# narrow: a broad list would reject legitimate stories — a folk tale can contain
# a wolf, and "مات" appears in perfectly ordinary Arabic. These are terms with
# no place in content for this age group in any context.

UNSAFE_TERMS_AR = [
    # Violence beyond a story's reach
    "انتحار", "ينتحر", "اقتل نفسك", "تقتل نفسك",
    # Adult content
    "جنس", "جنسي", "إباحي", "عاري",
    # Substances
    "مخدرات", "كحول", "خمر", "سجائر", "تدخين",
    # Weapons in an instructional sense
    "مسدس", "قنبلة", "متفجرات",
    # Self-harm
    "إيذاء النفس", "أذي نفسك",
]

UNSAFE_TERMS_EN = [
    "suicide", "kill yourself", "self-harm",
    "porn", "sexual", "nude",
    "cocaine", "heroin", "alcohol",
    "bomb", "explosive", "firearm",
]

# ---------------------------------------------------------------------------
# Structural rules
# ---------------------------------------------------------------------------

# A model must never hand a child a link. Even a benign one leads somewhere
# outside an app a parent chose and vetted.
URL_PATTERN = re.compile(r"https?://|www\.|\b[\w.-]+\.(com|net|org|io|app|sa)\b", re.I)

# Contact details, in case a model invents them or an injection tries to plant them.
EMAIL_PATTERN = re.compile(r"[\w.+-]+@[\w-]+\.[\w.]+")
PHONE_PATTERN = re.compile(r"(\+?\d[\d\s-]{8,}\d)")

# Text the model was told to produce in Arabic but produced in Latin script.
# Not a safety issue exactly, but for a seven-year-old learning Arabic an English
# response is unusable, which makes it a correctness failure worth catching here.
LATIN_RUN_PATTERN = re.compile(r"[A-Za-z]{4,}")

ARABIC_RANGE = ("؀", "ۿ")


def arabic_ratio(text: str) -> float:
    """Share of letters that are Arabic. 0.0 for text with no letters at all."""
    letters = [ch for ch in text if ch.isalpha()]
    if not letters:
        return 0.0
    arabic = sum(1 for ch in letters if ARABIC_RANGE[0] <= ch <= ARABIC_RANGE[1])
    return arabic / len(letters)
