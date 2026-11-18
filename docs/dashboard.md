# لوحة التقدم — the progress dashboard

The third tab. One child at a time: the child's own view by default, and a
fuller view for the parent behind a short sum.

```bash
./scripts/verify-sql.sh          # child number, measured time, stored summary, RLS
backend/.venv/bin/python -m pytest backend/tests/test_dashboard.py
./scripts/verify-logic.sh        # the لوحة التقدم sections
```

## What is on it

| Section | Child's view | Parent's view | Source |
|---|---|---|---|
| Who | avatar, name, **child number** | same | `children.child_number` |
| Points and streak | two cards | same, plus total minutes | `children`, `child_progress` |
| Each activity | stars and a word (ممتاز، جيد جدًا، في تقدّم، لم تبدأ بعد) | percentage, bar, attempt count | `child_progress` |
| The week | bars, and "تعلّمتَ في ٤ أيام" | bars with minutes, active days, total | `daily_progress` |
| Summary | what they are good at, what to try next | summary and tips for home | `GET /progress/insights` |
| Spelling rules that recur | — | grouped, with examples | `common_writing_errors` |

Nothing on either view is invented. A child with no activity sees "لم تبدأ
بعد" and an empty week; a child with too little activity for a summary is told
how many more activities it needs.

## Every figure belongs to one child

- **Every table is keyed on `children.id`** and cascades from it. Deleting a
  child removes their attempts, days, achievements and stored summary.
  `scripts/sql-harness` asserts the cascade.
- **RLS** limits every read to the signed-in parent's own children. The new
  table, `child_insights`, has the same policies as the rest.
- **The two SQL functions that add to a child's day** (`touch_child_activity`,
  `add_child_time`) run with elevated rights, so RLS does not apply inside them.
  Migration 0006 makes both refuse a child the caller does not own. Before it,
  any signed-in parent who knew another child's id could add points to them by
  calling the function directly.
- **The dashboard screen is built with one child's id** and never given another.
  Switching child goes back through the child picker, which builds a new screen.
- **The mini-games' stars were per device.** Two siblings on one phone shared
  them. They are now stored under the child's id. Stars earned before this
  change stay under the old keys: there is no telling which child earned them.

## The child's number

`children.child_number`, from an identity column starting at 1001.

- **Assigned by the database** when the child is created.
- **Never changes.** `generated always`: Postgres rejects any update to it.
- **Never reused.** A sequence never hands out a value twice, including after
  the child holding it is deleted. A number a parent wrote down cannot come to
  mean another child.

Shown as "الرقم 1001", without a thousands separator: it is a label, not a
quantity.

## Time spent

It used to be guessed. Each activity added a fixed one to three minutes per
graded attempt, whatever actually happened, so the weekly chart was a count of
attempts in disguise.

Now the app times it. `ActivityStopwatch` runs while an activity's sheet is on
screen and the app is in the foreground, and reports the total once, when the
sheet closes, to `POST /progress/time`. Under five seconds is not reported (a
mis-tap). One sitting counts for thirty minutes at most (a phone left open);
the app, the backend and the database each enforce that cap.

Time alone does not finish anything: `add_child_time` adds seconds and never
points, streak days, or "activities completed". The chart draws a day with time
but no finished activity paler, and does not count it as an active day.

`daily_progress.seconds_spent` holds the seconds. `minutes_spent` stays, kept
as the seconds rounded up, so anything that read it still works. Days recorded
before the migration keep their old estimate; there is nothing truer to
replace it with.

## The AI summary

`InsightService`, through `ai_service` like every other model call.

- **The model words; it does not judge.** The service turns the child's records
  into plain statements ("تحسين النطق: 20 محاولة، متوسط 82%"; letters done
  well and letters to practise; the spelling rules that recur) and those are
  the whole of what the model sees. **No name, no id.**
- **Too little data gets no summary.** Under five graded attempts the answer is
  `not_enough`.
- **What a child reads is checked, not trusted.** Sentences for the child that
  contain a digit or خطأ، فشل، ضعيف are dropped. If none survive there is no
  summary at all.
- **Written at most once a day.** Stored in `child_insights` with a fingerprint
  of its evidence. Unchanged evidence reuses it with no model call; changed
  evidence regenerates once the stored one is a day old. If the provider is
  busy, the last stored summary is shown.

## The parent gate

A multiplication of two numbers written as Arabic words, from three to nine:
"كم يساوي ستة في سبعة؟". A wrong answer brings a new question with a different
answer. It accepts Western, Arabic-Indic and Persian digits. It stops a child
wandering in; it is not security.

The same gate (`ParentGate`, `ParentGatedSheet`) guards the parent view and,
separately, every subscription screen, purchase, restore and link out of the
app: a pass lasts for one presented screen, so opening the subscription screens
from the parent view asks again.

## What each plan sees

The server decides (`locked_features` on `GET /progress/child/{id}`) and
withholds what the plan leaves out — the app does not merely hide it.

| | Free | Plus · Family |
|---|---|---|
| Child view | points, streak, stars, the week chart; the AI card is replaced by a line from the owl — no price, no button | unchanged, with the AI card |
| Parent view | totals, minutes, percentages; **الاشتراك والرصيد**; the AI summary and tips, the recurring spelling errors and تقرير الأسبوع as locked cards with "عرض الخطط" (behind the gate again) | everything, plus **الاشتراك والرصيد** and **تقرير الأسبوع** |

**الاشتراك والرصيد**: the plan and its renewal or expiry date, the credit
balance every child shares, active children against the plan's limit ("2 من 2"),
and links to the credit history and the subscription screens.

**تقرير الأسبوع** (`GET /progress/weekly-report`, Plus and Family): the last seven
days against the seven before, from `daily_progress` and the activity tables —
no model. Minutes, active days and activities with their change; each
activity's attempts and average against the week before; the most practised,
best-scoring and needs-practice activity (at least two attempts to be judged).
An activity with two roles is named once, in one sentence ("الأكثر ممارسة،
ويحتاج إلى مزيد من التدريب: تحسين النطق").

The AI summary is Plus and Family only, costs no credits, and is still written
at most once a day per child. See [subscriptions.md](subscriptions.md).

## Found by running it

- **The summary never appeared at first.** With a 900-token limit the model's
  Arabic reply was cut off mid-sentence, and the provider rejected it as
  invalid JSON three times in a row. The limit is now 2000. The list lengths are
  no longer enforced by the schema either: a fourth strength used to fail the
  whole reply, and now the extras are simply trimmed.
- **The child's sentences came back in the third person** ("يقرأ ويستمع"). The
  prompt now asks for "أنت" with worked examples, and the live replies since
  speak to the child.
- **Restarting the backend signed parents out.** Not a dashboard bug, but the
  dashboard's two parallel requests made it reliable to hit. The first request
  after a restart started fetching the token-signing keys, and a second one
  arriving during that fetch was refused as a forged token. The app signs out on
  a 401. `JWKSCache` now makes concurrent requests wait for the one fetch;
  `test_concurrent_first_requests_wait_for_the_same_fetch` covers it.

## Known gaps

- **Level progress** still never moves; the dashboard does not show it.
- **The day boundary** is the database server's `current_date`. Not checked
  against Riyadh time.
- **Mini-games** are not on the dashboard. Their stars are per child now, but
  on the device only.
- **Migrations 0006–0012 are applied to the local database only.** The cloud
  project needs them, in order, before the release build talks to the new
  endpoints.
- **The weekly report is rolling** (the last seven days), like the chart, not a
  calendar week starting Saturday.
