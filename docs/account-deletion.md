# Account deletion

App Store guideline 5.1.1(v): an app that creates accounts must let people
delete them in the app. In Anees the parent deletes the whole family account —
the parent, every child and everything they did. Migration `0013`, backend
`app/services/account_service.py`, iOS `ios/Anees/Features/Account`.

## The rule: what is deleted, what is kept

**Everything about the family is deleted. What is kept identifies no one and is
needed either for Apple's notifications or as proof the deletion happened.**

| Deleted (one transaction, by cascade from `auth.users`) | Kept |
|---|---|
| `parents` (name, email), `children` | `account_deletions`: the deleted user's id, requested/completed times, attempts, whether Apple was still billing, whether Auth's traces were purged. No end date. |
| writing (+ errors), pronunciation, handwriting, stories (+ questions), reading, word game (+ answers), achievements, daily progress, insights | `subscription_events`: Apple's notification log — Apple's transaction ids and product, `parent_id` set to null by the cascade. Needed so a resent notification is processed once, and for a refund dispute. |
| `subscriptions`, `ai_credit_accounts`, `ai_credit_ledger`, `ai_usage_logs`, `free_quota_usage`, `account_deletion_throttle` | |
| Supabase Auth: identities, sessions, refresh tokens, one-time tokens, MFA | |
| Supabase Auth's audit log entries for the user and any PKCE flow state (`purge_auth_traces`, best effort — see below) | |

Why keeping nothing else is enough: Apple sells the subscription and keeps the
payment and tax records, so we hold no invoice to retain. Credits have no cash
value, so the ledger is not a financial record. Children's data must go on the
parent's request (COPPA, Saudi PDPL, GDPR) unless a law requires keeping it,
and none does here. *Not legal advice — have the policy reviewed.*

Nothing is stored in Supabase Storage (it is off), and recordings and
handwriting photos are never stored.

## The flow

**App** (behind the parent gate, two entry points: the "الحساب" card at the end
of الاشتراك والرصيد, and "حذف الحساب" under تسجيل الخروج on the child picker):

1. What will be deleted, by name for the children; "لا يمكن التراجع".
2. If Apple still bills a subscription (the server's answer, or StoreKit's
   current entitlements on this device): the plan and renewal date, that
   deleting does not cancel it, "إدارة الاشتراك في App Store"
   (`manageSubscriptionsSheet`), and a switch the parent must turn on.
3. Type «حذف» (diacritics, elongation and any alef form accepted) and the
   account password. The red button is enabled only with both.
4. Loading (the sheet cannot be swiped away), then the result:
   - wrong password → «كلمة المرور غير صحيحة، ولم يُحذف شيء. بقيت لك 4 محاولات.»
   - locked → «… حاول مرة أخرى بعد 15 دقيقةً.»
   - failed → «تعذّر حذف الحساب الآن، ولم يُحذف شيء.»
   - answer lost → «… فلا نعرف إن كان الحذف قد تمّ. أعد المحاولة، فإعادة المحاولة آمنة»
   - deleted → «حُذف حسابك», with the App Store reminder when it applies.
5. On "deleted", the device is cleared at once: the Keychain session,
   entitlements, StoreKit's last answer, every `anees.games.*` record, the URL
   cache and leftover `anees-*.wav` recordings. "العودة إلى تسجيل الدخول"
   returns to sign-in. Kept: whether the introduction was seen and whether the
   orbit was turned once (about the device, not the family).

**Backend** — `GET /api/v1/account/deletion` (warning and lock state) and
`POST /api/v1/account/delete` `{password}`. The account is always the token's;
the body accepts nothing else.

```
already gone (admin GET → 404)?   → "deleted"            retry after a lost answer
locked?                           → 429, nothing deleted
password (Supabase Auth sign-in)  → wrong: 403, count it; 5th wrong: 429
record account_deletions
admin DELETE /auth/v1/admin/users/{id}   one transaction, cascades everything
   └ no answer? look again: gone → done · present → 503 nothing deleted
                                  · cannot tell → 503 account_deletion_unknown
purge_auth_traces, complete_account_deletion   (failures logged, never reported)
```

None of the errors is a 401, so the app never signs out on a wrong password.
The password is a `SecretStr`, never logged; the session the check opens is
signed out at once.

**Wrong passwords**: 5 in 15 minutes lock deletion for 15 minutes, per account,
in the database (`account_deletion_throttle`, so every backend replica agrees).
Both numbers are `billing_settings` rows:

```sql
update billing_settings set int_value = 3 where key = 'deletion_password_max_failures';
update billing_settings set int_value = 30 where key = 'deletion_password_lock_minutes';
```

**Apple, afterwards**: a notification whose `appAccountToken` is a deleted
account is answered 200 with outcome `account_deleted`; nothing is recreated.
If the parent signs up again and restores, `/subscriptions/verify` links the
subscription to the new account (no account holds it). Their remaining paid
time continues; credits start from a new grant.

## Tests

| What | Where |
|---|---|
| Two families with a row in every table; A deleted the way the backend does; every uuid column in `public` and `auth` searched for A's ids; B unchanged down to its audit entries; nothing can recreate A; throttle, window, lock and settings; closed to `anon`/`authenticated` | `scripts/sql-harness/04_account_deletion.sql` |
| Order of steps, wrong password, lock, per-account lock, reset on success, retry after a lost answer, Auth failing before/during/after, Auth throttling, purge failing, body cannot name an account, no token, no service key, password never logged, preview, wording | `backend/tests/test_account_deletion.py` (Supabase faked at HTTP level) |
| A notification for a deleted account | `backend/tests/test_apple.py` |
| The screen's rules and every server answer; local data cleared only after the server confirms; the real client's request; a 403 never signs out | `ios/AneesTests/AccountDeletionTests.swift` |
| Screenshots, iPhone 17 Pro and iPhone SE | `docs/screenshots/account-deletion/` (`AccountDeletionScreenshots`) |

Verified once end to end against the local stack (real GoTrue, PostgREST and
Postgres): two wrong passwords deleted nothing, the right one deleted, the retry
answered `deleted`, nothing of the family was left in any table, the other
family was unchanged, the audit log no longer named the account, and the
password no longer signed in.

## Known limits

- **The old access token stays valid until it expires** (Supabase JWTs are
  stateless, 1 hour). It reaches nothing: every row is gone, and the app has
  already discarded it.
- **The audit-log purge may be refused on the hosted project.** Locally the
  database owner may delete from `auth.audit_log_entries`; on Supabase's hosted
  platform the auth schema may be closed to it. The purge then records
  `auth_traces_purged = false` and logs a warning; the deletion still succeeds.
  Release checklist item in [subscriptions.md](subscriptions.md).
- **Supabase Auth's sign-in rate limit is per IP**, and the password check comes
  from the backend's IP. At scale, many parents deleting at once could hit it
  (answered `password_check_busy`, not counted as a wrong password).
- **An account without a password** (a future Google sign-in) cannot pass the
  check; it is answered `password_unavailable`. Add re-authentication for that
  provider before enabling it.
- **A request still in flight** when the account is deleted fails on the
  missing parent row and recreates nothing (proved in the harness).

## For the privacy policy

Points to cover when writing the policy (verify each against the current
Supabase plan and Groq terms first):

- **Deletion** is in the app (parent area, behind the parent gate) and is
  immediate and permanent for the account, every child's profile and progress,
  the credits and the link to the App Store subscription.
- **Backups.** The live database forgets the family at once, but Supabase's
  automatic backups keep a copy until they expire. The period depends on the
  Supabase plan — daily backups are kept 7 days on Pro, 14 on Team and up to
  30 on Enterprise, and point-in-time recovery adds its own window. State the
  period of the plan in use ("deleted data may remain in encrypted backups for
  up to N days, after which it is gone").
- **What is kept after deletion**: a record that an account was deleted and
  when (an internal id, no name or email), and App Store notification metadata
  (Apple's transaction ids, product, dates), with no link to a person.
- **Groq** (AI processing). To generate stories, reading passages, questions,
  writing corrections and the parent summary, the backend sends Groq the text
  the child wrote or the idea they typed, the learning level and, for the
  summary, the child's activity figures. No name, email, account id or child id
  is sent. Groq is a processor; check and cite its current data-retention and
  training terms (and whether a zero-retention option applies to the account)
  when writing the policy.
- **App Store subscriptions** are billed and managed by Apple; deleting the
  account does not cancel them, and the app says so before deleting.
- **Voice recordings and handwriting photos** are processed and discarded, never
  stored on the device or the server.
