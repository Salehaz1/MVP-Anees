# Security audit (Phase 20)

```bash
python3 scripts/audit-security.py --strict   # also runs inside verify-all.sh
```

**Result: no findings.**

## What it checks

| | |
|---|---|
| secrets in tracked files | 212 files |
| **secrets in git history** | 83,456 lines |
| no privileged key reaches iOS | every `.swift`, `.plist`, `.yml`, `.xcconfig` |
| credential files are ignored | `backend/.env`, `ios/Config/Secrets.xcconfig` |
| backend hardening | docs, schema, CORS, credential defaults |
| protections are covered by tests | 16 named guarantees |

**History matters as much as the working tree.** A key committed and later
deleted is still recoverable, and rotating it is the only fix — so reviewing the
current files would find nothing while the credential stayed live.

## The audit is verified against planted secrets

An audit that always passes is worth nothing, so the rules were tested by
planting four realistic credentials — a service-role key, a Groq key, a real
publishable key in a tracked Swift file, and a `service_role` reference in iOS.

All four were caught. The clean pass above means something because of that.

## Three findings, all in the audit rather than the app

The first run reported three problems. Every one was a bug in a rule:

**A "leaked" key that was a placeholder.** The history scan flagged
`sb_publishable_xxxxxxxxxxxx` from `Secrets.example.xcconfig`.

Fixed by judging **character variety** rather than keeping a list of placeholder
words: a real key is high-entropy, `xxxxxxxxxxxx` is not, and that distinction
holds for placeholders nobody has thought of yet. The threshold — fewer than ten
distinct characters — sits far below any real key and far above any placeholder,
so neither a false pass nor a false alarm is close.

**A CORS wildcard that was a comment.** The rule searched for `"*"` anywhere in
`main.py` and found it inside the comment reading *"Never `"*"`"*. A rule that
fires on the documentation of the rule teaches people to ignore the report. It
now matches the `allow_origins=` argument.

**A missing test that exists elsewhere.** The account-enumeration guard was
searched for in pytest, but sign-in belongs to Supabase rather than to this
backend, so the test lives in the iOS suite. The rule now looks there.

Each was fixed by making the rule *correct*, not by relaxing it — the planted-secret
check above confirms none of the three weakened anything.

## What the audit confirms about the app

**No credential is committed, anywhere in history.** The only key in the
repository is a placeholder. `backend/.env` and `ios/Config/Secrets.xcconfig`
both exist locally, are gitignored, and are untracked.

**No privileged key reaches iOS.** The app holds the publishable key, which
grants nothing on its own — every table is behind RLS and the `anon` role is
granted no access, verified against a real Postgres. The service-role key and
the AI provider key exist only in `backend/.env`.

**Nothing has a baked-in default.** `supabase_service_role_key` and
`groq_api_key` both default to empty, so a misconfigured deployment fails loudly
rather than running with a value someone left in the source.

**Production is closed by default.** Interactive docs and the OpenAPI schema are
disabled when `ENVIRONMENT=production` — they publish every route and schema, and
that is a development convenience and a production disclosure. CORS defaults to
an empty origin list; a native iOS app sends no `Origin` header and needs none.

## The sixteen protections, and their tests

| Guarantee | Where it is proven |
|---|---|
| a token signed by another key is rejected | `test_token_signed_by_a_different_key` |
| `alg: none` is rejected | `test_unsigned_token` |
| a token from another Supabase project is rejected | `test_token_from_another_project` |
| a token for another audience is rejected | `test_token_for_a_different_audience` |
| a token without expiry is rejected | `test_token_without_expiry` |
| every route needs authentication | iterates the live OpenAPI schema |
| a parent cannot read another's rows | `verify-sql`, real Postgres |
| a parent cannot write under another's id | `verify-sql` |
| a child cannot be reassigned | `verify-sql` |
| `anon` reads nothing | `verify-sql` |
| views do not bypass RLS | `security_invoker`, `verify-sql` |
| prompt injection is screened | `test_prompt_injection_is_detected` |
| unsafe output never reaches a child | `test_unsafe_model_output_never_reaches_the_caller` |
| rate limits apply before any billable call | `test_rate_limit_is_checked_before_the_provider` |
| sign-in is not an enumeration oracle | `AppSessionTests` |
| a 401 signs out, once, centrally | logic probe |

## Subscriptions and credits

Added with the subscription work (migrations 0007–0012). Details in
[subscriptions.md](subscriptions.md).

| Guarantee | Where it is proven |
|---|---|
| a parent's token cannot award points or time, even to their own child (0010) | `01_rls_tests.sql`, `test_activity_recording.py` |
| the app can write only a child's name, age, avatar and level; never points, streak or paused state; never delete | `02_billing_tests.sql` |
| a parent writes none of the billing tables and calls none of the billing functions | `02_billing_tests.sql` |
| the credit ledger is append-only, even for the owner | `02_billing_tests.sql` |
| a balance cannot go negative, also under concurrent requests | `02_billing_tests.sql`, `03_concurrency.sh` |
| the cost is never taken from the client | `test_the_cost_is_never_taken_from_the_client` |
| one user action is charged once, including a retry after a lost response | `test_billing.py`, `ActionKeyTests` |
| local and Xcode subscription rows count only on a local backend with the flag on | `02_billing_tests.sql`, `test_billing.py` |
| App Store data is used only after Apple's signature verifies; a cloud process refuses Xcode data | `test_apple.py` |
| a notification is processed once, and an older one cannot undo a newer one | `test_apple.py` |
| no price, purchase or restore control and no credit figure on a child-facing screen | `AccessBlockTests`, screenshots |

The tests run against a stub that mirrors Supabase's default privileges (every
new table and function granted to `anon` and `authenticated`), so they prove the
migrations' own revokes rather than a missing grant.

## Account deletion

Added with migration 0013. Details in [account-deletion.md](account-deletion.md).

| Guarantee | Where it is proven |
|---|---|
| deleting an account leaves nothing of the family in any table of `public` or `auth` (every uuid column searched), and touches no other family | `04_account_deletion.sql`, and once end to end on the local stack |
| the account deleted is always the token's; the request body cannot name another | `test_the_body_cannot_name_another_account` |
| the service-role key that deletes the auth user exists only in the backend; the app calls `POST /account/delete` | `test_account_deletion.py`, the audit's no-privileged-key rule |
| the password is checked again by Supabase Auth before anything is deleted; a wrong one deletes nothing | `test_a_wrong_password_deletes_nothing`, `04_account_deletion.sql` |
| 5 wrong passwords in 15 minutes lock deletion for 15 minutes, per account, in the database | `04_account_deletion.sql`, `test_five_wrong_passwords_lock_deletion_even_for_the_right_one` |
| a wrong password is never a 401, so it never signs the parent out | `test_a_wrong_password_deletes_nothing`, `AccountDeletionRequestTests` |
| the password is never logged or echoed | `test_the_password_never_reaches_the_logs_or_an_error` |
| a failure before the delete says nothing was deleted; a lost answer says retrying is safe, and a retry answers `deleted` | `test_account_deletion.py`, `AccountDeletionFlowTests` |
| the tables and functions of 0013 are closed to `anon` and `authenticated` | `04_account_deletion.sql` |
| the device keeps nothing of the family afterwards: Keychain session, entitlements, games records, URL cache, recordings | `AccountDeletionLocalDataTests` |
| an App Store notification for a deleted account recreates nothing | `test_a_notification_for_a_deleted_account_recreates_nothing` |

Kept after deletion: one `account_deletions` row (an id and timestamps) and the
Apple notification log with its account link cleared. Supabase Auth's audit
log entries for the account are purged — best effort on the hosted project
(release checklist in [subscriptions.md](subscriptions.md)).

## Two properties worth restating

**RLS is the boundary, not the API layer.** The backend holds a service-role key
that bypasses every policy, so an endpoint bug could otherwise expose every child
in the system. Ownership is enforced in the database, which means a mistake in
application code leaks nothing — and that is verified against a real Postgres
rather than asserted.

**A wrong password and an unknown email fail identically.** Distinguishing them
would turn the login form into an account-enumeration oracle. The same reasoning
makes password reset report success for any address.

## Not covered here

The **child voice recordings and handwriting photographs** are not stored — not
on the device, not on the server. That is a design decision from Phases 9 and 10
rather than something this audit verifies, and the tests asserting it live with
those features.

**Dependency vulnerabilities** are not scanned. `pip-audit` in CI would cover
that and is a Phase 21 concern.

**The iOS app has never been built**, so nothing here has been verified on a
device — only in source.
