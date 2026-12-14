# Project progress

Updated 2026-12-14.

The owner’s public GitHub source repository is [Smart Deadline](https://github.com/Yassine-Benchekroun/smart-deadline).

## Current state

| Phase | Status |
|---|---|
| 0 — Planning and architecture | Complete. Documentation and read-only checks recorded below. |
| 1 — Project initialization | Complete. Android baseline and isolated Supabase runtime verified. |
| 2 — Database and RLS | Complete. Fresh migrations, database invariants and 14 direct API test groups passed. |
| 3 — Authentication | Complete. Managed Auth, session security and account lifecycle passed local integration. Hosted verification is pending owner setup. |
| 4 — Categories and translations | Complete. Catalog and localization passed local database and Flutter verification. |
| 5 — Dashboard and deadlines | Complete. Flutter and local Supabase verified dashboard, renewal, separate details and history. |
| 6 — Calendar | Complete. Flutter verification passed for all views, filters, overflow, renewal moves and Arabic RTL. Physical-device check pending. |
| 7 — Notification engine | Complete locally. Planner, dispatch protocol, FCM worker and app registration passed local and fake-clock verification. Hosted scheduler and a physical test push are pending owner setup. |
| 8 — Renewal/notification integration | Complete locally. Mandatory 2029→2037 fixture, stale revisions, rule changes and renewal/dispatch race tests passed against the local database. |
| 9 — Administration and Realtime | Complete locally. Private refresh signals, live app updates, offline state, admin overview, activity, audit log and default rule passed local Realtime, database and Flutter verification. Hosted Realtime and two-device checks are pending owner setup. |
| 10 — Testing/security | In progress. Local regression, database security checks, secret scan and automated accessibility checks passed. Physical-device acceptance and hosted checks need the owner's test resources. |
| 11 — Deployment/APK | Not started |

Phase 0 produced the planning documents. Phase 1 adds the launch shell and local tooling. Feature tests and the application security audit are later-phase work.

## Voice sets deadlines and adds items, in the app language (owner request, 2026-12-14)

- **Deadlines by voice.** Saying "Clio insurance ends March 3" now suggests that date for the Insurance section of the item "Clio". "Add my new car Dacia Logan, inspection June 5" suggests a new Vehicle item with its date. The `voice-transcribe` function reads the user's visible items with their own token (`api.dashboard_snapshot`). Gemini gets only names and short references (c1, t1, i1, n1), with JSON Schema enums. The server rejects unknown references, a section from another category, past or impossible dates and duplicate new names. A "new" item named like an existing one in the same category becomes that item.
- **App language.** The app sends `X-App-Language`. Titles, notes and new item names are written in that language whatever was spoken; brand and proper names are kept. This replaces the earlier rule of keeping titles in the spoken language.
- **Review and save.** The review screen shows New items (editable name), Dates (item and section pickers, date, the date it replaces, a flag for low confidence) and Tasks. Removing a new item removes its dates. **Save** calls `api.save_voice_plan` (migration `20261214150000_voice_deadlines.sql`): new items through `create_category_instance`, dates through `set_deadline_end_date` with the revision the user saw (own deadlines only, administrators included), then tasks. All or none; a changed date or a taken name shows "Nothing was saved". The home screen reloads afterwards. A "What's new" entry announces it.
- **Voice button placement.** The update circle stays bottom left in every language (2026-12-13 decision), so the Voice button is now always bottom right, in Arabic too, instead of following the text direction under the circle. The home list has more room at the bottom so "Add another" scrolls clear of both buttons.
- **Checks.** `voice_transcribe.test.mjs`: 23 passed (6 new). `deno check` passed. New `supabase/tests/voice_plan.sql` passed on local PostgreSQL 16 (full plan, stale revision rolls back a new item too, other user's deadline, unassigned category, past date, empty plan, unknown ref, duplicate name). `voice_tasks.sql` passed. Flutter: `flutter analyze` no issues, `flutter test` 97 passed (2 new review tests, 3 placement tests for en/fr/ar). Not run: APK build, hosted deploy, real Gemini calls.

## Voice-to-task and My tasks (owner request, 2026-12-14)

- **Feature.** A microphone button on the home screen opens **Add tasks by voice**: today's allowance ("3:42 of 5:00 left today") and a warning that silences count, then recording with a live timer and the allowance counting down, automatic stop at 60 seconds or at what is left, transcription and extraction, and a review screen with the cleaned transcript and editable tasks (title, due date and time, priority, notes, remove, add). Nothing is saved until **Save tasks**; **Cancel** saves nothing. When smart extraction is unavailable, the transcript is offered as an editable task. Other states: microphone refused (with instructions), unsupported device, limit reached (button disabled, "5:00 / 5:00 used today", available again tomorrow), app-wide cap, not configured, rate limited, error with retry. English, French and Arabic strings.
- **My tasks (decision 2026-12-14).** The app had no free-form tasks, only administrator-defined category deadlines with a date. The owner chose a new **My tasks** list: `app_private.user_tasks` (title, optional `due_at`, priority, encrypted notes, source, done), `api.my_tasks`, `api.create_tasks` (1–20 tasks, all or none), `api.set_task_done`, `api.delete_task`. Shown at the top of the home screen. Category deadlines are unchanged.
- **Backend.** Edge Function `supabase/functions/voice-transcribe/` (GET = allowance, POST = recording): caller check with the user's own token (`api.voice_caller`), audio type and signature check, server-side duration measurement, 6 MB and 60 s limits, atomic reservation (`api.voice_reserve`, service role only), Deepgram nova-3 multilingual, filler and stutter cleanup, Gemini (`GEMINI_MODEL`, default `gemini-3.1-flash-lite`) with a strict JSON schema validated on the server and one retry, then commit or release (`api.voice_finish`). Migration `20261214100000_voice_tasks.sql` adds the tables, functions and the "What's new" announcement. Setup and secrets: [deployment.md](deployment.md#voice-to-task-deepgram-and-gemini).
- **Conflicts recorded.** (1) The spec named a `/api/voice/transcribe` route; this project has no web server, so it is a Supabase Edge Function like `account-admin`. (2) "Mobile and desktop browsers": the app is an Android Flutter app with no web build; recording uses the `record` plugin and shows "not available on this device" where recording is unsupported. The function also accepts WebM and OGG so a future web client can use it. (3) The profile stores no time zone, so Africa/Casablanca is used for the reset and for dates.
- **Fix after the first phone test (2026-12-14).** On the phone, My tasks showed "could not be loaded" and voice failed. The Supabase logs showed HTTP 405 on `rpc/my_tasks` and `rpc/voice_caller`. Both were declared `stable`, so the Data API ran them in a read-only transaction, and `require_actor()` locks rows (`FOR SHARE`), which Postgres refuses there. Migration `20261214130000_voice_tasks_read_write.sql` makes them volatile, like the app's other session-checked functions; applied to SmartDeadline Dev. `voice_tasks.sql` now fails if they become stable again.
- **Checks.** `node --experimental-strip-types --test supabase/tests/voice_transcribe.test.mjs`: 17 passed (Deepgram and Gemini mocked). `deno check` of the function passed. All 15 migrations applied to a local PostgreSQL 16 with Supabase stubs; `supabase/tests/voice_tasks.sql` passed (limits, release, cap, reset, rate limit, stale reservations, RLS, confirm-only saves, encrypted notes); `supabase/tests/voice_parallel.sh`: 20 parallel reservations ended at exactly 300 seconds. `npx supabase config validate` valid. Flutter 3.47.4: `dart format` clean, `flutter analyze` no issues, `flutter test` 92 passed (11 new in `voice_task_test.dart`). Not run: APK build, hosted deployment, real Deepgram/Gemini calls and a real phone.

## Several named copies of a category (owner request, 2026-12-13)

- Regular users can now keep several copies of any category they have, such as two cars ("Clio", "Dad's car"), two homes or a second university. Each copy is a category instance with its own deadline slot for every published section, so dates, notes (still encrypted), reminders and history stay independent. Administrators need no new screen.
- Migration [20261213180000_multiple_category_instances.sql](supabase/migrations/20261213180000_multiple_category_instances.sql) adds `api.create_category_instance`, `api.rename_category_instance` and `api.remove_category_instance` (owner-only, regular users, shared catalog lock, audit logged), a `created_by` column, and `template_id`, `custom_name` and `category_names` in both read models. Copies of one category are listed together. Existing data was not moved: each account's current instance stays its first copy.
- Names are trimmed, 1–60 characters, unique per category (case-insensitive) and stored for all three languages, so reminders use the copy's name. A category keeps at least one copy (hiding remains the way to put it away), with at most 20 copies. Removing a copy deactivates it, cancels its pending reminders and clears its hidden flag; history stays on the server. "What's new" ignores copies the user added themselves and announces the feature.
- App: home screen "Add another" button, and Rename / Add another / Remove inside each open category; renamed copies show their category underneath; history labels deadlines with the copy name when a category has several. Profile › Categories shows the category under renamed copies.
- Checks: the migration ran against the hosted database inside a rolled-back transaction as the real regular user (create, duplicate refused, unassigned category refused, blank refused, rename, last copy refused, remove). `dart format`, `flutter analyze` (no issues) and `flutter test` (81 passed, including the new `category_copies_test.dart`).

## Hide categories and "What's new" (owner request, 2026-12-13)

- **Hide categories.** *Profile > Categories* now has a **Show in my app** switch on each category. A hidden category disappears from the home screen and calendar, and the home screen says how many are hidden and where to show them again. The choice is saved on the server per account (`app_private.hidden_categories`, `api.set_category_hidden`), so it follows the account on every phone and with Switch account. Hiding changes nothing else: dates, notes, history and reminders stay. An administrator viewing an account still sees all of its categories.
- **What's new.** A bell in the top right of the home screen shows a badge with the number of new categories, new sections inside existing categories and new features since the account last opened it (`api.whats_new`, `api.mark_whats_new_seen`). Items in a hidden category are still listed, with a **Show it** button. New features are rows in `app_private.announcements` (title and body in en/fr/ar), added by a migration with each release; this release adds one about hiding categories. Brand new accounts start with an empty list; existing accounts see this release's items.
- **Database.** Migration `20261213160000_hidden_categories_whats_new.sql`, applied to the hosted project on 2026-12-13. It adds `category_instances.created_at` (existing rows count as old) and a `hidden` flag to `catalog_snapshot` and `dashboard_snapshot`; older app versions ignore the flag.
- **Files.** `app/lib/whats_new/whats_new.dart` (new), `catalog_screen.dart`, `catalog_repository.dart`, `deadline_dashboard.dart`, `deadline_models.dart`, `account_screens.dart`, `main.dart`, the three `.arb` files, `app/test/hidden_categories_test.dart` (new).
- **Checks.** Flutter 3.47.4 in a Linux container: `flutter analyze` found no issues; `flutter test` passed all 73 tests, including 5 new ones. The migration's queries were run against the hosted database. Not run: an APK build and a check on a real phone.

## Switch account (owner request, 2026-12-13)

- **Feature.** *My account* (regular users) and *Administration > My account* (administrators) now have **Switch account**. It lists other accounts already signed in on this phone and offers **Sign in with another account**, which shows the normal sign-in screen with **Use an invitation code**. The new account goes through the usual onboarding and administrator MFA steps. A close button returns to the current account. The signed-out sign-in screen also lists accounts saved on the phone, each with **Remove from this phone**.
- **Security.** Only the other account's refresh token, email and role are kept, in `flutter_secure_storage` under the project-scoped prefix, at most five accounts. No password is stored. Switching first removes this device's push binding for the account being left (the same cleanup as sign-out), so reminders follow the account in use. An expired or revoked saved sign-in is dropped and the app returns to the previous account; a network failure keeps it. *Remove from this phone* revokes that session on the server through a separate memory-only Auth client. Sign-out removes the signed-out account from the list. *Forgot password?* stays on the signed-out screen only, because recovery marks the phone's session.
- **Files.** `app/lib/auth/switch_account.dart` (new), `auth_gate.dart`, `auth_repository.dart`, `secure_session_store.dart`, `account_screens.dart`, the three `.arb` files, `app/test/switch_account_test.dart` (new), `app/test/auth_storage_test.dart`.
- **Checks.** Flutter 3.50.3 in a Linux container: `flutter analyze` reported no errors or warnings (only existing `material.dart` deprecation notices); `flutter test` passed all 57 tests, including 5 new switch-account widget tests and 1 secure-storage test. Not run: an APK build and a test against the hosted Supabase project on a real phone.

## Update button follow-up (2026-12-13)

- The round button moved to the bottom left and is always shown. With no update it is greyed out and cannot be tapped (users and administrators); with an update it lights up and installs it.
- Added **Settings → App updates** (`lib/update/updates_page.dart`): every published version with its notes from the GitHub Release description, unread versions highlighted in yellow and counted on the Settings entry, read ones dimmed, and every version opens its full notes. Read marks are kept per phone in secure storage.
- `tool/publish-update.ps1` now asks for new features and fixed bugs and puts them in the release description.
- Verification: `flutter analyze --no-pub` clean; `flutter test --no-pub` all passed. Not verified here: APK build, the PowerShell script and a phone install.

## In-app update button (2026-12-13)

- Added `lib/update/`: a GitHub Releases lookup (tag ends with the build number, one `.apk` from this repository only), a download with size check and progress, and an `AppUpdater` state machine. A round button over every screen lights up for a newer build, shows download progress, opens the install-permission page once, and hands the APK to the Android installer. The button is dark when the app is current. English, French and Arabic strings added.
- Android: `REQUEST_INSTALL_PACKAGES`, a `FileProvider` limited to the `cache/updates/` folder, a `ma.smartdeadline.app/update` method channel in `MainActivity`, and an explicit `androidx.core` dependency.
- Added `tool/publish-update.ps1` and `.bat` to bump the version, build and publish a release. `app/build-settings.json` is ignored by Git.
- Verification: `flutter analyze --no-pub` clean; `flutter test --no-pub` all passed, including 11 new update tests. Not verified here: `flutter build apk` (no Android SDK in this workspace; CI runs it), the PowerShell script (no Windows) and a real install on a phone.

## Security hardening: encryption and secrets (2026-12-13)

- Secret audit: regex scan of every commit in Git history and of the local working copy for Supabase secret/legacy JWT keys, Google API keys, private keys, GitHub/AWS/Slack tokens, `.env`, keystore and service-account files. No secret found. Deployed Edge Functions read every key from environment secrets; the Cron job reads its URL and worker secret from Vault (no literal values in `cron.job`).
- `20261213150000_phase10_notes_encryption.sql`: AES-256 encryption of deadline and renewal notes with a Vault-held key generated in the database; `api` views and the two mutations decrypt for authorized callers, so the app is unchanged. Applied to the hosted project on 2026-12-13 (no notes existed yet). Checked: round-trip with accented and Arabic text, a new random salt per value, trigger encrypts inserts, `authenticated` cannot call the key or seal functions.
- `20261213150100_phase10_pg_net_schema.sql`: moved `pg_net` out of `public` (advisor 0014). Applied; Cron runs continue to succeed.
- Added `.github/workflows/secret-scan.yml` (Gitleaks, digest-pinned) and an Encryption section in [security.md](security.md).
- Remaining advisor notes: "RLS enabled, no policy" on three `app_private` tables is intentional (deny all, server-only). Leaked-password protection needs a paid Supabase plan, so it stays off under the 0 MAD budget.
- Not run here: the local Supabase regression suites (`supabase/tests/*.mjs`) need the Docker stack.

## Phase 10 work log (local part)

Done on 2026-12-12 in the separate copy:

- Full local regression on a fresh reset: SQL invariants, advisors (no issues), backend suites for Phases 2–9 (80 groups), worker and account-admin node tests (12), and `flutter test` (51 passed) with `flutter analyze` clean.
- Database security checks against the reset database: every `app_private` table has RLS; no `api` function is SECURITY DEFINER; every definer function pins `search_path`; `anon` has no table or function privileges in `api` or `app_private`; `authenticated` has no direct write grants on `app_private` tables; every definer function callable by `authenticated` checks the caller (directly or through `begin_catalog_write` / `write_deadline_date`, covered by the Phase 2 and 4 denial tests). Realtime topics are per-account and clients cannot publish (Phase 9 suite).
- Secret scan of the whole Git history: no private keys, service or secret keys, Google API keys or signed JWTs; no `.env`, `google-services.json`, keystore or service-account files are tracked. Android has `allowBackup=false` with data-extraction rules.
- Added `app/test/accessibility_test.dart`: Android tap-target, labelled tap-target and text-contrast guidelines on the dashboard and admin overview in English and Arabic, light and dark; no overflow at 200% text in English, French and Arabic.

Still needed for the Phase 10 exit: TalkBack and physical-device acceptance (background, terminated, force-stop, permission denied, reconnect, Arabic rendering, two devices), hosted permission parity, Realtime with public access off, real FCM, and the debug APK build on a machine with the Android SDK.

## Phase 9 work log

Work continued in the separate copy of the project. The owner's original folder was left unchanged.

- Added `supabase/migrations/20261212200000_phase9_realtime.sql`: statement-level triggers send empty `refresh` broadcasts to `user:<id>` for each affected account and every active administrator; RLS on `realtime.messages` lets accounts read only their own topic and lets only the application owner publish.
- Added `supabase/migrations/20261212210000_phase9_admin.sql`: `api.admin_overview`, `api.admin_reminder_problems` and `api.audit_log_page`, invoker wrappers over MFA-checked `app_private` functions.
- Flutter: `lib/sync/` (live updates, coalescing, reconnect and fallback refresh, offline banner), `lib/admin/` (administrator shell with overview, accounts, categories and activity), a global reminder rule editor, and live reloads in the gate, dashboard, calendar, histories, notifications, catalog and account list. 47 new strings in English, French and Arabic.
- Details in [architecture.md](architecture.md#phase-9-live-updates-and-administration), setup in [deployment.md](deployment.md#phase-9-live-updates-and-administration-setup), commands in [tests.md](tests.md#phase-9-live-update-and-administration-checks).

Checks run on 2026-12-12 after `supabase db reset --stack phase7-verification --no-seed`: SQL invariants passed; advisors reported no issues; Phase 3 (10 groups), Phase 2 (14), Phase 4 (7), Phase 5 (6), Phase 7 (11), Phase 8 (10), Phase 9 Realtime (8) and Phase 9 administration (4) passed; worker and account-admin node tests passed (12). From `app/`: `flutter gen-l10n`, `dart format`, `flutter analyze` (no issues) and `flutter test` (40 passed).

Not verified here: hosted Realtime, Realtime quota, two physical devices and the APK build. The next incomplete phase is Phase 10 — Testing/security, which needs a test device and owner-authorized hosted resources.

## Phase 8 work log

Work continued in the separate copy of the project. The owner's original folder was left unchanged.

- Added `supabase/migrations/20261212190000_phase8_integration.sql`. It replaces `app_private.worker_start` so the final gate locks in the documented order: profile (share), deadline (share), installation (share), then delivery and reminder (update). It finds the rows without locks first, then rechecks state, fence and revision after locking. Renewal, rule and account changes lock the deadline first, so the two sides cannot wait on each other in reverse order.
- Added `supabase/tests/phase8_integration.mjs` (10 groups). It uses `psql` sessions with open transactions to force both race orders and a fake clock for renewal on 2029-12-10. Covered: repeated and skipped wall times; the mandatory renewal (start 2029-12-10, new revision, history kept, B unaffected); rejected and unchanged saves; a queued delivery for a renewed revision; rule changes on the same day; renewal after the daily send; renewal waiting for an open start gate; a start waiting for an open renewal and being refused; assignment revocation between claim and start; and a contention run with concurrent workers and renewals (no deadlocks, one accepted reminder per deadline and device).
- Recorded the residual in-flight window and lock behavior in [notifications.md](notifications.md#phase-8-integration-notes) and the commands in [tests.md](tests.md#phase-8-integration-checks).

Checks run on 2026-12-12 after `supabase db reset --stack phase7-verification --no-seed`: SQL invariants passed; `supabase db advisors` reported no issues; Phase 3 (10 groups), Phase 2 (14), Phase 4 (7), Phase 5 (6), Phase 7 (11) and Phase 8 (10) passed with `SMART_DEADLINE_TEST_STACK=phase7-verification`; the worker and account-admin node tests passed (12).

Not verified here: hosted Cron timing, real FCM latency and physical devices. The next incomplete phase is Phase 9 — Administration and Realtime.

## Phase 7 work log

Work continued from Codex's tree by Claude in a separate copy of the project. The owner's original folder was left unchanged.

- Added `supabase/migrations/20261212180000_phase7_notifications.sql`. It adds proof-protected device registration and logout, a Casablanca-time reminder planner (daily D−X through D, one-shot per revision, bounded overdue days, same-day catch-up, no backfill, first occurrence for repeated wall times and the next valid instant for skipped ones), fan-out to each current installation, a fenced claim/start/finish protocol with leases and `SKIP LOCKED`, provider outcomes with retry, token revocation and uncertain handoffs, localized English, French and Arabic payloads with Arabic plural forms, and an owner-scoped `api.notification_history_page`.
- Added the `notification-worker` Edge Function. It authenticates the Cron caller with a constant-time secret check, gets a Google OAuth token with an RS256 service-account assertion before claiming work, sends FCM HTTP v1 messages with a stable Android tag, TTL capped at the end of the Casablanca day, the `deadline_reminders` channel and minimal route data, and records each outcome. Added `supabase/snippets/schedule_notification_worker.sql` for the hosted one-minute Cron job.
- Added the Flutter Notifications tab (history with state, outdated-date label and tap-to-open), a contextual permission prompt, secure installation identity, registration on every authenticated open, token refresh, unregister and token deletion before sign-out, foreground alerts and push-tap routing that refetches the deadline under current access. Firebase is optional and configured with `--dart-define` values. Android declares `POST_NOTIFICATIONS` and creates a localized high-importance reminder channel. Added `firebase_core 5.2.0` and `firebase_messaging 17.1.0`.
- Updated the notification, test, deployment and README documents. Widened the shared Auth fixture to accept stacks named up to `phase9-verification`.

| Check | Actual result |
|---|---|
| `supabase db reset --stack phase7-verification --no-seed` (Supabase CLI 3.4.0 native runtime, PostgreSQL 17.12, loopback only) | All seven migrations applied to a clean database. |
| `supabase db query --file supabase/tests/phase2_invariants.sql` and `supabase db advisors --type all --level warn --fail-on warn` | Invariants passed, including Casablanca dates and the rule that `api` functions are not security definer. Advisors reported no issues. |
| Phase 3 (portable), Phase 2, Phase 4 and Phase 5 suites against `phase7-verification` | 10, 14, 7 and 6 groups passed. |
| `node --experimental-strip-types supabase/tests/phase7_notifications.mjs` | All 11 groups passed: device proof and scope, the A/B fake-clock fixture through 2037, rule lead/one-shot/overdue/priority, retry and unregistered tokens, released keys for a rebound device, uncertain handoff without resend, concurrent disjoint claims, history scope and payloads, the Edge handler against the real local API, and logout. |
| `node --experimental-strip-types --test supabase/tests/notification_worker.test.mjs supabase/tests/account_admin.test.mjs` | 12 tests passed. |
| Deno 2.9.6 `deno check --no-config` on both Edge entry points | Passed. |
| `flutter gen-l10n`, Dart format, `flutter analyze --no-pub`, `flutter test --no-pub` | Passed. All 31 Flutter tests passed. |

Not verified here: the debug APK build (no Android SDK in this workspace), the Supabase gateway route for the function, hosted Cron, real FCM delivery and physical-device behavior. The Android build needs a run of `flutter build apk --debug` on a machine with the SDK. Owner actions are in [deployment.md](deployment.md#phase-7-notification-setup). The next incomplete phase is Phase 8 — Renewal/notification integration.

## Phase 6 work log

- Added the calendar tab (`app/lib/deadlines/deadline_calendar.dart`, `calendar_dates.dart`) with day, week, month and year views, previous/next, Today, direct month/year jump, and combined category, type and status filters. It shares the authorized dashboard snapshot, uses the server's Casablanca date for Today, shows each active end date (including expired ones when browsing past dates), collapses overflow beyond two events into a "+N" link to the day view, and opens the authorized details. It refreshes on entry, resume, after a save and every 60 seconds while visible. Old dates stay in renewal history only.
- Each calendar event now shows its status icon and colour, and screen readers announce the deadline name with its status, so status does not depend on colour alone (R11). The day agenda shows the same icon and status label. The status helpers moved from the dashboard to `deadline_labels.dart` for reuse.
- Added calendar translations in English, French and Arabic and the calendar widget and date tests in `app/test/deadline_calendar_test.dart`.

| Check | Actual result |
|---|---|
| `flutter pub get --enforce-lockfile`, `flutter gen-l10n`, Dart format check and `flutter analyze --no-pub` (Flutter 3.47.4, Linux copy of the app) | Lockfile resolved, generated localization matched the committed files, all 40 Dart files passed the format check and analysis reported no issues. |
| `flutter test --no-pub --reporter compact` | All 26 tests passed, including calendar grid bounds through year 9999, overflow and renewal moves, Arabic RTL mirroring with automatic refresh, combined filters, and status announcements on event cells. |

The debug APK was not rebuilt in this session because the verification copy had no Android SDK. Rebuild with `flutter build apk --debug --no-pub` from `app/`. Physical Android, TalkBack and large-text checks remain pending on a test device. The next incomplete phase is Phase 7 — Notification engine.

## Phase 5 work log

- Added the dashboard endpoint and Flutter dashboard, details, date-only setup and renewal, and paginated renewal history. The dashboard uses the server’s Casablanca day and each deadline’s effective lead time. It refreshes on entry, foreground resume, server midnight and manual retry. The owner approved a separate notes and MAD amount form for regular users on their own deadlines. The form uses the existing write-version check and is also available to verified administrators on active accounts.
- Regular users enter the dashboard after sign-in and can open their profile and history. Verified administrators open a selected account from the account directory. The existing transactional date mutation records prior dates, preserves unchanged dates and rejects stale revisions.
- Added the Phase 5 migration and real-Auth integration fixture under `supabase/`. Added Flutter deadline modules, translated dashboard labels, navigation wiring and focused tests under `app/`.

| Check | Actual result |
|---|---|
| Node syntax checks for `supabase/tests/local_auth_fixture.mjs` and `supabase/tests/phase5_deadlines.mjs` | Passed. |
| `supabase migration up --stack phase5-verification` and `supabase migration list --stack phase5-verification` | Applied the Phase 5 migration over Phase 4 and matched all six versions. The migration resets the application role before the CLI writes its migration history. |
| `node supabase/tests/phase5_deadlines.mjs` | All six API groups passed against GoTrue and PostgREST. Verified owner and administrator scope, exact MAD values and separate edits, Casablanca acceptance dates, concurrent renewals, replay, immutable history paging and revocation. |
| Phase 2–4 regression scripts against `phase5-verification` | Fourteen Phase 2 API, ten Phase 3 managed Auth groups using the portable handler, and seven Phase 4 catalog groups passed. |
| `supabase db query --stack phase5-verification --file supabase/tests/phase2_invariants.sql` and `supabase db advisors --stack phase5-verification --type all --level warn --fail-on warn` | SQL invariants passed. Security and performance advisors reported no issues. |
| PGlite 0.6.3 in-memory PostgreSQL smoke test with synthetic Auth tables and role claims | All six migrations applied. Existing SQL invariants and fixed Casablanca timezone fixtures passed. Dashboard scope, rule defaults, Casablanca day and next midnight, date acceptance, unchanged replay, stale-write rejection, history isolation and separate administrator details writes passed. |
| `flutter gen-l10n`, Dart format check and `flutter analyze --no-pub` | Localization generation passed. All 37 Dart files passed the format check and analysis reported no issues. |
| `flutter test --no-pub --reporter compact` | All 22 tests passed after enabling regular-user editing. The suite verifies that quick renewal offers the end date and the regular user opens the notes and amount editor from Details. |
| `node --experimental-strip-types --test --test-reporter=dot supabase/tests/account_admin.test.mjs` | All five account handler tests passed. |
| `flutter build apk --debug --no-pub` and Android SDK `apksigner verify --verbose` | Built `app/build/app/outputs/flutter-apk/app-debug.apk` and verified its v2 signature. SHA-256 `5A22267E58234DFB6C4AB1AC7E55B3A284E07887EEBB117A5D71874900CBFB28`. |

The disposable test container and bridge were removed. Docker Desktop returned to its stopped state. Hosted Supabase and physical Android checks remain pending on an owner-authorized development project and test device. The next incomplete phase is Phase 6 — Calendar.

## Phase 4 work log

- Added the catalog migration with a regular-user snapshot, four editable starter templates and twenty translated types. The starter migration leaves assignments and instance names to the administrator. There is one personal driving licence type. Slot provisioning fills missing slots on explicit assignments for deactivated owners and preserves existing dates and history.
- Added `app/lib/catalog/` for the regular two-level catalog and administrator category, type, instance, assignment and translation workflows. The regular catalog refreshes on entry, foreground resume and pull-to-refresh. The Flutter app switches between English, French and Arabic from the account preference. Locale changes apply immediately while saving and restore the last saved language on failure. Auth and account screens now use the localized resources under `app/lib/l10n/`.
- Added Flutter catalog tests and Supabase catalog fixtures. Updated the shared Auth fixture, the database and localization documentation, and the test runbook.

| Check | Actual result |
|---|---|
| `supabase migration up --stack phase4-verification`, `supabase migration list --stack phase4-verification` and `supabase db reset --stack phase4-verification --no-seed` | The Phase 4 migration applied over Phase 3. The history matched all five versions. The same migrations then rebuilt a clean disposable database. |
| `node supabase/tests/phase4_catalog.mjs` | Seven groups passed, covering the seeds, role and assignment scope, independent slots, publication, archive, restore and deactivated-account provisioning. The fixture verifies that the database rejects a partially translated custom instance. |
| Phase 2 direct API and Phase 3 Auth scripts against `phase4-verification` | Fourteen Phase 2 and ten Phase 3 portable-handler groups passed after the Phase 4 migration. |
| `supabase db query --stack phase4-verification --file supabase/tests/phase2_invariants.sql` and `supabase db advisors --stack phase4-verification --type all --level warn --fail-on warn` | SQL invariants passed. Security and performance advisors reported no issues. |
| `flutter pub get --offline --enforce-lockfile`, `flutter gen-l10n`, Dart format check and `flutter analyze --no-pub` | Dependencies resolved from the lockfile, localization generation succeeded, all 27 Dart files passed the format check and analysis reported no issues. |
| `flutter test --no-pub --reporter expanded` | All 14 tests passed, including administrator publication and back navigation, localized catalog retry, device locale, Arabic RTL and account preference rollback. |
| `node --experimental-strip-types --test --test-reporter=dot supabase/tests/account_admin.test.mjs` | All five handler tests passed. |
| `flutter build apk --debug --no-pub` and Android SDK `apksigner verify --verbose` | Built `app/build/app/outputs/flutter-apk/app-debug.apk` and verified its v2 signature. SHA-256 `17628F73037F44787ED33F61DAC769353A7DBDD9D3215957AFBBEA725AC3A559`. |

The disposable test container and bridge were removed and Docker Desktop returned to its stopped state. The hosted catalog and physical Android RTL checks remain pending. On the owner-authorized development project, apply the catalog migration, assign starter templates to test accounts and check all three languages on a phone. See [deployment.md](deployment.md). Realtime catalog refresh is in Phase 9.

## Phase 3 work log

- Added Flutter sign-in, invite onboarding, recovery, secure session storage, administrator TOTP and account management. The database checks the live session, protected role and administrator MFA. Account operations retain retry state across provider failures.
- Selected managed one-time email codes for the mobile invite and recovery flows. GoTrue can initialize a credential hash before an invitee chooses a password, so onboarding and protected data access require signed proof of password sign-in. Backend account actions disable access before removing the managed Auth identity.
- Changed Flutter authentication and app entry points, dependency manifests, Android backup policy and iOS Keychain settings under `app/`. Added the Auth lifecycle migration, `account-admin` Edge Function, templates and integration fixtures under `supabase/`. Updated the environment template, verification workflow and setup, security and test notes.

| Check | Actual result |
|---|---|
| `npx --no-install supabase config validate` and `node --check supabase/tests/phase3_auth.mjs` | Both passed. |
| `node --experimental-strip-types --test supabase/tests/account_admin.test.mjs` | All five handler tests passed. |
| Deno 2.9.6 `deno check --no-config supabase/functions/account-admin/index.ts` | The production Edge entry point and its handler passed type checking. |
| `flutter --no-version-check pub get --offline --enforce-lockfile`, Dart format check, `flutter --no-version-check analyze --no-pub` and `flutter --no-version-check test --no-pub --reporter expanded` | Locked dependencies resolved, all ten Dart files passed the format check, analysis reported no issues and all eight Flutter tests passed. |
| `flutter --no-version-check build apk --debug --no-pub` and Android SDK `apksigner verify --verbose` | Built `app/build/app/outputs/flutter-apk/app-debug.apk`. The APK signature verified using v2. SHA-256 `6647EAFC57B163C5EB16C42BC2B7BA94A09F21094376D67BE8A6A7FC0E2228A7`. |
| `supabase migration up --stack phase3-verification` and `supabase migration list --stack phase3-verification` | All four versioned migrations applied to the fresh native Supabase runtime. Local and database migration histories matched. |
| `node --experimental-strip-types supabase/tests/phase3_auth.mjs` in portable mode and with `SMART_DEADLINE_TEST_EDGE=deno` | All ten groups passed in each mode. The production Deno entry point ran over HTTP against local GoTrue, PostgREST and captured email. Verified password proof, invite and recovery code replay protection, admin MFA, session refresh and revocation, authorization, and lifecycle retries. |
| `SMART_DEADLINE_TEST_STACK=phase3-verification node supabase/tests/phase2_api.mjs`, `supabase db query --stack phase3-verification --file supabase/tests/phase2_invariants.sql` and `supabase db advisors --stack phase3-verification --type all --level warn --fail-on warn` | All fourteen direct API regression groups and the SQL invariants passed. Security and performance advisors reported no issues. |

The experimental Supabase CLI 3.4.0 native gateway returned HTTP 404 after `functions serve`. Eager stack startup timed out. Standalone Deno verified the function's HTTP entry point, and the Supabase gateway route remains unverified. The isolated containers and their dedicated networks were removed. Docker Desktop was returned to its manually paused state.

Hosted Function routing, SMTP delivery and secure storage on a physical Android phone remain unverified. The owner needs to authorize a hosted development project, configure custom SMTP and the Auth templates, and bootstrap the first administrator with TOTP using [the setup guide](deployment.md#phase-3-authentication-setup). All 33 product requirement sections remain unchanged.

## Phase 2 work log

- Added three versioned migrations for private tables, ownership constraints, live managed-session authorization, read-only API views and transactional deadline, catalog and rule mutations. The Data API exposes `api`. The local Auth config enables TOTP enrollment and verification so the admin policy is tested with a real AAL2 token.
- Made date saves use the server's Casablanca date after locking, keep independent write and date revisions, and archive the previous date pair on renewal. A changed end date cancels unsubmitted work for that revision and keeps history and already accepted work.
- Added disposable SQL and direct API fixtures in `supabase/tests/` and updated the setup and security notes.

| Check | Actual result |
|---|---|
| `supabase migration up --stack phase2-verification` and `supabase migration list --stack phase2-verification` | Applied migration versions 20261203120159, 20261203120207 and 20261203120212 to pristine PostgreSQL 17.12 using the pinned CLI 3.4.0. The migration list matched after restart. |
| `supabase db query --stack phase2-verification --file inputs/phase2_invariants.sql` | Passed. Six fixed Casablanca cases cover seasonal and 2026 rule transitions. The SQL also checked RLS and grants, protected the default global rule and verified two query plans with 4,800 synthetic deadlines. Planning rows were rolled back. |
| `node phase2_api.mjs` in the disposable stack project | All 14 groups passed with real Auth sessions, including TOTP elevation, logout, tenant and admin isolation, catalog moves and archive/restore, rule precedence, concurrent renewal and rollback of reminder cancellation if history write fails. |
| `supabase db advisors --stack phase2-verification --type security --level warn --fail-on warn` and the equivalent performance run | Both reported no issues. Local config validation and Node syntax check passed. |

Verification used the isolated native Linux runtime with zero published host ports. Hosted deployment, managed invitation and account lifecycle flows, and dispatch integration require their later phases. The owner should name and authorize a hosted development project before hosted verification.

## Phase 1 work log

- Initialized local Git on `main` and recorded Phase 0 in `c8fa7f9`. No remote is linked.
- Created the Flutter Android/iOS scaffold in `app/`, the launch screen with system light/dark themes, and two widget smoke tests. The locally selected Android IDs are `ma.smartdeadline.app` and `ma.smartdeadline.app.dev` for debug/profile. Confirm the permanent namespace before registration and release signing.
- Pinned Flutter 3.47.4/Dart 3.13.3, the Dart package lock and Gradle 9.3.1 with its published distribution checksum. Added read-only GitHub Actions checks, the pinned Supabase CLI and local project config, and updated the setup and test documents.
- The initial APK build failed because the installed NDK was incomplete. Preserved the damaged directory and let Gradle install NDK 28.2.13676358, Android SDK Platform 36 and CMake 3.22.1 using existing SDK licenses.
- The pinned Supabase CLI passed validation and a real local PostgreSQL 17.12 query. On this Docker Desktop host, the bridge's loopback setting still published service ports on all interfaces. Stopped the stack and verified its listeners were gone. A safe restart requires **Localhost only** port binding or another loopback-only Docker environment.
- The owner wants an online Supabase backend and GitHub Pages. Docker was used for development verification only and its settings were left unchanged. The deployment plan records GitHub Pages for static project information and approved download links. A browser client requires a separate scope decision.

### Phase 1 verification

| Check | Actual result |
|---|---|
| `flutter pub get --offline --enforce-lockfile`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded` in a clean Git index export | Lockfile resolved, analyzer reported no issues and both widget smoke tests passed. The same analyzer and widget tests also passed in the workspace. |
| `dart format --output=none --set-exit-if-changed app/lib app/test` | Passed with zero changes. |
| `flutter build apk --debug --no-pub` | First run failed because the NDK directory lacked `source.properties`. After SDK recovery the build passed in both the workspace and a clean export. `aapt dump badging` confirmed `ma.smartdeadline.app.dev` version `0.1.0+1`, and `apksigner verify` passed for both APKs. ZIP entry checks found no runtime environment or private signing files. Workspace debug APK SHA-256 is `0B1103C38932C83CD0E7B44B6F5B4695B2D8AE282881F254A9F047B80F171B7D`. |
| Android emulator via `adb -s emulator-5568` | The test emulator stayed offline. Stopped the instance started for this task. Native launch remains unverified. |
| `npm ci --ignore-scripts`, `npm audit --audit-level=moderate`, `npx --no-install supabase config validate` | Clean npm install passed, audit reported zero vulnerabilities and Supabase CLI 3.4.0 reported valid configuration with zero warnings/errors. |
| `npx --no-install supabase start --network-id smart-deadline-local-loopback` and a PostgreSQL version query | Real local PostgreSQL 17.12 queried successfully. Windows port inspection showed wildcard listeners despite the bridge option. Stopped the project with `supabase stop` and confirmed its listeners were gone. |
| GitHub Actions YAML parse, Git diff and staged secret-marker/generated-path checks, contract SHA-256, Markdown links | Passed locally. The product contract matches Phase 0 byte-for-byte. Hosted CI is pending an owner GitHub repository. |

### Phase 1 runtime verification completed on 2026-12-03

| Check | Actual result |
|---|---|
| Disposable non-serving Docker port probe on `smart-deadline-local-loopback` | Docker 29.10.1 still published IPv4 and IPv6 wildcard bindings and Windows reported a wildcard listener. The probe was stopped. Docker Desktop settings were left unchanged. |
| `npm ci --ignore-scripts` and `npx --no-install supabase config validate` in `node:24.20.0-bookworm-slim` | Passed with Supabase CLI 3.4.0. The temporary container ran as `node` on a dedicated bridge using copies of the tracked npm manifests and Supabase configuration. Docker inspection verified zero published host ports, host mounts, or host networking. |
| `SUPABASE_EXPERIMENTAL_STACK=1 npx --no-install supabase stack start --stack phase1-verification --runtime native --eager --preparation on-demand` | Real Supabase services started in the isolated Linux environment. `supabase db query --stack phase1-verification --read-only` completed successfully. Internal requests to `/auth/v1/health` and `/rest/v1/` returned successful responses over loopback. Startup and credential output stayed private. The disposable container and bridge were removed. |
| Android launch retry on read-only, headless AVD | Hardware acceleration initialized, but ADB reported the test emulator offline through the 105-second boot check. The emulator was stopped. APK installation and native launch remain unverified for device acceptance. The existing APK still matched the recorded SHA-256. |

For a Windows development stack directly accessible from the host, configure Docker Desktop's **Localhost only** binding and verify its listeners before use. Use the verified isolated runtime for container-internal development checks. Hosted verification requires a named owner-controlled development project and explicit authorization. Android SDK Command-line Tools are still absent from the local SDK, and iOS compilation requires macOS/Xcode.

## Phase 0 decisions and files

- [architecture.md](architecture.md) and [database.md](database.md) define the app boundaries, mobile wireframes, data model, role matrix and protected operations. Keep Flutter with Supabase Auth, Postgres/RLS, private Realtime and an independent Cron/Edge worker with FCM HTTP v1. Use stable per-user deadline records, authoritative Casablanca dates, online-only writes and an in-memory read snapshot.
- [notifications.md](notifications.md) and [translations.md](translations.md) specify daily or one-shot scheduling, same-day catch-up, an optional seven-day overdue limit, fenced provider handoff, recipient locale and translation error handling. Default lead is three days, time 10:00, overdue off. The daily key survives date, rule and language changes. A request already started may still reach the provider.
- [security.md](security.md) covers admin-managed invitations with MFA, secure session storage, installation ownership, account lifecycle and proposed retention. [deployment.md](deployment.md) gives console actions, ownership, device checks and free-tier risks. [tests.md](tests.md) adds coverage for stale work, timezone, authorization, handoff crashes and sync.
- [roadmap.md](roadmap.md) maps the 12 phases to the 33 requirement sections and records exit gates. [README.md](README.md) reflects the current state. This progress file completes the Phase 0 record.
- [requirements.md](requirements.md) and [AGENTS.md](AGENTS.md) remain byte-for-byte unchanged.

## Phase 0 checks run

| Command or inspection | Actual result |
|---|---|
| `git status --short --branch` and `git log -5 --oneline` | Both reported no Git repository. The directory has no `.git`. No commit was possible. `git --version` reported 2.51.0.windows.2. |
| `Get-Command` for local tools, Android SDK path checks, Flutter cache metadata read and `java -version` | Flutter 3.47.4 stable and Dart 3.13.3 in the SDK cache. Android Studio directory present. Java 25 present. `adb`, Android SDK environment variables and the default SDK directory were absent. A non-default SDK may exist. Supabase and Firebase CLI were not on PATH. Flutter/JDK/Gradle compatibility and a build remain unverified. |
| `docker version --format '{{.Client.Version}} {{.Server.Version}}'` | Docker client 29.4.3 is present. The Docker Desktop engine pipe was unavailable. |
| Read-only documentation verification with `Get-Content -Raw`, PowerShell regular expressions, `Get-FileHash -Algorithm SHA256` and `Test-Path` | Verified R01–R33 are in order and the full requirements file hash matches the starter. Verified roadmap coverage, Markdown fence balance, local Markdown links and documentation-only workspace scope. |
| Official documentation review | Supabase documents a Casablanca timezone fix for its older Postgres builds and limits built-in invitation/recovery email. FCM HTTP v1 and Android behavior, free-tier constraints, and APK distribution requirements were checked against the linked vendor sources. No project-specific settings or hosted services were verified. |

## Open decisions and owner actions

- **App identity.** Confirm the proposed permanent Android application ID before Firebase registration or release signing.
- **Before hosted Auth and push tests.** Identify the intended development Supabase and Firebase projects, choose the SMTP sender, designate the first admin, provide protected setup access and arrange a real Android device. Confirm the one-shot/overdue policy before Phase 7 if adjustments are needed. Verify project timezone and device behavior directly.
- **Before real personal data or release.** Confirm regions, retention, privacy and applicable Moroccan filing/transfer steps. Confirm acceptable hosting uptime and current Android verification requirements. Keep ownership and recovery of the release signing identity and explicitly approve any production deployment or spending. See [deployment.md](deployment.md).

## Workflow registration

2026-12-03 — Registered the one-phase `/next` workflow in [AGENTS.md](AGENTS.md) and [new_commands.md](new_commands.md#next). The documentation diff and product contract checksum checks passed. The first invocation completed Phase 1 verification.

## Performance: release builds (2026-12-14)

- **Cause.** `tool/publish-update.ps1` published `flutter build apk --debug` (~190 MB, JIT, no shrinking), which is why the app was slow and heavy on phones.
- **Change.** The script now builds `--release --target-platform android-arm,android-arm64` and publishes `app-release.apk` (still exactly one APK per release, as the update button requires). `android/app/build.gradle.kts` gives the release build the installed package name (`ma.smartdeadline.app.dev`) and the same debug signing key, with R8 minify and resource shrinking, so existing installs update in place. `lib/main.dart` now starts Firebase while Supabase restores the session instead of after it.
- **Checks.** `flutter analyze`: no errors or warnings (only deprecation infos from the newer 3.50.3 SDK used in the cloud check). `flutter test`: 92 passed. A release APK build and on-phone update test still need the owner's laptop (no Android SDK in the cloud check). Supabase performance advisors show only INFO items (3 unindexed FKs, unused indexes); not a cause of slowness at current size.
- **Owner action.** Publish the next update from the same laptop so the signing key matches.
