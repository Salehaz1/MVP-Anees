"""Numbers in Arabic messages: counted nouns that follow the number.

The server-side twin of the iOS helpers in AppLocale.swift (`arabicCounted`)
and SubscriptionCopy.swift. Digits are **Latin** — "3 فقرات", not "٣ فقرات" —
because the app pins them (AppLocale: `ar_SA@numbers=latn`) and a message from
the server sits on the same screen as the app's own numbers.

scripts/fixtures/quota-wording.json holds the expected sentences; the backend
and the iOS tests both read it, so the two cannot drift apart.

The noun's form follows the number, by its last two digits:

    0        0 فقرات            plural (as the app writes zero)
    1        فقرة واحدة          singular, numeral dropped
    2        فقرتان              dual, numeral dropped
    3–10     3 فقرات            plural of paucity
    11–99    12 فقرةً           singular accusative
    100+     100 فقرة           singular (103 is like 3, 111 like 11)
"""

from __future__ import annotations

from dataclasses import dataclass


def digits(value: int) -> str:
    """Latin digits, as the app shows them."""
    return str(value)


@dataclass(frozen=True, slots=True)
class Noun:
    one: str           # فقرة واحدة
    two: str           # فقرتان
    two_genitive: str  # فقرتين — after آخر, في, من
    few: str           # فقرات   (3–10)
    many: str          # فقرةً   (11–99)
    base: str          # فقرة    (100, 200, …)


PASSAGE = Noun("فقرة واحدة", "فقرتان", "فقرتين", "فقرات", "فقرةً", "فقرة")
GAME_ROUND = Noun("جولة واحدة", "جولتان", "جولتين", "جولات", "جولةً", "جولة")
DAY = Noun("يوم واحد", "يومان", "يومين", "أيام", "يومًا", "يوم")
CHILD = Noun("طفل واحد", "طفلان", "طفلين", "أطفال", "طفلًا", "طفل")
MINUTE = Noun("دقيقة واحدة", "دقيقتان", "دقيقتين", "دقائق", "دقيقةً", "دقيقة")
ATTEMPT = Noun("محاولة واحدة", "محاولتان", "محاولتين", "محاولات", "محاولةً", "محاولة")


def counted(value: int, noun: Noun, *, genitive: bool = False) -> str:
    n = abs(value)
    if n == 0:
        return f"{digits(value)} {noun.few}"
    if n == 1:
        return noun.one
    if n == 2:
        return noun.two_genitive if genitive else noun.two
    last_two = n % 100
    if 3 <= last_two <= 10:
        return f"{digits(value)} {noun.few}"
    if 11 <= last_two <= 99:
        return f"{digits(value)} {noun.many}"
    return f"{digits(value)} {noun.base}"


def rolling_window(days: int) -> str:
    """"آخر 24 ساعة" / "آخر 7 أيام" — a rolling window, never "this week".

    Free quotas count the last N days from now, not a calendar week, so the
    wording must not promise a reset on a weekday.
    """
    if days == 1:
        return f"آخر {digits(24)} ساعة"
    if days == 2:
        return "آخر يومين"
    return f"آخر {counted(days, DAY)}"
