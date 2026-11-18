# Subscriptions, entitlements and AI credits

Three plans, one App Store subscription group, one shared credit balance per
family. Everything below is enforced on the server — the database and the
backend — and the app only draws what the server says.

| | المجانية (Free) | أنيس بلس (Plus) | أنيس العائلة (Family) |
|---|---|---|---|
| Active children | 1 | 2 | 4 |
| رفيق القراءة | 3 new passages in the last 7 days (account) | credits | credits |
| لعبة الكلمات | 3 rounds per child in the last 24 hours | unlimited | unlimited |
| تحسين النطق · تصحيح الكتابة · تقييم الخط · اصنع قصتك | locked | credits | credits |
| Dashboard | basic | advanced + AI summary + تقرير الأسبوع | same as Plus |
| Credits per monthly period | — | 400 (trial 80) | 800 (trial 160) |

Free for everyone, outside the matrix: mini-games, achievements, the library,
the child's own dashboard view, re-reading stored passages and their questions.

Credit costs: اصنع قصتك 10 · new reading passage 5 · comprehension questions
(first generation only) 2 · pronunciation 2 · writing correction 2 ·
handwriting 3 · word game 0 · dashboard summary 0.

Every number in this file is a **row in a table**, not code. See
[Changing a number](#changing-a-number).

---

## Decisions

- **Products** (`plan_products`): `com.anees.plus.monthly`, `com.anees.plus.annual`,
  `com.anees.family.monthly`, `com.anees.family.annual`. Family ranks above Plus.
  Prices are never stored or shown by us — the app shows Apple's `displayPrice`.
- **7-day introductory trial**, offered only when StoreKit says the Apple account
  is eligible (`isEligibleForIntroOffer`). The billed price is the prominent line;
  the trial sits under it.
- **Credit periods are monthly**, counted from the latest transaction's purchase
  date. An annual plan gets its grant on each monthly anniversary, granted lazily
  on the next use or credits read — no scheduler. Unused credits expire at the
  period end (`rollover_max_credits` = 0).
- **Upgrade Plus → Family** is immediate (Apple). The family receives the
  difference (800 − 400) for the current period, and the period then runs to a
  month after the upgrade. **Downgrade** takes effect at the next renewal.
- **Expiry**: the balance is kept but cannot be spent. **Refund/revocation**:
  premium ends at once and a `revoke` ledger entry zeroes the balance.
  **Billing retry**: access continues only inside Apple's billing grace period.
  **Cancellation** only turns auto-renew off — access always runs to the
  verified expiry.
- **One family = one parent login**, one shared balance. Family Sharing off.
- **Children are never deleted to make room.** A child above the limit is
  *paused*: shown with a lock, dashboard readable, every activity refused.
  - Added at the limit → created paused.
  - Downgrade/expiry/refund → the newest are paused, the oldest stay active,
    until the parent chooses (behind the gate).
  - The parent may change which children are active once every 30 days, and only
    when the family has more children than the limit. The first choice after a
    downgrade, expiry or refund is always allowed.
  - Upgrade → paused children fill the new slots, oldest first.
- **No purchase, price or restore control outside the parent gate**, whatever the
  App Store category. Child-facing screens have one button: "لوليّ الأمر".

## Where the rules are enforced

| Rule | Database | Backend | App |
|---|---|---|---|
| Active-children limit | trigger on `children` (the app inserts children directly) | every request: `child_is_active` | lock in the picker; notice before adding |
| Feature per plan | — | `FeatureGate.check` → `feature_locked` | lock badge on the orbit, locked screen |
| Free quotas | `consume_free_quota` (per-family lock) | `CreditService.begin` | — |
| Credits | `reserve/capture/release_credits` (row lock, balance ≥ 0) | around the feature service | never shown to a child |
| Plan from Apple | `apply_subscription_state` | after signature verification | entitlement always from `GET /subscription` |

Every feature request is checked in this order: the child belongs to the caller →
the child is active → the plan includes the feature → a free quota or credits
cover it. Errors carry a stable code and a child-safe Arabic message:

| Code | HTTP | What a child reads |
|---|---|---|
| `feature_locked` | 403 | هذا النشاط متاح في أنيس بلس. اطلب من وليّ أمرك. (plan name from configuration) |
| `child_paused` | 403 | اطلب من وليّ أمرك تفعيل حسابك |
| `insufficient_credits` | 402 | أنيس يحتاج مساعدة وليّ أمرك (credits never mentioned) |
| `free_quota_reached` | 403 | استُخدمت 3 فقرات في آخر 7 أيام. … |
| `child_limit_reached` | 409 | (parent screens) |
| `idempotency_key_required` · `request_in_progress` · `idempotency_key_reused` · `already_processed` | 422 · 409 | (retry handling) |
| `subscription_linked_to_other_account` | 409 | (parent) the other account's email, masked: `s***@a***.test` |

## The data

Migrations, in order (all applied to the **local** stack only):

| File | What |
|---|---|
| `0007_plans_config.sql` | `plan_limits`, `plan_products`, `credit_costs`, `plan_quotas`, `feature_configurations` + their values |
| `0008_subscriptions_credits.sql` | `subscriptions`, `subscription_events`, `ai_credit_accounts`, `ai_credit_ledger` (append-only), `ai_usage_logs`, `free_quota_usage`; `children.paused_at/paused_reason/active_changed_at`; plan, credit and quota functions |
| `0009_active_children.sql` | the child-limit trigger, `reconcile_active_children`, `set_active_children`, `apply_subscription_state`; column grants on `children` (the app may write only name, age, avatar, level; no delete) |
| `0010_activity_functions_service_only.sql` | `touch_child_activity` / `add_child_time` executable by the service role only |
| `0011_quota_results_and_history.sql` | idempotent free-quota replays, `credit_history`, `active_switch_state` |
| `0012_stale_reservations_and_apple.sql` | `billing_settings`, `release_stale_reservations`, `subscriptions.last_signed_at` |
| `0013_account_deletions.sql` | account deletion: `account_deletions`, the wrong-password throttle, `purge_auth_traces` — see [account-deletion.md](account-deletion.md) |

Access: configuration tables are readable by signed-in parents and writable by
no client role. A parent reads their own subscription, balance, ledger and quota
use. `subscription_events` and `ai_usage_logs` are back-office only. Every
function is `security definer`, pins `search_path`, and is executable by the
service role alone. The ledger refuses UPDATE, DELETE and TRUNCATE, even from
the owner (except the cascade when an account is deleted — see
[account-deletion.md](account-deletion.md)).

## Changing a number

All of these take effect on the next request — no migration, deploy or release.
Run them in the Supabase SQL editor (the service role or the owner).

```sql
-- Plus keeps three children active instead of two
update plan_limits set max_active_children = 3 where plan = 'plus';

-- Family gets 1000 credits a month; Plus may carry 100 unused credits over
update plan_limits set monthly_credits = 1000 where plan = 'family';
update plan_limits set rollover_max_credits = 100 where plan = 'plus';

-- A story costs 8
update credit_costs set cost = 8 where operation = 'story_generation';

-- Free gets 5 passages in the last 7 days
update plan_quotas set allowance = 5 where plan = 'free' and operation = 'reading_passage';

-- Open writing correction to the free plan
update feature_configurations set enabled = true where plan = 'free' and feature = 'writing_correction';

-- Children may be re-chosen every 14 days
update plan_limits set active_switch_days = 14;

-- Pending reservations are given back after 15 minutes (minimum 2)
update billing_settings set int_value = 15 where key = 'stale_reservation_minutes';
```

The app reads plans, features, limits and quotas from `GET /plans` and
`GET /subscription`; nothing is written in Swift. The quota wording ("3 فقرات في
آخر 7 أيام") follows the number, and `scripts/fixtures/quota-wording.json` is
checked by both the backend and the iOS tests so the two cannot drift.

## Local subscriptions

`subscriptions.environment` is `production | sandbox | xcode | local`.

- `local` rows exist only for development: `supabase/seed-local/0002_local_subscription.sql`
  gives the sample parent سارة a local Plus row, so ليان and يوسف both stay active.
- `xcode` rows come from StoreKit testing in Xcode — signed by Xcode, not Apple.

Both count only when **both** halves agree:

- **Database:** `feature_configurations.accept_local_subscriptions` — `false` in
  the migration, set `true` only by `seed-local`. Never set in the cloud.
- **Backend:** `APP_ENV=local` (`accepts_local_subscriptions()` in
  `entitlement_service.py`), passed to every SQL call as `backend_accepts_local`.

`subscription_counts(environment, backend_accepts_local)` is the one function
that combines them; every plan, credit, quota and child-limit path goes through
it. With `APP_ENV=cloud`, a family whose only row is `local` is on the free plan
whatever the database flag says (`test_a_local_row_counts_for_nothing_when_app_env_is_cloud`).

## The credit flow

```
request with Idempotency-Key
  → owned child → child active → plan feature
  → free quota?  consume_free_quota(key)            → work → complete / release
  → credits?     reserve_credits(key)  (row lock)   → work → capture(result_ref) / release
  → otherwise nothing to meter
```

- **Reserve before, capture after.** Any failure — AI unavailable, invalid or
  unsafe output, too few questions — releases. A story is captured once saved,
  even if only its glossary failed.
- **Idempotency.** The app sends one key per user action (`ActionKey` on iOS),
  reused only when the response was lost or the server says it is still running.
  A repeated key returns the stored result (`result_ref`: the story, the
  attempt) and charges nothing. A retry while the first is running gets
  `request_in_progress`; a key whose action failed and was refunded gets
  `idempotency_key_reused`.
- **Stale reservations.** Anything pending longer than
  `stale_reservation_minutes` (default 10) is given back on the family's next
  use, under the same lock. A capture that arrives later finds it released, and
  the family keeps the credits. `release_stale_reservations(null)` sweeps every
  family for a future cron.
- **Comprehension questions** are charged on first generation only; reading
  stored questions needs no key and costs nothing.
- **Usage.** One `ai_usage_logs` row per metered operation: model, tokens,
  duration, outcome. Never shown in the app.
- **History** (`GET /credits/history`) lists spends, grants, expiries and
  refunds in the parent's words; failed actions that were given back are left out.

## Apple

The backend verifies everything with Apple's `app-store-server-library` (pinned
3.1.1): certificate chain to Apple's root certificates, ES256 signature, bundle
id, app Apple ID (production) and environment.

- `POST /subscriptions/verify` (parent token): the app sends
  `Transaction.jwsRepresentation` and, when it has it, the renewal info. If
  `appAccountToken` is the caller, the subscription is theirs. A restore onto a
  different Anees account links only if no account holds it; otherwise 409 with
  the other account's masked email.
- `POST /apple/notifications` (no token; trusted only through Apple's
  signature): processed once per `notificationUUID`. State comes from the
  verified transaction and renewal info, never from the notification type:
  revoked → active until the verified expiry → grace period → billing retry →
  expired. A notification for a deleted account (its `appAccountToken` is in
  `account_deletions`) is answered `account_deleted` and recreates nothing. An event signed before the newest one applied is recorded and skipped
  (`last_signed_at`); with the App Store Server API key, each notification is
  also confirmed against Apple's latest status.
- **Xcode data** is not signed by Apple and the library skips signature checks
  for it, so only a process with `APP_ENV=local` builds an Xcode verifier. A
  cloud process refuses a payload claiming to be from Xcode.

Environment variables (`backend/.env.example`):

| Variable | Needed for |
|---|---|
| `APPLE_BUNDLE_ID` | any verification (`com.anees.app`); empty → 503 `apple_not_configured` |
| `APPLE_APP_APPLE_ID` | production purchases |
| `APPLE_ROOT_CERTIFICATES_DIR` | production and sandbox (folder outside the repo with `AppleRootCA-G3.cer`) |
| `APPLE_ENABLE_ONLINE_CHECKS` | OCSP revocation checks (default true) |
| `APPLE_ISSUER_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_PATH` | optional: confirm notifications against Apple's latest status (`.p8` outside the repo; `*.p8` is git-ignored) |

## The app

- **StoreService** (StoreKit 2): products from the ids `GET /plans` lists;
  purchase with `appAccountToken` = the parent's id; `Transaction.updates`
  listened to from launch; a transaction is finished only after the server
  answers (or definitely refuses); pending and unverified unlock nothing;
  restore via `AppStore.sync`.
- **EntitlementStore** (on `AppSession`): plan, features, limit, paused children
  and credits from the server. Unknown means unlocked — the server still refuses.
- **The parent gate**: a multiplication of two Arabic number words (3–9, "كم
  يساوي ستة في سبعة؟"), a new question after every wrong answer, any digit
  script accepted. Required before the parent dashboard, plans, purchase,
  restore, managing the subscription, credits and history, choosing active
  children, and the Terms and Privacy links. A pass lasts for one presented screen.
- **Screens** (`ios/Anees/Features/Subscription`): overview, plans comparison,
  credits, credit history, choose active children; loading, empty, error and
  success states. Terms and Privacy URLs are in `ios/Anees/Core/LegalLinks.swift`.
- **Debug StoreKit configuration**: `ios/StoreKit/Anees.storekit`, used by the
  scheme's Run action and the tests, never part of the app target.
- **Kids Category**: built as if the app is in it. Outside it, Apple would not
  require the gate before purchases and external links, but we keep it either way.

## Tests

| What | Where |
|---|---|
| RLS isolation, no client writes, ledger immutability, balance ≥ 0, limits 1/2/4, paused at the limit, config changes, the 30-day rule, column grants, local rows, monthly/annual grants, rollover, grace/retry, upgrade (incl. 300 of 400 spent), refund, expiry, claimed restore, quotas, credit history, stale reservations, account-deletion cascade | `scripts/sql-harness/02_billing_tests.sql` |
| Two sessions racing for the last credits / the same key / the last child slot | `scripts/sql-harness/03_concurrency.sh` |
| A parent's token cannot award points or time | `01_rls_tests.sql`, `backend/tests/test_activity_recording.py` |
| Check order, error codes, idempotency, lost-response retries, capture/release, quotas, the local-subscription rule | `backend/tests/test_billing.py` |
| Apple's library on Xcode data; every notification type, ordering, restore, masking | `backend/tests/test_apple.py` |
| Weekly report, wording fixture | `test_weekly_report.py`, `test_wording.py` |
| Wording, action keys and retries through the real client, entitlements, access blocks, the gate | `ios/AneesTests/*` |
| Purchase, Ask to Buy, finishing, restore against StoreKit's test store | `StoreServiceTests` — **skip on a Mac with no Apple ID in Xcode** |
| Account deletion: nothing of the family left, the other untouched, password re-check and lock, retries | `04_account_deletion.sql`, `test_account_deletion.py`, `AccountDeletionTests` ([account-deletion.md](account-deletion.md)) |

## Before release

1. Apply `0006_dashboard.sql` to the cloud database, then `0007`–`0013`, in order.
   Never apply `supabase/seed-local`.
2. **Account deletion's audit-log purge.** In the cloud project, delete a test
   account from the app, then confirm
   `select auth_traces_purged from account_deletions order by completed_at desc limit 1`
   is `true` and `auth.audit_log_entries` no longer names it. If it is `false`
   (the hosted auth schema refused the database owner), decide with Supabase
   support how to purge or shorten those entries — the deletion itself works
   either way. See [account-deletion.md](account-deletion.md).
3. In the cloud database, confirm
   `select enabled from feature_configurations where feature = 'accept_local_subscriptions'`
   is `false` and `select count(*) from subscriptions where environment in ('local','xcode')` is 0.
4. App Store Connect: one subscription group with the four products (Family
   ranked above Plus), the 7-day free trial on each, the billing grace period
   turned on, an In-App Purchase key for the App Store Server API, and the
   notification URL `https://<api>/api/v1/apple/notifications` (Version 2) for
   production and sandbox.
5. Backend environment: the `APPLE_*` variables above; Apple's root certificates
   on the server.
6. Replace the placeholder Terms of Use and Privacy Policy URLs in
   `LegalLinks.swift`, and add both to the App Store listing.
7. Sign in to Xcode with an Apple ID and run `StoreServiceTests`; then a sandbox
   purchase, renewal, upgrade, refund and restore end to end.

## Known gaps

1. **Child deletion is removed.** The app cannot delete a child, by decision,
   pending whether parents need it. Deleting the account removes every child
   ([account-deletion.md](account-deletion.md)).
2. **Upgrade credits.** Plus → Family grants only the difference. Compared with
   what Apple charges pro rata, the family receives about 400 × (days on Plus ÷ 30)
   fewer credits than a fresh Family subscriber would. Kept as decided; revisit
   with real data.
3. **The purchase flow has not been exercised end to end.** StoreKit's test store
   serves an app only when it is signed for development; this Mac has no Apple
   ID in Xcode, so the purchase tests skip.
4. **Apple verification has not run against real Apple data.** Production and
   sandbox verifiers are built and wired, but only Xcode-environment data (which
   Apple does not sign) has gone through the library here.
5. **Word-game retries.** A round's options are not stored, so a retry after a
   lost response starts a new round — for a free-plan child, using another of
   their 3 rounds in 24 hours.
6. **Placeholder links.** Terms of Use and Privacy Policy point at example.com.
7. **The Kids Category decision is open.** The app is built as if it is in the
   Kids Category; the gate stays either way.
8. **Notification ordering race.** The signed-date guard reads, then writes; two
   notifications for one subscription in the same instant could slip past it. The
   App Store Server API key closes this.
9. **REFUND_REVERSED** restores access, but the balance zeroed by the refund
    comes back only with the next period's grant.
10. **Families who never return** have stale reservations released only by the
    sweep function; no cron runs it yet.
11. **Mini-games stay playable for a paused child** — they are local and free.
