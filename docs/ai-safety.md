# AI and safety (Phase 7)

## One gateway

Every model call in Anees goes through `AIService`. Nothing else may call a
provider — not an endpoint, not a feature service.

The reason is not tidiness. Timeouts, retries, rate limiting, input screening,
output screening, and structured-output validation have to happen on *every*
call. Spread the provider call across six feature services and each of those has
to reimplement all six concerns, and the one that forgets the output safety
check is the one that shows a child something it should not have.

```
endpoint → feature service → ai_service → provider
```

The provider itself sits behind a protocol (`app/ai/provider.py`), so the build
spec's "keep the provider configurable" requirement holds: swapping vendors is
one new class and one setting. The audit found three different Groq client
patterns already in the repository — raw `openai.OpenAI` in `spell_checker.py`
and `aneeswordgame.py`, `langchain_groq.ChatGroq` in `rag.py`. This is where all
of that collapses into one.

## The pipeline

```
rate limit
  → input safety
    → provider  (timeout, retried on transient failure)
      → output safety
        → JSON extraction and schema validation
          → grounding  (in the feature service)
```

Anything that fails is **discarded, not repaired**. Redacting a URL out of an
otherwise-fine story leaves text still shaped by whatever made the model produce
a link.

## Three layers, three different questions

| Layer | Asks | Lives in |
|---|---|---|
| Safety | Could this harm a child? | `app/safety/` |
| Schema | Is this the shape we asked for? | `ai_service.complete_structured` |
| Grounding | Is this actually true of the child's input? | `app/verification/` |

### Safety

Input screening catches prompt injection and unsafe content before anything is
sent. Output screening catches unsafe terms, links, contact details, injection
echo, and — treated as a failure, not a warning — responses that are not in
Arabic. An English answer is unusable to a seven-year-old learning Arabic.

The unsafe-terms list is deliberately **narrow**. A broad list would reject
legitimate stories: a folk tale can contain a wolf, and "مات" appears in ordinary
Arabic. Tests assert that ordinary story vocabulary is not over-blocked, because
a guard that breaks the feature it protects is not a working guard.

### Schema validation is the real injection defence

Detecting injection in the input is best-effort — phrasings are unbounded, and
the patterns in `app/safety/policy.py` will never be complete.

But an injection only matters if it changes what the model *does*, and a model
that has been redirected stops emitting the exact JSON shape the schema demands.
The response fails validation and is thrown away, whether or not anyone
recognised the attack going in. Pattern matching is the supporting measure;
structured output is the guarantee.

### Grounding

Safety asks whether output could harm. Grounding asks whether it is *true of the
input*. For a teaching app that matters just as much: a corrector that invents an
error in a word the child never typed teaches them to distrust it, and a child
told they misspelled something they spelled correctly learns the wrong lesson.

`verify_writing_errors` drops corrections whose target word does not appear in
the child's text, and corrections that change nothing. Crucially it drops
*items*, not the whole response — discarding four real corrections to remove one
invented item would be worse than the bug.

## Two Arabic details that caused real bugs

**Two normalisation strengths, not one.** `normalize` folds أ/إ→ا, ة→ه, ى→ي so
two spellings of the same word match. But those are *exactly* the distinctions
Anees teaches. Comparing a correction through it reports "الى" → "إلى" as no
change, which discarded the app's single most common correction. `light_normalize`
strips only diacritics and is used to decide whether a correction changed
anything; `normalize` is used only to decide whether two strings are the same
word.

**Clitics attach to the front of Arabic words.** A child writes "وقرأ"; the
corrector reports "قرأ". Without expanding tokens through their clitic forms
(و ف ب ل ك and ال, which stack — "وبالمدرسة" carries three), every correction to
a prefixed word was discarded as a hallucination. Stripping stops above a
minimum stem length so "ولد" does not become "لد".

**The Arabic requirement applies to values, not the envelope.** JSON keys are
Latin by contract, so measuring the script ratio over a serialised response
rejected every well-formed structured reply. The check now runs on the parsed
string values.

Each of these has a named regression test.

## Rate limiting

Token bucket, 20 requests/minute sustained with a burst of 8, keyed on the
**parent account** — a parent with three children should not get three times the
AI budget, and the account is what the cost lands on.

A bucket rather than a fixed window: a window lets a caller spend the whole
allowance in the last second of one and again in the first second of the next, a
burst of double the intended rate.

**This is in-process.** With more than one worker each gets its own buckets and
the effective limit multiplies by the replica count. Acceptable for a single
instance; must move to a shared store before scaling out — a Phase 21 item.

## Retries

Only transient provider failures are retried, with exponential backoff. A
rate-limit response is **not** retried: hammering a provider that just throttled
you is how being throttled becomes being blocked.

## Testing

Every AI test runs against `ScriptedProvider`. The spec requires that automated
tests never call a real provider, and beyond cost, a non-deterministic dependency
makes a failing test unreproducible.

106 tests pass. The AI-specific ones cover: retry then success, persistent
failure, no-retry-on-429, timeout, unparseable output, schema violation,
conversational JSON wrapping, injection blocked before the provider is called,
unsafe output blocked before the caller sees it, and rate limiting enforced
before any billable call.

## Running without a key

`GROQ_API_KEY` is not set yet. The service starts anyway with a scripted
provider and logs a warning — the 14 non-AI endpoints stay usable and `/ready`
reports the gap. Get a key at <https://console.groq.com/keys> and add it to
`backend/.env`.
