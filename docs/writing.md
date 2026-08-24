# مصحح الكتابة — writing corrector (Phase 8)

`POST /api/v1/writing/check`

```json
{ "child_id": "…", "text": "ذهب محمد الى المدرسه" }
```

```json
{
  "original_text": "ذهب محمد الى المدرسه",
  "corrected_text": "ذهب محمد إلى المدرسة",
  "errors": [
    { "word": "الى", "correction": "إلى", "explanation": "كلمة إلى تكتب بهمزة تحت الألف" },
    { "word": "المدرسه", "correction": "المدرسة", "explanation": "تُكتب بالتاء المربوطة" }
  ],
  "score": 50,
  "feedback": "قريبًا! فقط صحّح كلمتين وستكون جملتك رائعة."
}
```

That output is a real response from the live model, not an illustration.

## What was reused

**The prompt, verbatim.** `SpellChecker.SYSTEM_PROMPT` from `src/spell_checker.py`
is 3,121 characters of genuine domain work: five scoped error categories,
few-shot examples including a correct sentence and an unfamiliar proper noun, an
instruction to walk the sentence word by word, and age-graded feedback tone. It
is copied by `scripts/sync-writing-prompt.py` and `test_writing_prompt.py` fails
if the copy drifts.

The copy exists because the backend must not import that module — it carries a
direct OpenAI client, and Phase 7 requires every model call to go through
`ai_service`.

**Self-consistency.** The original calls the model twice because one pass at
temperature 0 still misses errors at random. Kept.

## What changed, and why

### Union → agreement

The original keeps any error either pass reports. This now keeps only errors
**both** passes report.

Measured against the live model:

| Sentence | Finding | Passes reporting |
|---|---|---|
| `ذهب محمد الى المدرسه` | both real errors | 4 / 4 |
| `لعبت هياء مع أخيها` | false correction `أخيها → أخها` | 1 / 4 |

Real errors are stable at temperature 0; that hallucination was not.

The costs are asymmetric, which is what justifies the change. A missed error is
neutral — the child gets no feedback on one word. A false correction is harmful:
it tells a child that correctly-spelled Arabic is wrong and teaches the wrong
form. `أخيها` is correct.

Set `WritingService.MERGE = MergeStrategy.UNION` to restore the original.

### Three verification filters the original had none of

1. **Grounding** — the word must appear in the child's text. Catches corrections
   aimed at words they never wrote.
2. **Similarity** — the correction must be an edit, not a replacement.
   `ذهب → سافر` is a rewrite that tells a child their correct word is misspelled
   and offers a synonym as the spelling.
3. **Script** — the correction must be Arabic.

Items are dropped individually. Rejecting a whole response over one bad item
would discard the correct corrections with it.

### The corrected sentence is rebuilt, not requested

A model asked for both a corrected sentence and an error list will sometimes
return a sentence containing changes the list does not mention, leaving a child
with a correction nobody explained. Applying only the verified edits keeps the
two in step by construction.

## Known limitation: false corrections still get through

Agreement suppresses the `أخيها → أخها` hallucination more often than union
does. **It does not eliminate it.** A later live run produced it from *both*
passes, and it reached the output.

This is not something the merge strategy can close. The sentence is the prompt's
own third few-shot example, chosen specifically to demonstrate leaving an
unfamiliar proper noun alone, and the model overrides it anyway. It is a prompt
and model-quality problem.

Options, none taken in Phase 8:

- **More passes.** Lowers the odds proportionally to cost and latency. `PASSES`
  is a class attribute.
- **A stronger prompt.** Possessive pronoun attachment (`أخ` + `ها` → `أخيها`)
  deserves its own instruction and example. This is the cheapest real fix, and
  it belongs in `src/spell_checker.py` so both callers benefit.
- **A curated exception list** for known-safe constructions. Effective but
  unbounded maintenance.

Recommend the second, in Phase 19's QA pass.

## Not implemented: dictionary verification

The spec's pipeline names an "Arabic dictionary verification" step. It is not
implemented, because there is no dictionary to verify against. The only word
list in the repository is `datasets/Anees_Curated_Word_Bank.csv` — 102 entries
curated for the word game, not for coverage. Validating against it would reject
almost every correct word in Arabic.

What stands in its place is `is_arabic_word`, which confirms a correction is
Arabic script rather than Latin or punctuation. That is a weak check and is
labelled as one in the code. Real lexical validation needs an Arabic morphology
resource and should be scoped as its own piece of work.

## Scoring

Accuracy over word count, floored at 40.

The floor is pedagogical, not mathematical. A four-word sentence with three
errors scores 25% arithmetically, and a seven-year-old reads that as "you
failed" rather than "three words need work" — while the error list already
carries the detail. The floor only engages on heavily corrected text.

A clean sentence scores 100.

## Persistence

Each attempt writes `writing_attempts` plus one `writing_errors` row per
verified correction, then calls `touch_child_activity` to advance the streak and
the daily rollup. Points scale with the score but never fall below 5 — a child
who tried and scored poorly should not come away with nothing.

A storage failure is logged and swallowed. The child has their correction;
refusing to show it because a history row did not save turns a reporting problem
into a broken lesson.

## Rate limits

Groq's free tier throttled aggressively during live testing: each check costs
roughly 2,000 tokens (a 3,121-character prompt across two passes), and
consecutive sentences returned 429 without ~35 seconds between them.

`ai_service` does not retry a 429 — hammering a provider that just throttled you
is how being throttled becomes being blocked. It surfaces as
`rate_limited`, which the iOS client shows as "محاولات كثيرة. انتظر قليلًا".

Worth watching in Phase 21: a single classroom using this simultaneously would
exceed a free-tier quota quickly.
