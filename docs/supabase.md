# Supabase (Phase 5)

Project: `https://tmgdtlxpmllszkagpgzg.supabase.co`

## Applying the migrations

The migrations are **not applied yet**. Applying DDL needs the database password
or service-role key, which stays with the team. Two ways to run them:

**Supabase SQL editor** — paste each file in order:

1. `supabase/migrations/0001_initial_schema.sql` … `0006_dashboard.sql`
2. `supabase/migrations/0007_plans_config.sql` … `0012_stale_reservations_and_apple.sql`
   — plans, subscriptions, credits, active children ([subscriptions.md](subscriptions.md))
   then `0013_account_deletions.sql` — account deletion ([account-deletion.md](account-deletion.md))
3. `supabase/seed/0001_achievements.sql`

`supabase/seed-local/` is sample data for this Mac only — a sign-in with a
published password, and `0002_local_subscription.sql`, which turns on
`accept_local_subscriptions`. Never apply it to the cloud project.

**Supabase CLI:**

```bash
supabase link --project-ref tmgdtlxpmllszkagpgzg
supabase db push
```

Before running them against the real project, verify them locally:

```bash
./scripts/verify-sql.sh
```

That spins up a throwaway Postgres, applies the real migration files against a
stubbed `auth` schema, and asserts the security boundary actually holds — 19
checks covering RLS isolation, constraints, the signup trigger, streak logic, and
cascade deletes. It found a real bug during Phase 5 (an ambiguous `points`
reference in `touch_child_activity`) that would otherwise have surfaced only when
a child completed their first activity.

## Schema

Everything hangs off one ownership chain: `auth.users` → `parents` → `children` →
activity data. That is what makes the RLS policies uniform — there is exactly one
question to answer for any row: *does this belong to a child of the calling
parent?*

| Table | Holds |
|---|---|
| `parents` | one row per account, primary key **is** `auth.users.id` |
| `children` | profiles, age-constrained to 6–11 |
| `writing_attempts` / `writing_errors` | مصحح الكتابة — shaped to `spell_checker.py`'s output |
| `pronunciation_attempts` | محسن النطق — target vs predicted letter, calibrated probability |
| `handwriting_attempts` | مقيم الخط — score, grade, per-metric `jsonb` |
| `stories` / `story_questions` | اصنع قصتك — content, vocabulary, three-distractor MCQs |
| `reading_attempts` | رفيق القراءة — one row per session |
| `game_sessions` / `game_answers` | لعبة الكلمات |
| `achievements` / `child_achievements` | catalogue and earned badges |
| `daily_progress` | per-child-per-day rollup, powers streaks and the weekly chart |

### Two deliberate departures from the spec's table list

**`learning_levels` is an enum type, not a table.** There are exactly three
levels, they never change, and they are already an enum in Swift. A lookup table
would add a join to every child query to store three static rows, and would let
the database hold a level the app cannot represent. The spec's own rule — "do not
create unnecessary tables" — points the same way.

**`reading_progress` is a view, not a table.** The aggregate is fully determined
by `reading_attempts`. Storing both invites them to disagree after any partial
write. As a view it cannot drift.

Two more views exist for the parent dashboard: `child_progress` (every dashboard
figure in one read instead of seven) and `common_writing_errors` (أكثر الأخطاء
تكرارًا). All three are `security_invoker = true` — **a view without that runs as
its owner and hands out every row, straight through RLS.** The test suite asserts
all three respect the boundary.

## Row Level Security

RLS is the real boundary, not the FastAPI layer. The backend will hold a
service-role key that bypasses these policies, so an endpoint bug there could
otherwise expose every child in the system. Enforcing ownership in the database
means a mistake in application code leaks nothing.

Every table has RLS enabled — a table with it off is readable by anyone holding
the publishable key, which ships inside the iOS app.

Ownership is resolved by four `security definer` helpers (`owns_child`,
`owns_writing_attempt`, `owns_story`, `owns_game_session`). Each pins
`search_path`; without it a caller could place a malicious `children` table
earlier in their own search path and have a definer-rights function read it —
the classic security-definer escalation.

Verified behaviours:

- a parent sees only their own rows, across every table including detail tables
- a parent cannot insert a child under another `parent_id`
- a parent cannot reassign their child to another account
- a parent cannot write activity data against another parent's child
- `anon` (pre-sign-in, the role the shipped key maps to) can read nothing
- the achievement catalogue is readable but not writable by clients
- deleting an `auth.users` row cascades cleanly through every table
- subscriptions, balances, the credit ledger and quota use are readable only by
  their own family and writable by no client role; `subscription_events` and
  `ai_usage_logs` are not readable by clients at all
- the child-limit trigger, the 30-day rule, idempotent and race-free credit
  reservations: `scripts/sql-harness/02_billing_tests.sql` and `03_concurrency.sh`

## Configuration

The publishable key lives in `ios/Config/Secrets.xcconfig`, which is
**gitignored**. Create it from the example:

```bash
cp ios/Config/Secrets.example.xcconfig ios/Config/Secrets.xcconfig
```

The host is stored without a scheme because xcconfig treats `//` as a comment,
which silently truncates `https://…` to `https:`. `AppConfig` rebuilds the URL.

The publishable key is safe to ship — it grants nothing on its own, because every
table is behind RLS and `anon` is granted no access. It is kept out of git so the
repository carries no project credentials, which Phase 20's audit requires.

**The service-role key must never appear in the iOS app or in git.** It bypasses
every policy above. It belongs only in `backend/.env`, which is gitignored.

## The iOS client

`SupabaseAuthService` talks to GoTrue and PostgREST over `URLSession` rather than
using the Supabase Swift SDK. Reasons: Anees needs four auth endpoints and simple
CRUD, not realtime or storage; the project is developed in VS Code without Xcode,
where SPM dependencies cannot be resolved or compiled, so hand-written code is
verifiable by `scripts/typecheck-ios.sh` and an SDK's would not be. The cost is
manual token refresh, which `SupabaseAuthService.refresh(_:)` implements.

Child CRUD goes to PostgREST directly rather than through FastAPI. The spec's
rule is that the *LLM* is never reachable from the client, and it is not — every
AI call goes through FastAPI. Ownership-scoped CRUD is already protected by RLS,
a stronger boundary than an application check. If Phase 6 decides to centralise
it anyway, only `SupabaseAuthService` changes; the `AuthService` protocol does not.

Note that `children(forParent:)` sends **no** `parent_id` filter. RLS already
restricts the result to the caller's own children, and filtering client-side
would imply the server trusts a client-supplied owner id.

## Two dashboard settings still needed

**Email confirmation is on** (`mailer_autoconfirm: false`), so signup returns a
user with **no session** — the account does not work until the emailed link is
clicked. The app handles this: `RegisterView` shows a "check your email" state
rather than failing opaquely. To make development faster, turn on
*Authentication → Providers → Email → Confirm email* off in the dashboard.

**Google OAuth is disabled** (`external.google: false`). The approved login
mockup has a Google button, and it cannot work until the provider is enabled in
*Authentication → Providers → Google* with credentials from Google Cloud Console.
Until then the button says so explicitly rather than silently doing nothing.

## Running against mocks

`MockAuthService` is still wired in and selectable, so UI work does not need
network access or real accounts:

```
ANEES_USE_MOCK=1
```

Set it in the scheme's environment variables. DEBUG-only — a release build can
never ship on mock data.
