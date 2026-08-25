# QA (Phase 19)

## Measurements, where earlier phases had unknowns

### Handwriting accuracy — was unmeasured, now measured

Phase 10 shipped the evaluator noting that its accuracy against real input was
not established. The project ships a 9,501-sample held-out set, so it did not
have to stay that way.

| | |
|---|---|
| **Top-1 accuracy** | **92.8%** |
| **Top-3 accuracy** | **98.8%** |
| Samples | 9,501 held out, 29 classes |

Weakest letters: **ذ 80.7%**, **د 82.0%**, ف 87.0%, ع 87.1%, غ 87.5%.
Strongest: ا 98.5%, ش 98.0%, ظ 97.7%.

The weak pairs are the confusion groups — ذ/د differ by one dot, ف/ق and ع/غ
likewise. That is the failure mode the Phase 10 feedback design already targets:
when the model reads ب as ت the advice is "راجع النقاط", not a generic retry.
The measurement says that design is aimed at the right problem.

**This is accuracy on dataset glyphs, not on photographs.** The gap Phase 10
named is narrower now but not closed: Hijja is clean scanned glyphs, and a phone
photo has shadows, ruled lines, and pencil. Measuring that needs photographs of
real children's writing, which the project does not have.

### The rejection band was tighter than it looked

Phase 10 set the ink-coverage ceiling at 0.15 from a 200-sample estimate showing
real glyphs at 0.008–0.107.

Re-measured across all 9,501: the true range is **0.0059–0.1475**. The ceiling
had a 1.7% margin above the real maximum — close enough that a slightly heavier
pen would have been refused as "unclear".

Widened to **0.18**: comfortably above every real glyph, and still barely half
the 0.343 that random noise produces, so the guard that stops a photograph of a
thumb being scored as ن is unaffected. Measured after the change, the band
refuses **0.00%** of real glyphs.

### The writing corrector's false positive — fixed and re-measured

Phase 8 measured the corrector "fixing" **أخيها → أخها**, on the sentence the
prompt already used as a few-shot example of *no* errors. Agreement merging
reduced how often it appeared but did not remove it.

أخيها is correct. The five nouns — أب، أخ، حم، فو، ذو — change their ending by
grammatical position, and after a preposition the ي is right. A false correction
is worse than a missed one: it tells a child that correct Arabic is wrong and
teaches them the wrong form.

Fixed in `src/spell_checker.py` — the source of truth, so both callers benefit —
and synced. Re-measured live:

| Sentence | Result |
|---|---|
| `لعبت هياء مع أخيها` | **0 errors, 3/3 passes** |
| `ذهبت مع أخي إلى السوق` | **0 errors, 3/3 passes** |
| `ذهب محمد الى المدرسه` (control) | **both real errors, 3/3** |

The control matters: a rule that stops false positives by making the corrector
timid would be a worse bug than the one it fixed.

### What the verification layer cannot do

`test_the_verification_layer_cannot_catch_a_grammatical_false_positive` exists to
document a limit rather than claim a defence.

أخيها → أخها passes every filter, and should: grounding sees the word in the
child's text, similarity sees a one-character deletion structurally identical to
a legitimate fix like قرا → قرأ, and the script check sees Arabic. Nothing there
distinguishes "deleted a letter that was wrong" from "deleted a letter that was
right" — only grammatical knowledge does, and the filters have none.

That is why the fix went into the prompt. A filter strict enough to catch this
would also reject قرا → قرأ.

## Coverage against the spec's test matrix

Every category the build spec names is covered:

| | |
|---|---|
| correct Arabic · incorrect Arabic · ambiguous Arabic | ✓ |
| empty input · long input · unsafe input | ✓ |
| malformed AI response · hallucinated correction · timeout | ✓ |
| authentication · authorization · database · safety · validation · errors | ✓ |

**No automated test calls a real provider.** Every AI test runs against
`ScriptedProvider` — the spec requires it, and beyond cost a non-deterministic
dependency makes a failing test unreproducible. The live measurements above are
one-off scripts, run deliberately, never part of the suite.

## Suites

```bash
./scripts/verify-all.sh
```

| Suite | Covers |
|---|---|
| `typecheck-ios` | Swift compiles — 59 files |
| `audit-ui` | design tokens, RTL, accessibility, touch targets, motion |
| `verify-logic` | Swift behaviour — 190 checks against real sources |
| `pytest` | backend — 297 tests |
| `verify-api-contract` | client and server agree on all 19 paths |
| `verify-sql` | RLS and constraints on a real Postgres |

## A toolchain hazard worth knowing about

Installing Xcode **broke every Swift verification script**, without a line of
them changing.

`xcrun` and the `swiftc` on `PATH` both shim through `xcode-select`, which had
switched to `Xcode.app` — and Xcode refuses to run anything until its licence is
accepted. The suites had been green for eighteen phases and went red the moment
the toolchain the team wanted was installed.

Both scripts now resolve the SDK and the compiler themselves, preferring the
Command Line Tools paths, which are real binaries at fixed locations and are what
the scripts were using all along. A verification suite should not depend on a
licence prompt.

## Still unverified, honestly

**The iOS app has never been built or run.** Xcode 26.6 is now installed, but its
licence has not been accepted — `sudo xcodebuild -license accept` needs a
password this process does not have. Until then: 59 files typecheck, every view
model is exercised over intercepted HTTP, and no pixel has been rendered.

The camera and microphone flows in particular cannot be verified headless at all.

**Pronunciation accuracy on children's voices is unmeasured.** The notebook's own
test was 21/28 on adult recordings. Children's voices are higher-pitched and less
consistent than the model's training data, so the real rejection rate for the
actual audience is likely worse. Measuring it needs recordings of children, which
the project does not have — and collecting them is a consent question, not an
engineering one.

**Generated Arabic is not checked for grammar.** Phase 11 produced a passage
containing "سمع صوته صديقه يطلبها", which is not clean. Safety, shape, and
grounding are all verified; grammar is not. Running generated text back through
the Phase 8 corrector would catch it, and is the obvious next step.
