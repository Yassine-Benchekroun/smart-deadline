# Development roadmap

Execute only the requested phase. Start with [progress.md](progress.md) and the relevant sections of [requirements.md](requirements.md). Use local checks first and record evidence at each exit. Requirement references show primary coverage across all 33 sections.

| Phase | Scope | Exit gate | Requirements |
|---|---|---|---|
| 0 | Verify stack, environment and limits. Review data model, access, UI, notifications, security and owner setup. | Design, decisions, outstanding owner confirmations and documentation checks recorded. | R01, R19–R22, R25–R28, R33 |
| 1 | Initialize local Git and Flutter. Finalize app IDs, verify JDK/SDK, pin tools/dependencies and lay out local Supabase and CI checks. | Clean checkout reproduces baseline build, analysis and smoke tests. Local DB toolchain runs. Record unavailable environment dependencies. | R21, R24, R27–R30 |
| 2 | Create versioned schema, ownership constraints, RLS/API grants, protected mutations and local fixtures. | Fresh local migrations, direct API isolation tests and transactional invariants pass under real role contexts. | R03–R06, R15–R16, R19–R20, R25 |
| 3 | Managed invitations/recovery, secure sessions, roles, admin MFA/bootstrap and deactivation/deletion lifecycle. | Correct role access, recovery, refresh and revocation verified. Hosted email to real test recipients needs approved SMTP. | R02–R03, R25, R33 |
| 4 | Dynamic categories, assignments, instances, three-language publication and static localization foundation. | Verify two-level catalog changes and scoped assignment, independent records and publication rules. | R04, R13–R14 |
| 5 | Dashboard, deadline details, date-only setup and renewal, separate notes and amount editing, and renewal history. | Changed-date, unchanged, rejected and concurrent saves pass. Labels, counts and statuses match the server date. Separate detail edits preserve dates and date revisions. | R05–R06, R09–R11, R15, R18, R20, R24 |
| 6 | Real calendar, filters, date navigation, accessible events and detail. | Active event moves on renewal, relevant past events and overflow are shown, and RTL is verified. | R12–R14, R18, R20, R24 |
| 7 | Add rules, dispatch worker, device bindings, provider outcomes, history and operator checks. | Local fake-clock and provider failure checks pass. Verify hosted time zone, scheduler and physical test push with authorized test resources. | R07–R08, R16, R20, R22, R33 |
| 8 | Integrate renewal with dispatch, concurrency, stale revisions and rule changes. | Mandatory A/B 2029→2037 fixture and race tests pass. Record the residual provider-in-flight behavior and lock contention. | R06, R09–R10, R22, R26 |
| 9 | Admin UI, Realtime, reconnect, audit and localization completion. | Online changes and access removal arrive without manual refresh. Verify audience isolation, stale behavior and all three locales. | R03–R04, R13–R18, R23–R25, R31 |
| 10 | Full regression, security review, privacy, accessibility and physical-device acceptance. | Evidence recorded, critical findings resolved and operational limits reviewed. | R24–R26, R29–R30 |
| 11 | Owner-authorized production deployment, protected signing, APK/ZIP delivery and handover. | Verify real backend operation, signed APK install and upgrade, source archive and owner maintenance access. | R01, R29, R32–R33 |

## Phase 0 decisions and later gates

- Keep Android-first Flutter/Dart, Supabase Auth/Postgres/RLS/Realtime, Supabase Cron and Edge Functions, and FCM HTTP v1. Verify exact tool versions in Phase 1. Record the actual DB tzdata check in Phases 2 and 7 before using Casablanca production scheduling.
- Use invite-only onboarding, administrator MFA and explicit assignment of existing users. A new user gets an explicit first assignment. Keep personal driving licence records independent of cars. Finalize owner namespace and development package identity in Phase 1. See [architecture.md](architecture.md) and [database.md](database.md).
- Use server push and online-only writes initially. Plan editable defaults of 3 days at 10:00, same-day catch-up, one-shot when daily is off, optional overdue up to 7 days, and 7 UI-only days of orange status beyond the effective lead. See [notifications.md](notifications.md). Record any owner adjustments before the affected phase.
- Preserve the regular-user date-only renewal rule. Confirm the R10 optional details presentation before Phase 5. Confirm notification policy before Phase 7 and approve real-data retention, region and sender choices before introducing real personal data. See [progress.md](progress.md) and [deployment.md](deployment.md).

## Evidence standard

For each phase record files, exact commands and actual results, decisions, deviations, owner actions, blockers and the next phase. Record a Git checkpoint when possible. Keep scope to the requested phase. Runtime or release gates require actual test or device evidence.
