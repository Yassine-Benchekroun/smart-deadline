# Smart Deadline architecture

Phase 0 design. Use one Flutter application with separate administrator and regular-user navigation, an owner-controlled Supabase backend and FCM HTTP v1. Android is the first release. Keep platform services behind small adapters for future iOS and APNs integration.

```mermaid
flowchart TD
  App[Flutter: regular and admin screens] --> Auth[Supabase Auth]
  App --> API[Authorized reads and mutations]
  API --> DB[(PostgreSQL with RLS)]
  DB --> RT[Private Realtime refresh signals]
  RT --> App
  Cron[Supabase Cron] --> Worker[Protected Edge dispatch worker]
  Worker --> DB
  Worker --> FCM[FCM HTTP v1]
  FCM --> Phone[Android notification panel]
  Phone --> App
```

## Boundaries

- Flutter handles navigation, accessibility, display and form validation. The server owns effective rules, the current Casablanca date, all authorization and reminder eligibility. Transmit date-only ISO values and UTC instants. Supply the server date and effective lead with dashboard and calendar data.
- Use platform secure storage for Auth sessions. Data adapters own Supabase requests, Realtime and reconciliation. Keep a per-account in-memory read snapshot while open and label it stale on connection loss. Initial writes require an online server response.
- The Data API exposes explicitly granted RLS reads and named mutations. Separate account-administration handlers use managed Auth's privileged API after verifying the caller. The worker uses limited Postgres privileges and server-only credentials. See [database.md](database.md) and [security.md](security.md).
- Keep local, hosted development and explicitly approved production configurations distinct. Version migrations and review environment changes. The owner retains access, recovery and signing control. See [deployment.md](deployment.md).

## Project layout

```text
app/                         # Flutter project from Phase 1
  lib/
    app/                     # Routes, themes, initialization
    core/                    # Date/time, config, errors, security
    l10n/                    # Flutter ARB resources
    features/
      auth/
      dashboard/
      categories/
      deadlines/
      calendar/
      notifications/
      history/
      settings/
      admin/
  test/
  integration_test/
supabase/
  migrations/
  functions/
  tests/
```

Separate UI, domain and data where the feature needs them. Phase 1 finalizes the owner-controlled Android application ID before Firebase registration. Use a distinct development application ID so test and release builds can coexist.

## Mobile wireframes

```text
SIGN IN                           HOME
Email [                ]         Urgent [2]   Expired [1]
Password [             ]         Total [7] Valid [2] Upcoming [1] Unconfigured [1]
[Sign in] [Forgot password]      [Car 1                        Expand]
Invite → password → language     Registration | Urgent · 3 days
Admin → authenticator check      05/12/2026 → 12/12/2029       [Renew]
                                 Insurance    | Unconfigured [Set deadline]
                                 Home | Calendar | Notifications | History | Profile

RENEW                            CALENDAR
Car 1 / Registration             [‹] [December 2029] [›] [Today] [Filters]
Previous start 05/12/2026        [Day] [Week] [Month] [Year]
Previous end   12/12/2029        12 [Registration] [+2 more] → authorized detail
New start      Today (preview)   Year view → month → selected day
New end        [Day / Month / Year]
                         [Cancel] [Save]

ADMIN OVERVIEW                   CATEGORY / TYPE EDITOR
Users | Configured | Urgent      Parent [         ] Icon [  ] Order [  ]
Expired | Dispatch failures      English [                         ]
Users       Categories           French  [                         ]
Instances   Translations         Arabic  [                         ]
Deadlines   Rules                [Preview assignments] [Publish]
Histories   Audit   Settings

RULE EDITOR                      PROFILE / HISTORY
Scope [Global / Main / Type]     [English] [Français] [العربية]
Effective settings and source    Password / session / notification permission
Lead [3]  Local time [10:00]     Renewal history → old/new dates and actor
Daily [On]  Overdue [Off]        Notifications   → status and authorized detail
Priority [Normal]       [Save]
```

Valid, upcoming, urgent, expired and unconfigured are mutually exclusive. Expired is fewer than 0 days (dark red), urgent is 0 through the effective lead (red), upcoming is the next 7 days (orange), and valid is beyond that (green). Unconfigured is grey. Pair color with text and icons. Put urgent and expired items first. The calendar uses the active expiry day with main-category, type and status filters. Keep old dates in history and label event cells and overflow for screen readers.

The calendar opens in month view and shares the authorized dashboard snapshot with deadline details. Today follows the server’s Casablanca date. The calendar refreshes on entry, foreground resume, after a local save and every 60 seconds while its tab is visible in the foreground. Online updates on another device appear on the next refresh. Phase 9 adds Realtime delivery.

Show the saved start date after server acknowledgment. On a version conflict, refresh and let the user reapply the chosen date. Include loading, empty, offline, denied and retry states. The owner approved a separate details action where regular users edit optional notes and MAD amounts for their own deadlines. Setup and renewal accept the end date. Admin previews the affected accounts and confirms destructive actions. Mirror layout and directional icons in Arabic, preserve readable mixed-direction dates, and verify TalkBack, large text, and light and dark themes.

## Data flow

1. Restore the secure session, verify the server's current account and role, join the caller's private channel and load authorized data. Clear account-specific state on logout, switch or known revocation.
2. A changed end date commits with ownership and version checks, renewal history and reminder invalidation. Dashboard and calendar read the same current deadline. Details edits use a separate mutation. See [database.md](database.md).
3. Application writes queue generic refresh events (implemented in Phase 9, see [Phase 9 notes](#phase-9-live-updates-and-administration)) for affected users in the same transaction. A backend-only emitter targets private topics bound to each subscriber's authenticated ID. Events carry only a refresh signal. Refetch through RLS and discard removed rows. Subscribe before taking the initial snapshot, coalesce refreshes, and refetch on reconnect and resume. Use bounded foreground refresh if the channel fails while the app is open. Realtime caches channel authorization, so every data fetch still checks current account state and access. [Realtime Broadcast](https://supabase.com/docs/guides/realtime/subscribing-to-database-changes) · [Realtime authorization](https://supabase.com/docs/guides/realtime/authorization)
4. Cron triggers a protected worker every minute. The worker checks eligibility, claims bounded work and submits localized pushes independently of the client. Tap opens the matching record through the authenticated API. An older revision can open the authorized current record with an outdated-reminder label. If access has gone, show a localized unavailable state.

Pin mutually compatible SDK and tool versions during Phase 1. Supabase Flutter v3 and CLI v3 changed interfaces, and recent CLI scaffolding uses `config.jsonc` for new projects. Check the selected versions and the Flutter/JDK/Gradle combination. [Supabase changelog](https://supabase.com/changelog.md) · [Flutter Android setup](https://docs.flutter.dev/platform-integration/android/setup)

## Phase 9 live updates and administration

- Statement-level triggers on profiles, roles, assignments, instances, deadlines, reminder ledger, catalog tables, translations, rules and audit log call `app_private.refresh_after_change`. It works out the affected accounts (owner rows, holders of a category, everyone for the global rule) plus all active administrators and calls `realtime.send` with an empty payload on `user:<id>`. Broadcasts are rows in `realtime.messages`, so a rolled-back write sends nothing.
- `realtime.messages` policies: authenticated callers may read only their own topic while `caller_role()` is set (active account, current managed session, MFA for admins). Only `smart_deadline_owner` may insert, and only empty `refresh` events to a `user:<uuid>` topic. Clients cannot publish.
- Flutter `SupabaseLiveUpdates` follows the signed-in account's topic from `AuthGate`. `LiveSignal` coalesces bursts (300 ms), refreshes after a rejoin because signals sent while disconnected are lost, and refreshes every 60 s while the channel is interrupted. `AuthGate` re-reads the account on every signal (deactivation, role or language changes); the dashboard, calendar, histories, notifications, catalog and admin screens reload through `LiveRefreshListener`.
- When a read fails for network reasons, the dashboard and calendar keep the last server copy with an offline banner and its time. A refused read (`PostgrestException` or `AuthException`) discards it.
- Administrators land on an overview (`api.admin_overview`), with Accounts, Categories and Activity sections. Activity lists failed, uncertain and partly delivered reminders (`api.admin_reminder_problems`, no message text or tokens) and the audit log (`api.audit_log_page`, keyset paging by time and ID). The global reminder rule is edited from the overview; overrides stay with their category or type. Per-account deadlines, renewal history and notification history open from the account list.

