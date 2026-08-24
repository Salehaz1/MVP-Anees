# لوحة الأهل — the parent dashboard (Phase 17)

`GET /api/v1/progress/child/{child_id}`

Every figure in one response, backed by the `child_progress` view rather than
seven queries, so the numbers are all from the same instant and cannot disagree
with each other.

## The error panel is the point

A parent looking at "87%" learns almost nothing actionable. A parent told their
child gets **hamza wrong fourteen times**, shown two examples, and told what to
practise, knows what to do on Saturday.

The mockup groups mistakes by *rule* — الهمزة، التاء المربوطة، الألف اللينة —
but `common_writing_errors` stores **word pairs**. The category has to be
derived.

It is derived by comparing the two spellings, not by asking a model. The
difference between المدرسه and المدرسة is exactly one character, and *which*
character says precisely which rule was missed. That is instant, free, and
cannot hallucinate.

`app/verification/error_categories.py` classifies into the same five categories
`src/spell_checker.py`'s prompt is scoped to, so the dashboard reports against
the taxonomy the corrector actually works from.

### The rule that needed its own case

A bare alif and a hamza-carrying form behave differently depending on whether the
character is **swapped** or **added**:

| | |
|---|---|
| `الى → إلى` | ا swapped for إ — **hamza** |
| `قرا → قرأ` | ا swapped for أ — **hamza** |
| `ذهب → ذهبا` | ا *added* at the end — **agreement**, the dual verb ending |

A bare alif carries no hamza information on its own; only the marked forms
(أ إ آ ء ؤ ئ) do. So substitutions use the full set including ا, while
additions and removals use only the marked forms. Getting this wrong classified
every dual-verb correction as a hamza mistake.

Similarly, `طالبان → طالبين` swaps ا for ي — characters belonging to two
different spelling sets, so no character rule matches. But the change sits in the
last two characters, and **Arabic endings carry grammar**, so an otherwise
unclassifiable ending change is agreement.

Fifteen cases across all six categories are covered by test.

Each group carries a `hint` saying what to do, and at most two examples. A parent
needs to recognise the pattern, not read every word their child has ever
misspelled.

## The weekly chart

Seven days, **always**, including the empty ones. A chart that omits quiet days
silently rescales itself and makes an inactive week look identical to a busy
one — the gaps are the information a parent came for.

Quiet days keep a 4pt stub so the week still reads as seven columns. When the
whole week is empty the chart is replaced by a sentence, because seven
zero-height bars look like a rendering failure.

Weekday labels are computed **server-side**, Saturday first. ICU reports Sunday
as first weekday for `ar_SA`, which would shift every bar one column off its
label — the same hazard `AppLocale.calendar` handles on iOS, resolved the same
way and asserted by test.

The chart is drawn by hand rather than with Swift Charts: it is seven bars and a
baseline, and Charts would need its own RTL handling for axis order, where an
`HStack` inherits the layout direction everything else already uses.

## An average over zero attempts is not zero

Showing "0%" for a child who has not tried writing yet reads as a **failing
grade** rather than an empty slate — precisely the wrong thing to show a parent
on day one. The card says "لم يبدأ بعد" until there is something to average.

Likewise a child with no rows at all yields an empty dashboard rather than an
error: checking on the first day should show zeros, not a failure.

## Failure is contained

The error panel is one section. If `common_writing_errors` is unreadable it
returns empty and the numbers still render — losing a panel should not lose the
dashboard.

---

**Every route published in Phase 6 is now implemented.** `PENDING_ROUTES` in
`test_api_contract.py` is empty, and the test that guards it stays so the next
deliberately-pending route is covered the moment it is declared.
