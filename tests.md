# Test plan and acceptance criteria

Phase 1 launch smoke tests are under `app/test/`. The feature and release cases below are pending implementation. See [progress.md](progress.md) for actual commands, results and environment.

| ID | Test | Expected |
|---|---|---|
| AUTH-01 | Login, close/reopen, valid refresh | Session restored without original password |
| AUTH-02 | Logout, revoke/deactivate, expired token | Protected access denied; token/cache cleanup; no future reminders |
| AUTH-03 | Recovery/password change and invalid credentials | Safe flow and rate limits; no secret leak |
| AUTH-04 | Invite redemption, replay, partial account creation and recovery | Only invited accounts activate; failed operations reconcile, old codes are rejected |
| AUTH-05 | MFA, downgrade, last-admin race, deactivation and partial deletion | Live rights and admin MFA enforced; last admin protected; deleting profile stays denied |
| SEC-01 | A attempts direct API read/update B data | Denied, B unchanged |
| SEC-02 | Regular user forges role/start/revision/rule/assignment/jobs | Denied, audit as appropriate |
| SEC-03 | Unauthenticated read, malicious function/view access | Denied |
| SEC-04 | Privileged secret scan of repo/APK/logs | No privileged secrets exposed |
| SEC-05 | Cross-user topic subscription, forged refresh event, direct internal function execution and invalid worker secret | Denied across Supabase Data API, Realtime and worker endpoint |
| CAT-01 | Admin creates main/type with three names, assigns A | A sees localized new record; unassigned B does not |
| CAT-02 | Missing/blank translation | Publication rejected |
| CAT-03 | Multiple houses/cars same type | Independent dates and history |
| CAT-04 | Rename/move/order/archive | Dates/history preserved; archived reminders disabled |
| CAT-05 | Assign all, then add a user; move type with missing, conflicting or valid destinations | Initial audience explicit; invalid moves roll back; valid move preserves IDs and ownership |
| DATE-01 | First end-date save | Start equals server local date |
| DATE-02 | Changed end-date save by user/admin | New automatic start, revision and old history |
| DATE-03 | Unchanged end or notes/language edit, view/reopen | Start/revision unchanged |
| DATE-04 | End earlier than current start / invalid date | Rejected; no change |
| DATE-05 | Same-day expiry, leap year, year boundary, Morocco time transition | Correct date-only math and eligibility |
| DATE-06 | Failed save and concurrent saves with stale revision | Atomic rollback or conflict; old valid reminders preserved |
| DATE-07 | Lost save acknowledgment, lock crosses Casablanca midnight, invalid date sentinel | Replay is unchanged; new acceptance uses authoritative day; infinity is rejected |
| UI-01 | Dashboard counts and statuses | Correct labels/colors; accessible; no-date state |
| UI-02 | Renew button then cancel | No dates/reminders changed |
| CAL-01 | Daily/weekly/month/year views and navigation | Correct event cells; Today and filters work |
| CAL-02 | Multiple events on one date, renewal | Overflow works; old active event removed and new added |
| CAL-03 | Combine category, type and status filters, browse in Arabic, and update a deadline while the calendar is visible | Matching events in RTL order refresh within the visible calendar refresh interval |
| LANG-01 | English/French/Arabic UI, locale persisted | Immediate change; correct RTL; restored on another device |
| LANG-02 | Same deadline for users with different locale | Correct individualized notification text |
| LANG-03 | Locale or published translation changes before next send | Latest language/names; timing unchanged |
| LANG-04 | Arabic pluralization and long/mixed text | Correct grammar and layout |
| LANG-05 | Missing published name, then repair it while still eligible | First push suppressed and diagnosed; same-day catch-up uses translated data |
| NOT-01 | X=3, D=2029-12-12, time 10:00 | Only Dec 9–12 at configured eligibility, days 3/2/1/0 |
| NOT-02 | Different rules, precedence, overdue off/on | Applicable rules honored; defined bounds |
| NOT-03 | Concurrent scheduler ticks and repeated calls | One logical reminder/day, controlled per-device sends |
| NOT-04 | Renewal before send, stale queued revision | No new old-revision reminder after committed renewal |
| NOT-05 | Renewal after provider submission | No future old reminders; in-flight limitation recorded |
| NOT-06 | Admin changes rules/time/archives | Latest eligibility, no duplicates; independent of app open |
| NOT-07 | Provider failures, invalid tokens, ambiguous response | Safe retry/status and token cleanup; no false delivery |
| NOT-08 | Two devices, logout/account switch | Correct fan-out; no alerts to wrong account |
| NOT-09 | Native push on real Android with app background/closed, restart | Test actual behavior and permissions; document restrictions |
| NOT-10 | Permission denied/offline/missed time | Warning and defined catch-up; no guarantees falsely claimed |
| NOT-11 | X=0, daily off, late rule edit, overdue cap, history cleanup | Same-day catches up once; one-shot dedup survives later days, rule changes, history cleanup and multiple eligible devices |
| NOT-12 | Worker pauses before gate, renewal commits; reverse ordering; crash at HTTP boundary | No stale handoff after renewal wins; bounded lock/cancellation if handoff wins; ambiguity is preserved and never automatically retried |
| NOT-13 | Token rotation concurrent with provider rejection, offline logout, account switch | Old response cannot disable new generation; scoped queued revocation cannot affect the new account; residual offline risk recorded |
| NOT-14 | Casablanca known transitions, test clock gap/overlap and worker restart | Verified local/hosted timezone behavior; stable local keys; daily cutoff and TTL honored |
| NOT-15 | Representative load and worker outage | Fair bounded batches and retries, stable claim fencing, observable failures and acceptable contention |
| SYNC-01 | Admin edits categories/translations/deadlines online | Affected authorized clients update automatically |
| SYNC-02 | Client closed/offline during edit | Latest server reminders; refetch on resume/reconnect |
| SYNC-03 | Assignment revoked/archived, unrelated user | Data disappears for affected user; other user unaffected |
| SYNC-04 | Multi-device changes and conflicts | Consistent state or explicit conflict/stale UI |
| SYNC-05 | Realtime reconnect, delayed refresh hint and cached channel authorization after revocation | Refetch current access automatically; no data in hints; stale private state cleared once discovered |
| REL-01 | Fresh migrations and reproducible release build | Real signed APK installs and launches |
| REL-02 | End-to-end with deployed dev/test backend | Auth, admin, deadlines, calendar, language, notification verified |
| REL-03 | Upgrade using same signing identity | Data/session handled safely, migration compatible |

## Phase 2 database checks

Use the [isolated backend setup](README.md#isolated-backend-checks). Copy the migrations and tests along with the configuration. Use a fresh disposable stack named `phase2-verification` with the pinned Supabase CLI and native Linux runtime. After applying the migrations, run these commands from the copied project inside the container.

```bash
npx --no-install supabase db query --stack phase2-verification --file supabase/tests/phase2_invariants.sql
node supabase/tests/phase2_api.mjs
```

The SQL checks cover permissions, fixed Casablanca dates and index use with temporary data. The API checks create synthetic Auth users and live sessions, including TOTP verification, inside the local stack. Keep credentials private and remove the disposable container after testing.

## Phase 3 authentication checks

Run the Flutter tests from `app/` and the account handler checks from the repository root.

```bash
node --experimental-strip-types --test supabase/tests/account_admin.test.mjs
```

For managed Auth integration, copy the repository's Supabase configuration, templates, migrations, functions and tests into an isolated local environment with no published ports. Use the pinned CLI and a disposable stack named `phase3-verification`. Apply the migrations and run the suite from the copied project.

```bash
node --experimental-strip-types supabase/tests/phase3_auth.mjs
```

The suite uses local email capture, real Auth sessions and the production handler with isolated services. To exercise the Supabase gateway locally, start `supabase functions serve account-admin --stack phase3-verification` and set `SMART_DEADLINE_TEST_EDGE=native` for the integration command. If the local gateway cannot serve Functions, put Deno 2 on `PATH` inside the disposable environment and use `SMART_DEADLINE_TEST_EDGE=deno` to run the production entry point on container port 8000. Keep that port unpublished. The default runs the same handler in Node. The retry test injects a provider failure in every mode so the database reconciliation can be verified deterministically.

Run the Phase 2 regression against the same migrated stack with `SMART_DEADLINE_TEST_STACK=phase3-verification`. Recheck Flutter secure storage on a native device and SMTP delivery in the owner-authorized development project.

## Phase 4 catalog checks

Apply all migrations to a disposable local stack with no published ports named `phase4-verification`. From that stack's project directory, run `node supabase/tests/phase4_catalog.mjs`. It checks the editable seed definitions, scoped snapshots, atomic publication, independent slots, assignment revocation, and restoration. Rebuild the disposable database before repeating the catalog suite to keep its starter data clean. Set `SMART_DEADLINE_TEST_STACK=phase4-verification` for the Phase 2 and Phase 3 regression scripts. Run the Phase 3 script before fixtures that create an administrator.

From `app/`, run `flutter analyze` and `flutter test`. The catalog widgets verify administrator publication and navigation, independent cards, live locale changes, Arabic RTL, error recovery and missing-name rendering. Hosted validation should repeat the assignment and publication flows with authorized test accounts.

## Phase 5 dashboard and deadline checks

Apply all migrations to the disposable local Supabase stack named `phase5-verification`. Run `node supabase/tests/phase5_deadlines.mjs` inside its isolated project directory. Set `SMART_DEADLINE_TEST_STACK=phase5-verification` for the earlier Phase 2–4 API suites. Run the Phase 3 suite before fixtures that create an administrator. The Phase 5 fixture checks the authoritative date and lead, account scope and MFA, changed and unchanged dates, concurrency, history paging and revocation. Use the Flutter tests to check status boundaries, localized date-only renewal, server acknowledgment and separate detail editing.

## Phase 6 calendar checks

From `app/`, run `flutter test --no-pub test/deadline_calendar_test.dart` and the full Flutter suite. The tests cover date boundaries, overflow, returning from the existing details and renewal flow, combined filters, Arabic RTL and timed refresh. Verify the same flow on an owner-authorized Android device when hosted test accounts are ready.

## Phase 7 notification checks

Apply all migrations to the disposable local stack named `phase7-verification` (Supabase CLI native runtime, loopback only). After `supabase db reset --stack phase7-verification --no-seed`, run the SQL invariants, then the Phase 3 suite first, then the Phase 2, 4, 5 and 7 suites with `SMART_DEADLINE_TEST_STACK=phase7-verification`. Run `node --experimental-strip-types supabase/tests/phase7_notifications.mjs` for the reminder engine. It uses the injected worker clock for the mandatory A/B fixture (Arabic and French recipients, renewal before the second send, a language change, 2037 restart), lead and time, one-shot and bounded overdue rules, priority, provider retry and unregistered tokens, uncertain handoffs, concurrent claims, history scope and logout. It also runs the Edge worker handler against the real local API with a stand-in Google endpoint.

Run `node --experimental-strip-types --test supabase/tests/notification_worker.test.mjs` for the worker's secret check, RS256 assertion, FCM message shape and provider-outcome mapping. Type-check the Edge entry points with `deno check --no-config supabase/functions/notification-worker/index.ts`. From `app/`, `flutter test` covers the Notifications tab, permission prompt, device registration, token refresh, logout cleanup, push tap routing and foreground alerts.

Hosted scheduler, real FCM delivery and physical-device behavior (background, terminated, force-stop, denied permission, Arabic rendering) remain owner-gated device checks.

## Phase 8 integration checks

After the Phase 7 sequence on the same reset stack, run `node --experimental-strip-types supabase/tests/phase8_integration.mjs` with `SMART_DEADLINE_TEST_STACK=phase7-verification`. It needs `psql` on the PATH; it holds open transactions to force both orders of the renewal and start-gate race. It covers repeated and skipped wall times, the mandatory 2029-12-10 renewal, rejected and unchanged saves, stale queued deliveries, same-day rule changes, renewal after the daily send, assignment revocation between claim and start, and a concurrent worker and renewal stress run that must finish without deadlocks.

## Phase 9 live update and administration checks

On the same reset stack, after the Phase 8 suite, run `node supabase/tests/phase9_realtime.mjs` and `node supabase/tests/phase9_admin.mjs` with `SMART_DEADLINE_TEST_STACK=phase7-verification`. The Realtime suite speaks the Phoenix protocol to the local Realtime server: accounts join only their own private topic, anonymous and cross-account joins are refused, a forged client broadcast is not delivered, a catalog rename, deadline save, assignment and rule change signal exactly the affected accounts and administrators with no data, a rejected write sends nothing, and a deactivated account is signalled, refused on refetch and cannot rejoin. The administration suite checks access (regular user, unverified admin, anonymous), overview counts against the server date and rules, the reminder-problem list without message text or tokens, and audit paging.

From `app/`, `flutter test` adds `live_updates_test.dart` (coalescing, rejoin refresh, fallback refresh, live dashboard reload, offline banner, refused-read discard), `admin_test.dart` (overview, activity, audit paging and details, default rule entry, Arabic RTL) and gate tests for live account re-reads and the administrator landing page.

Not covered locally: hosted Realtime with the public-access switch off, Realtime quota use, and two physical devices on a real network.

## Mandatory integration fixture (fake clock)
A and B have same end date 2029-12-12 and separate records. A Arabic, B French. Rule X=3, 10:00 Morocco time, daily, no overdue. At Dec 9 10:00 each gets correct language and 3-day text. On Dec 10 before 10:00 A saves 2037-12-12. Assert start 2029-12-10, new revision, old history, calendar event moved, old pending jobs invalidated. B unchanged. Dec 10 B gets French 2-day alert only; A none. B selects English after send. Dec 11 and 12 B gets English tomorrow/today; A none. Dec 13 neither eligible by default. Advance to Dec 9 2037 and confirm A new window begins if unchanged. Also run variants with save failure, after-10:00 renewal, overlapping worker, timezone transition and admin changing dates. See notifications.md.

## Evidence template
| Test ID | Date/environment | Command or manual procedure | Actual result | Pass/fail/blocked/not run | Evidence/notes |
|---|---|---|---|---|---|
| — | — | — | No implementation yet | Not run | Starter package |

Use targeted tests per phase; full analysis/regression/security/device checks at release. Unit tests with mock provider prove logic, not real phone delivery. Physical-device tests and real service deployment must be recorded separately.
