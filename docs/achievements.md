# إنجازاتي — achievements (Phase 16)

`GET /api/v1/progress/achievements?child_id=…`

## Criteria live in the database

Each row of the `achievements` catalogue carries its rule as `jsonb`:

```json
{"kind": "stories_created", "count": 10}
{"kind": "game_score", "threshold": 90}
```

Adding an achievement is then a migration, not a coordinated release of two
clients — which matters here because the iOS app and the backend ship
separately, and a badge that only one of them knows about is worse than no badge.

`AchievementService` maps each `kind` to a column in `child_progress` through
two tables rather than a chain of conditionals. A `kind` absent from both is
**logged and left locked**, so a catalogue row added by a newer migration than
the running code degrades to a locked badge instead of breaking the screen.

## What the view had to gain

Two of the ten seeded criteria could not be evaluated from `child_progress` as
it stood, so migration `0005` extends it:

- **`best_game_accuracy`** — the *maximum*, not the mean. "90% في لعبة الكلمات"
  is an achievement for reaching that once; averaging would make it harder the
  more a child plays, which punishes practice. A test asserts a child scoring
  90% then 40% still reads 90.
- **`activities_completed`** — a total across all six modules, read from
  `daily_progress` rather than summed over six tables, which is what that rollup
  exists for.

Keeping both in the view preserves the rule that the dashboard is one read. A
second query per evaluation would mean the numbers shown and the numbers judged
could come from different instants.

## Locked badges are shown, with progress

Every badge is returned, earned or not, each with a `progress` value from 0 to 1.

Hiding locked achievements removes the only thing that makes them motivating. A
child needs to see what is reachable — and *how close* they are. "7 of 10
stories" is actionable; a grey square is not.

The screen surfaces the **nearest** locked badge in its own card above the grid,
because "one more story" is something a child can act on this afternoon, while a
grid of grey badges just says "you have not done enough".

Locked badges are dimmed rather than replaced with a padlock: the child should
see *which* reward is waiting, not that something unnamed exists.

## When evaluation happens

Two moments, both chosen so a child is told at the point they care:

**On read.** Opening the achievements screen evaluates first, so a badge earned
by the activity just finished is already there.

**On finishing a game.** `GameSummary.achievements_unlocked` was declared in the
Phase 6 contract and is now populated, so the end-of-round screen can celebrate
immediately rather than waiting for the child to go looking.

Evaluation **never raises**. An achievement is a reward, not part of the
activity, and failing to award one must not fail the lesson the child just
completed. Concurrent evaluations conflict on the `(child_id, achievement_code)`
primary key rather than double-awarding — a test covers both.

## Not yet wired

The other four modules do not call `evaluate` on completion, so their badges
appear the next time the achievements screen is opened rather than at the moment
they are earned. Adding the call is one line each; it is deliberately left until
those modules have screens, since there is currently nowhere to show the
celebration.
