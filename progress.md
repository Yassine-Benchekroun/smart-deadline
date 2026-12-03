# Project progress

Updated 2026-12-03.

## Current state

| Phase | Status |
|---|---|
| 0 — Planning and architecture | Complete. Documentation and read-only checks recorded below. |
| 1 — Project initialization | Implementation complete, verification partial. Android baseline passed. Safe Supabase runtime verification is open. |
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

Phase 0 produced the planning documents. Phase 1 adds the launch shell and local tooling. Feature tests and the application security audit are later-phase work.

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

### Remaining Phase 1 gates

- The local database ran, but a secure Supabase runtime remains unverified on this host because the CLI published all interfaces. Docker settings were left unchanged. For a repeat local run, set Docker Desktop to **Localhost only** before starting the project and verify the listeners. For an online development check, identify the owner-controlled Supabase development project and authorize its use separately. Use test data and keep production isolated.
- The Android emulator stayed offline, so actual device launch remains unverified. The Android builds and Flutter smoke tests passed. Android SDK Command-line Tools are still absent from the local SDK, and iOS compilation requires a macOS/Xcode environment.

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

- **Source ownership.** Provide the owner-controlled private GitHub repository URL and authorize remote setup when ready. Confirm the proposed permanent Android application ID before Firebase registration or release signing.
- **Phase 5.** R10 lists optional notes/amount in quick renewal, while AGENTS limits regular-user configure/renew input to a new end date. Proposed interpretation shows optional details as context and keeps editing them in a separate details action. Confirm this before implementing the affected screen.
- **Before hosted Auth and push tests.** Identify the intended development Supabase and Firebase projects, choose the SMTP sender, designate the first admin, provide protected setup access and arrange a real Android device. Confirm the one-shot/overdue policy before Phase 7 if adjustments are needed. Verify project timezone and device behavior directly.
- **Before real personal data or release.** Confirm regions, retention, privacy and applicable Moroccan filing/transfer steps. Confirm acceptable hosting uptime and current Android verification requirements. Keep ownership and recovery of the release signing identity and explicitly approve any production deployment or spending. See [deployment.md](deployment.md).

Phase 1 remains the next incomplete phase until the secure development backend check is resolved. Then request Phase 2 for the database schema and RLS. No schema, production deployment or hosted service changes were made in Phase 1.

## Workflow registration

2026-12-03 — Registered the one-phase `/next` workflow in [AGENTS.md](AGENTS.md) and [new_commands.md](new_commands.md#next). The documentation diff and product contract checksum checks passed. Awaiting an explicit `/next` invocation.
