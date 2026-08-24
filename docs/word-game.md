# لعبة الكلمات — the word game (Phase 13)

`POST /game/start` · `POST /game/answer` · `POST /game/complete`

## What was reused

From `src/aneeswordgame.py`, verbatim: `COMMON_QUESTION_RULES`, `SELF_CHECK`, the
distractor rules with their worked تعاون example and the one-word constraint the
original marks "مهم جدًا", and the `_KNOWN_GENDER_FIXES` lookup table.

That table is worth calling out. Its comment records *why* it exists: the same
handful of Arabic gender slips (ما هي الشعور → ما هو الشعور) kept recurring, and
fixing them locally is cheaper than another API call. It is a measured decision,
carried over intact.

## Four model calls per question became one

The original generates the question, then the distractors, then verifies the
options, then sometimes regenerates the rejected ones. That is four or more round
trips per question — **forty for a ten-question game**, at the moment a child
presses start.

Groq's free tier returns 429 after a handful of calls. Measured in Phase 8: two
consecutive requests without ~35 seconds between them were throttled.

Two changes:

**Question and distractors in one call.** Both halves of the same prompt, asked
together.

**The verification pass is local.** `verify_question` already catches every case
the original's verification call looked for — the answer leaking into the
question, the answer repeated among the distractors, duplicate distractors, the
wrong count. Doing it in Python is free and deterministic. The one check it did
not cover, a multi-word distractor, is a `" " in distractor` test.

## Questions are cached, because the word bank is fixed

100 curated words that never change. A question generated for شجاع serves every
child who ever meets that word, so generation is a one-time cost per word rather
than a per-game one. A warm cache serves a round **without a single model call** —
there is a test asserting exactly that.

`word_game_questions` (migration `0004`) is shared reference content like
`achievements`: readable by any signed-in user, with **no insert policy at all**,
so a client cannot write to it even with a valid token. The backend writes with
the service role.

This is the first genuine use of `SupabaseREST.as_service()` since Phase 6. Every
other write in the app is ownership-scoped and belongs under RLS; this one is not
owned by any child, which is exactly the case that scope exists for.

The unique constraint is on `(word, question)`, not `word`: several phrasings per
word are wanted, since a child meeting شجاع twice should not see the identical
question. The same phrasing twice is waste.

## The answer key never leaves the server

`/start` writes one `game_answers` row per question — including the correct
answer — before returning anything. The response carries only shuffled options.

Grading in `/answer` compares against that stored row. The final score in
`/complete` is derived from the per-answer rows the server recorded, never from
a total the client reports.

Options are shuffled deterministically per row id, so returning to a question
shows the same order while the answer never sits in a fixed slot. A test starts a
twenty-question round and asserts the correct answer does not land in the same
position every time.

## Answers are compared on normalised text

A child typing ابداع for إبداع has the word right. Marking that wrong over a
hamza the option list itself may have rendered differently would be teaching the
wrong lesson — and unlike the writing corrector, spelling is not what this
exercise tests.

## Verified live

Word **سراب** (mirage), meaning from معجم الرياض:

> ما هي الظاهرة الطبيعية التي تُرى كمسطحات ماء على الأرض من بعيد لكنها ليست ماءً حقيقيًا؟
>
> نار · **سراب** · سحابة · ضباب

Four single words, all plausible natural phenomena, exactly one correct, and the
answer absent from the question. The opening is `ما هي` — feminine, agreeing with
الظاهرة, which is the class of mistake the gender table exists for.

One of the two attempted words did **not** survive verification and was
discarded. That is the intended behaviour and it is worth knowing the rate is
non-trivial: a cold cache will not always fill a full round, which is why
`MAX_GENERATED_PER_ROUND` bounds generation and the rest comes from cache.

## Warming the cache

Nothing pre-warms it yet. The first rounds after a fresh deploy will generate up
to three questions each and be short, filling in as children play. A warm-up
script that walks all 100 words once would fix that and is worth adding before a
demo — it is a hundred model calls spread over a few minutes, not something to do
at request time.
