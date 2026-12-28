---
version: 1
slug: "app-lib-app-smart-deadline-app-dart"
primary_target: "app/lib/app/smart_deadline_app.dart"
related_targets: ["app/lib/deadlines/deadline_dashboard.dart","app/lib/theme/app_theme.dart"]
---

# Smart Deadline — Full App Visual Redesign

## Scope & Mode

- **Scope:** Full Flutter app visual system (`app/lib/theme/` + all primary user screens: Home Dashboard, Calendar, Deadline Detail & Quick Renew, Renewal History, Notifications, My Tasks, Voice-to-Task, Auth/Account/Profile, What's New, Updates, Stale Banner, and Admin Shell/Overview).
- **Mode:** `Operate` (`android` primary, Material 3, responsive Windows desktop support, EN/FR/AR RTL, light & dark modes).
- **User-confirmed priorities:** Action-first Home screen (overdue & urgent pinned at top with one-tap Renew before categories and My Tasks); Home scanning & one-tap Renew as the primary job; warm, plain-language clarity (never cold/corporate, never icon-only guesswork).

## Direction contract

- **THESIS:** Smart Deadline owns a warm, calm, family-first Material 3 pocket utility where every urgent or expired household document reads at a glance and renews in one tap—refusing stock Material teal-on-grey defaults and cold enterprise spreadsheets.
- **OWN-WORLD:** Warm tinted oat-stone ground (`#F5F0E8` light / `#161412` dark), soft-cornered (`20dp`) pure-white elevated cards (`#FFFFFF` / `#211E1A`) with crisp `1dp` warm taupe borders (`#E2D9CB` / `#3A342D`), warm linen inset tiles (`#EFE8DC` / `#2A2621`), and a single vivid cobalt action color (`#1D4ED8` light / `#60A5FA` dark) reserved strictly for tappable controls and the active navigation tab—paired with unmistakable high-contrast semantic status pills (icon + color + plain label) and tabular numerals (`FontFeature.tabularFigures()`).
- **STORY:** On a 5-second phone check, a family member immediately understands how many deadlines are expired, urgent, upcoming, or valid, spots any overdue/urgent document pinned right at the top, and taps **Renew** directly (or captures a task by voice) with full confidence in server-authoritative dates.
- **FIRST VIEWPORT:** Transparent warm-ground top app bar with bold `Smart Deadline` title and utility actions, a single soft-cornered **Status Overview Card** with compact warm-inset counters (Expired / Urgent / Soon / Valid + Total), a **Needs Attention** action section with rounded white cards showing document name, category, expiry date, status pill, and a pill-shaped cobalt **Renew** button, followed by expandable **Category Folders** (clean inset rows—no nested cards) and **My Tasks**, anchored by the cobalt **Voice** FAB (bottom-right) and persistent white Material 3 `NavigationBar` (`NavigationRail` on wide desktop `>= 900dp`).
- **FORM:** Warm Pocket (`digital-design-canon-warm-consumer-app-surface`, competitive challenger chosen by the user on the visual decision board); `seed:bf5c3c19dcdd4730`.
- **FINISH:** "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
