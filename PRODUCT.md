# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

Personal, family, and close-circle users in Morocco (invited by an administrator), plus the household/circle administrator managing accounts, categories, and reminder rules. Primary moment of use: quick phone checks when a push reminder lands, periodic glances to see what is overdue or coming due, and occasional quick renewals or voice-captured personal tasks on Android (with secondary use on Windows desktop).

## Product Purpose

Track everyday administrative, vehicle, household, and university deadlines in Morocco (such as car insurance, visite technique, vignette, CIN/passport, rent/utilities, and tuition) alongside personal tasks so nothing important expires unnoticed. Success means a non-technical family member immediately sees what is expired or urgent, renews an item in a few taps (or adds a task by voice), trusts that server-managed start dates and phone reminders stay accurate, and switches seamlessly between English, French, and Arabic (RTL).

## Positioning

A private, invite-only Moroccan household deadline manager with dynamic admin-configured hierarchies, automatic server-authoritative start dates (`Africa/Casablanca`), multilingual server-scheduled FCM push reminders (EN/FR/AR), encrypted personal notes, and voice-to-task entry—built as a single Android/Windows Flutter app with zero third-party SaaS lock-in.

## Operating Context

- Everyday Android phone usage (often one-handed, quick checks in daylight or evening) plus occasional Windows desktop use (`SmartDeadline.exe`).
- Live Supabase synchronization across devices with honest offline/stale indicators when connectivity drops.
- Trilingual switching at runtime without restart: English (`en`), French (`fr`), and Arabic (`ar`, full RTL layout with direction-aware icons).
- Multi-account switching on a shared or personal phone without re-entering passwords.
- Push notifications and in-app GitHub Releases updater operate on Android; Windows desktop uses manual zip updates.

## Capabilities and Constraints

- Preserve all existing features and workflows:
  - Regular user navigation: Home (status summary, urgent/expired spotlight, My Tasks, expandable category groups with copy management, quick Renew / Set deadline), Calendar (day/week/month/year views & filters), Notifications history, Renewal history, Profile/settings (language, switch account, updates), Voice-to-task sheet, and What's New bell.
  - Admin area (TOTP MFA-protected): Overview, Users/invitations, Categories & translations (EN/FR/AR), Reminder rules, Deadlines, Notification problems, Audit log, Settings.
  - Auth & onboarding: invite-only join/login, password recovery, account switching, MFA verification.
- Technical & product rules:
  - Flutter/Dart (Material 3) targeting Android primary and Windows desktop responsive layouts.
  - No hardcoded categories, translations, or reminder timing; start dates are strictly server-set and read-only in preview.
  - Status semantics (R11): unconfigured (neutral/grey), valid (green), approaching/upcoming (amber/orange), urgent/within reminder window including today (red), expired (deep/dark red) — never relying on color alone (always paired with labels/icons).
  - Keep `SmartDeadline_Codex_Starter` outside this repo untouched.
  - No new paid infrastructure; preserve all existing widget and accessibility tests.

## Brand Commitments

- Keep the product name **Smart Deadline** (localized as appropriate in existing ARB files).
- Full freedom to replace the entire visual system (colors, typography, surfaces, elevation, component language) in light and dark modes while preserving all features and product truth.

## Evidence on Hand

- Production Flutter codebase under `app/lib/` with full localization (`app_en.arb`, `app_fr.arb`, `app_ar.arb`), real domain models, and 17 test suites under `app/test/` including `accessibility_test.dart`.
- Complete specification and architecture docs (`README.md`, `requirements.md`, `architecture.md`, `database.md`, `notifications.md`, `translations.md`, `security.md`).
- No existing custom brand logo, photography, or `DESIGN.md` visual system (incumbent UI uses stock `ThemeData(colorSchemeSeed: Color(0xff245a4b))`).

## Product Principles

1. **Immediate urgency clarity:** Overdue and urgent deadlines surface first with unmistakable status cues (color + icon + plain label) so a five-second phone check answers "what needs action now?"
2. **Low-friction renewal and capture:** Updating an expiry date or speaking a task takes minimal steps and works cleanly for non-technical family members.
3. **Trustworthy state over decoration:** Server-authoritative dates, live sync/offline state, and reminder statuses are always honest and legible.
4. **First-class trilingual & RTL craft:** English, French, and Arabic (RTL) feel equally native—never cramped, clipped, or inverted awkwardly.
5. **Calm precision across light and dark:** Designed for frequent practical checks in both bright daylight and night use without visual noise.

## Accessibility & Inclusion

- Must pass Android accessibility guidelines in both light and dark modes, in LTR (`en`, `fr`) and RTL (`ar`): minimum 48×48dp tap targets, labeled controls, WCAG text contrast, and zero layout overflow at **2× text scaling** on narrow 360×780 phone screens (verified by `app/test/accessibility_test.dart`).
- Status states must never rely on color alone (always combine semantic color, icon, and localized text).
