# Project progress

Updated 2026-12-02.

## Current state

| Phase | Status |
|---|---|
| 0 — Planning and architecture | Complete. Documentation and read-only checks recorded below. |
| 1 — Project initialization | Not started |
| 2 — Database and RLS | Not started |
| 3 — Authentication | Not started |
| 4 — Categories and translations | Not started |
| 5 — Dashboard and deadlines | Not started |
| 6 — Calendar | Not started |
| 7 — Notification engine | Not started |
| 8 — Renewal/notification integration | Not started |
| 9 — Administration and Realtime | Not started |
| 10 — Testing/security | Not started |
| 11 — Deployment/APK | Not started |

The workspace contains the starter documents and configuration. Phase 0 created no source code, migrations, accounts, credentials, hosted resources, billing changes or APK. Runtime tests and security audit are pending implementation.

## Phase 0 decisions and files

- [architecture.md](architecture.md) and [database.md](database.md) define the app boundaries, mobile wireframes, data model, role matrix and protected operations. Keep Flutter with Supabase Auth, Postgres/RLS, private Realtime and an independent Cron/Edge worker with FCM HTTP v1. Use stable per-user deadline records, authoritative Casablanca dates, online-only writes and an in-memory read snapshot.
- [notifications.md](notifications.md) and [translations.md](translations.md) specify daily or one-shot scheduling, same-day catch-up, an optional seven-day overdue limit, fenced provider handoff, recipient locale and translation error handling. Default lead is three days, time 10:00, overdue off. The daily key survives date, rule and language changes. A request already started may still reach the provider.
- [security.md](security.md) covers admin-managed invitations with MFA, secure session storage, installation ownership, account lifecycle and proposed retention. [deployment.md](deployment.md) gives console actions, ownership, device checks and free-tier risks. [tests.md](tests.md) adds coverage for stale work, timezone, authorization, handoff crashes and sync.
- [roadmap.md](roadmap.md) maps the 12 phases to the 33 requirement sections and records exit gates. [README.md](README.md) reflects the current state. This progress file completes the Phase 0 record.
- [requirements.md](requirements.md) and [AGENTS.md](AGENTS.md) remain byte-for-byte unchanged.

## Checks run

| Command or inspection | Actual result |
|---|---|
| `git status --short --branch` and `git log -5 --oneline` | Both reported no Git repository. The directory has no `.git`. No commit was possible. `git --version` reported 2.51.0.windows.2. |
| `Get-Command` for local tools, Android SDK path checks, Flutter cache metadata read and `java -version` | Flutter 3.47.4 stable and Dart 3.13.3 in the SDK cache. Android Studio directory present. Java 25 present. `adb`, Android SDK environment variables and the default SDK directory were absent. A non-default SDK may exist. Supabase and Firebase CLI were not on PATH. Flutter/JDK/Gradle compatibility and a build remain unverified. |
| `docker version --format '{{.Client.Version}} {{.Server.Version}}'` | Docker client 29.4.3 is present. The Docker Desktop engine pipe was unavailable. |
| Read-only documentation verification with `Get-Content -Raw`, PowerShell regular expressions, `Get-FileHash -Algorithm SHA256` and `Test-Path` | Verified R01–R33 are in order and the full requirements file hash matches the starter. Verified roadmap coverage, Markdown fence balance, local Markdown links and documentation-only workspace scope. |
| Official documentation review | Supabase documents a Casablanca timezone fix for its older Postgres builds and limits built-in invitation/recovery email. FCM HTTP v1 and Android behavior, free-tier constraints, and APK distribution requirements were checked against the linked vendor sources. No project-specific settings or hosted services were verified. |

## Open decisions and owner actions

- **Phase 1.** Choose the permanent Android application ID namespace and owner GitHub repository. Resolve Android SDK discovery or installation and start the Docker engine when the local backend is needed. Authorize the next phase separately.
- **Phase 5.** R10 lists optional notes/amount in quick renewal, while AGENTS limits regular-user configure/renew input to a new end date. Proposed interpretation shows optional details as context and keeps editing them in a separate details action. Confirm this before implementing the affected screen.
- **Before hosted Auth and push tests.** Identify the intended development Supabase and Firebase projects, choose the SMTP sender, designate the first admin, provide protected setup access and arrange a real Android device. Confirm the one-shot/overdue policy before Phase 7 if adjustments are needed. Verify project timezone and device behavior directly.
- **Before real personal data or release.** Confirm regions, retention, privacy and applicable Moroccan filing/transfer steps. Confirm acceptable hosting uptime and current Android verification requirements. Keep ownership and recovery of the release signing identity and explicitly approve any production deployment or spending. See [deployment.md](deployment.md).

Recommended next step is Phase 1 after owner authorization, starting with local project initialization and a verified Android toolchain.
