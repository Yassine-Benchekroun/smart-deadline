---
name: Smart Deadline
description: Warm, high-clarity Material 3 household deadline manager for Android and Windows in English, French, and Arabic (RTL).
colors:
  royal-cobalt: "#1D4ED8"
  sky-cobalt-dark: "#60A5FA"
  cobalt-wash: "#DBEAFE"
  cobalt-ink: "#1E3A8A"
  oat-ground: "#F5F0E8"
  pure-card: "#FFFFFF"
  warm-linen: "#F6F1E9"
  sand-medallion: "#EFE8DC"
  taupe-hairline: "#DFD6C7"
  stone-outline: "#8C8275"
  espresso-ink: "#231F1B"
  umber-secondary: "#5E564D"
  obsidian-ground: "#161412"
  walnut-card: "#211E1A"
  charcoal-inset: "#2A2520"
  charcoal-hairline: "#3D362E"
  alabaster-ink: "#F5F0E8"
  garnet-expired: "#881337"
  rose-expired-fill: "#FFE4E6"
  crimson-urgent: "#B91C1C"
  blush-urgent-fill: "#FEE2E2"
  ochre-upcoming: "#9A3412"
  apricot-upcoming-fill: "#FFEDD5"
  emerald-valid: "#166534"
  mint-valid-fill: "#DCFCE7"
typography:
  page-title:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "23px"
    fontWeight: 700
    lineHeight: 1.25
    letterSpacing: "-0.4px"
  section-title:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "16px"
    fontWeight: 600
    lineHeight: 1.35
    letterSpacing: "-0.1px"
  body-default:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 400
    lineHeight: 1.4
  label-strong:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 600
    lineHeight: 1.3
  meta-label:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "12px"
    fontWeight: 600
    lineHeight: 1.35
  tabular-data:
    fontFamily: "Roboto, Segoe UI, sans-serif"
    fontSize: "14px"
    fontWeight: 600
    lineHeight: 1.35
    fontFeature: "tnum"
rounded:
  inset: "14px"
  card: "20px"
  sheet: "24px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
components:
  button-primary:
    backgroundColor: "{colors.royal-cobalt}"
    textColor: "{colors.pure-card}"
    typography: "{typography.label-strong}"
    rounded: "{rounded.pill}"
    padding: "12px 20px"
    height: "48px"
  button-secondary:
    backgroundColor: "{colors.pure-card}"
    textColor: "{colors.espresso-ink}"
    typography: "{typography.label-strong}"
    rounded: "{rounded.pill}"
    padding: "12px 18px"
    height: "48px"
  card-surface:
    backgroundColor: "{colors.pure-card}"
    textColor: "{colors.espresso-ink}"
    rounded: "{rounded.card}"
    padding: "16px"
  inset-shelf:
    backgroundColor: "{colors.warm-linen}"
    textColor: "{colors.espresso-ink}"
    rounded: "{rounded.inset}"
    padding: "14px"
  status-pill-expired:
    backgroundColor: "{colors.rose-expired-fill}"
    textColor: "{colors.garnet-expired}"
    typography: "{typography.meta-label}"
    rounded: "{rounded.pill}"
    padding: "5px 10px"
  status-pill-urgent:
    backgroundColor: "{colors.blush-urgent-fill}"
    textColor: "{colors.crimson-urgent}"
    typography: "{typography.meta-label}"
    rounded: "{rounded.pill}"
    padding: "5px 10px"
  status-pill-valid:
    backgroundColor: "{colors.mint-valid-fill}"
    textColor: "{colors.emerald-valid}"
    typography: "{typography.meta-label}"
    rounded: "{rounded.pill}"
    padding: "5px 10px"
  input-field:
    backgroundColor: "{colors.warm-linen}"
    textColor: "{colors.espresso-ink}"
    typography: "{typography.body-default}"
    rounded: "{rounded.inset}"
    padding: "14px 16px"
  nav-bar:
    backgroundColor: "{colors.pure-card}"
    textColor: "{colors.umber-secondary}"
    height: "80px"
---

# Design System: Smart Deadline

## Overview

**Creative North Star: "Warm Pocket"**

Smart Deadline is designed as a calm, warm, everyday household utility built for five-second phone checks in Morocco across English, French, and Arabic (RTL). Rather than adopting cold enterprise spreadsheets or generic stock Material teal-on-grey cards, the interface rests on a sunlit oat-stone ground (`#F5F0E8` in light mode, warm obsidian `#161412` in dark mode) topped with generously rounded white cards (`20dp` radius) and crisp `1dp` warm hairline borders.

Every visual decision serves immediate family clarity: overdue and urgent documents surface first with plain-language status pills (combining semantic color, icon, and text) and a single vivid cobalt action color (`#1D4ED8` light / `#60A5FA` dark) reserved strictly for tappable actions and active navigation. Inside cards, data shelves and status counters sit on borderless warm-linen recesses rather than nested boxes, keeping visual density calm even at `2×` system font scaling.

**Key Characteristics:**
- Warm oat-stone light ground (`#F5F0E8`) and warm espresso dark ground (`#161412`) with zero cold blue-grey wash.
- Soft-cornered `20dp` elevated cards framed once with crisp `1dp` warm taupe borders (`#DFD6C7` / `#3D362E`) and `elevation: 0`.
- Single saturated royal cobalt (`#1D4ED8` / `#60A5FA`) reserved exclusively for interactive controls and active navigation.
- High-contrast semantic status pills pairing color, Material icon, and localized text for Expired, Urgent, Upcoming, Valid, and Unconfigured states.
- Tabular figures (`FontFeature.tabularFigures()`) on every date, countdown, counter, and MAD currency value, with first-class Arabic RTL mirroring.

## Colors

Warm neutrals form the quiet architectural backdrop while one vivid cobalt owns every primary interaction and five high-contrast semantic tones communicate deadline urgency.

### Primary
- **Royal Cobalt** (`#1D4ED8` light / `#60A5FA` dark): Primary action buttons (`Renew`, `Save`, `Voice` FAB), focused text inputs, Today's calendar circle, and active navigation destination icons/labels.
- **Cobalt Wash** (`#DBEAFE` light / `#1C3459` dark): Soft active indicator pill in `NavigationBar` / `NavigationRail`, active filter chips, and primary icon medallions; paired with **Cobalt Ink** (`#1E3A8A` light / `#DBEAFE` dark).

### Neutral
- **Oat Ground** (`#F5F0E8`) / **Obsidian Ground** (`#161412`): Scaffold and app-bar background across every screen.
- **Pure Card** (`#FFFFFF`) / **Walnut Card** (`#211E1A`): Primary card surfaces, persistent bottom navigation bar, navigation rail, dialogs, and bottom sheets.
- **Warm Linen** (`#F6F1E9`) / **Charcoal Inset** (`#2A2520`): Borderless recessed shelves (`WarmInsetPanel`), overview stat tiles, calendar weekday header, and filled form inputs.
- **Sand Medallion** (`#EFE8DC`) / **Charcoal Medallion** (`#2E2923`): Soft rounded-square `WarmIconBadge` backgrounds for neutral category and settings icons.
- **Taupe Hairline** (`#DFD6C7`) / **Charcoal Hairline** (`#3D362E`): `1dp` structural card outlines, navigation bar dividers, and list separators.
- **Espresso Ink** (`#231F1B`) / **Alabaster Ink** (`#F5F0E8`): Primary text and active icons (≥14:1 contrast).
- **Umber Secondary** (`#5E564D` light / `#C2B9AC` dark): Secondary labels, subtitles, and muted icons (≥5.9:1 contrast on all surfaces).

### Semantic Status
- **Expired** (`#881337` on `#FFE4E6` light / `#FDA4AF` on `#421423` dark): Past-due deadlines requiring immediate renewal.
- **Urgent** (`#B91C1C` on `#FEE2E2` light / `#FCA5A5` on `#431616` dark): Deadlines due today or inside the active reminder lead window.
- **Upcoming** (`#9A3412` on `#FFEDD5` light / `#FDBA74` on `#3E210F` dark): Approaching deadlines and offline stale banners.
- **Valid** (`#166534` on `#DCFCE7` light / `#86EFAC` on `#133420` dark): Healthy deadlines with comfortable lead time and delivered notifications.
- **Unconfigured** (`#57534E` on `#EFE8DC` light / `#C7BFB4` on `#2B2621` dark): Deadlines with no expiry date set yet and neutral counters.

### Named Rules
**The Action-Only Cobalt Rule.** Reserve Royal Cobalt (`#1D4ED8` light / `#60A5FA` dark) strictly for elements the user can press or currently selected navigation; decorative badges, category shells, and disabled buttons must drop cobalt completely.

**The Icon-Plus-Label Status Rule.** Never express deadline urgency through color alone—every status indicator pairs its semantic `StatusTone` with a distinct Material icon (`error_outline`, `warning_amber_rounded`, `schedule`, `check_circle_outline`, `remove_circle_outline`) and plain localized label.

## Typography

**System Face Stack:** Roboto on Android and Segoe UI on Windows (with native Arabic script fallback in RTL), keeping body copy, controls, and multilingual labels crisp and zero-latency across EN, FR, and AR. Every numeric readout—dates (`DD/MM/YYYY`), countdowns, counters, and MAD amounts—uses `FontFeature.tabularFigures()` via `tabularStyle(...)` in `app/lib/theme/app_theme.dart`.

### Hierarchy
- **Page Title (`titleLarge`):** 23sp, SemiBold/Bold (700), `-0.4` tracking — top AppBar headings (`Deadlines`, `Calendar`, `Deadline details`, `المواعيد النهائية`).
- **Section & Card Title (`titleMedium`):** 16sp, SemiBold (600), `-0.1` tracking — section headers (`Needs attention`), document titles, and folder titles.
- **Subsection Title (`titleSmall`):** 14sp, SemiBold (600) — compact emphasis inside detail/filter cards and bold numeric tile counts.
- **Body (`bodyLarge` / `bodyMedium`):** 16sp / 14sp, Regular (400), `1.4` line height — notes, descriptions, and empty states.
- **Labels & Metadata (`labelLarge` / `labelMedium` / `bodySmall`):** 14sp / 12sp, SemiBold (600) for pills and buttons; Regular (400) in `onSurfaceVariant` for secondary metadata.

## Layout

- **Compact mobile (`< 900dp`):** Single-column scrolling canvas with `16dp` horizontal outer padding, `12–14dp` vertical rhythm between cards, and a persistent `80dp` Material 3 `NavigationBar` with top `1dp` warm border.
- **Expanded Windows / tablet (`>= 900dp`):** Bottom bar upgrades automatically to a persistent left `NavigationRail` (`labelType: all`) separated by a `1dp` vertical hairline, with centered content columns (`maxWidth: 760dp` on Dashboard/History/Notifications, `840dp` on Calendar, `640dp` on Detail, `540dp` on Auth/Account) and `WarmAppBarTitle` aligning page headings to the centered column edge.
- **Status Overview Grid:** Responsive `LayoutBuilder` grid inside the Home overview card—2 columns × 3 rows below `520dp`, 3 columns × 2 rows at `520dp+`, with `8dp` gaps and zero orphan rows.
- **RTL & Scaling:** All directional padding/alignment uses Flutter directional APIs (`EdgeInsetsDirectional`, `AlignmentDirectional`, `BorderDirectional`), numeric dates stay `TextDirection.ltr`, and every primary screen supports `2×` system text scale at `360×780` with zero overflow.

## Elevation & Depth

**The Border-Once Rule.** Warm Pocket uses flat tonal elevation (`elevation: 0`) paired with a single `1dp` warm hairline border (`#DFD6C7` light / `#3D362E` dark) on top-level cards, dialogs, and navigation chrome—never combining blurred drop shadows with borders, and never drawing bordered cards inside bordered cards.

- **Layer 0 (Ground):** `#F5F0E8` / `#161412` canvas.
- **Layer 1 (Card & Shell):** `#FFFFFF` / `#211E1A` with `1dp` `cardBorder`, `elevation: 0`.
- **Layer 2 (Recessed Shelf):** Borderless `#F6F1E9` / `#2A2520` (`WarmInsetPanel` and status overview tiles) inside cards, or `1dp` `Divider` rows inside expanded category folders.

## Shapes

- **Cards (`20dp` radius):** All primary cards (Status Overview, Needs Attention, Category Folders, My Tasks, Calendar Grid, History, Notifications, Auth/Profile).
- **Recessed Shelves & Form Inputs (`14dp` radius):** `WarmInsetPanel`, status overview stat tiles, and `InputDecorationTheme` text/dropdown fields.
- **Icon Medallions (`0.32 × size` radius):** Rounded-square `WarmIconBadge` containers (`36–56dp`, typically `40dp` with `~12.8dp` corners).
- **Interactive Controls & Pills (`999dp` / `StadiumBorder`):** `FilledButton`, `OutlinedButton`, `TextButton`, `FloatingActionButton.extended`, `ChoiceChip`, and `WarmStatusPill`.
- **Dialogs & Bottom Sheets (`24dp` radius):** Modal dialogs and drag-handled bottom sheets (`What's new`, category copy dialogs).

## Components

- **Primary Action Button (`FilledButton`):** Pill-shaped (`999dp`), `48dp` minimum height, Royal Cobalt fill (`#1D4ED8` / `#60A5FA`), white/deep-navy label, `12px 20px` padding. Disabled state drops cobalt to muted neutral surface.
- **Secondary & Text Buttons (`OutlinedButton`, `TextButton`):** Pill-shaped, `48dp` minimum height; `OutlinedButton` carries `1dp` `outline` border; `TextButton` carries cobalt foreground for inline actions (`Details`, `Cancel`, `Today`).
- **Status Overview Tiles (`_metric`):** Borderless `14dp` warm-linen (`#F6F1E9` / `#2A2520`) tiles inside the Home overview card, tinted softly with `StatusTone.background` when non-zero, pairing a `16dp` status icon with plain label and bold tabular numeral.
- **Needs Attention Action Card (`_AttentionCard`):** `20dp` white card with semantic `WarmIconBadge`, document title, category + tabular expiry date subtitle, `WarmStatusPill` on the leading edge, and a thumb-reachable cobalt `Renew` pill on the trailing edge.
- **Category Folder (`ExpansionTile` inside `Card`):** `20dp` white card with `WarmIconBadge`, bold title, collapsed localized summary (`3 deadlines · Expired 1 · Urgent 1`), and flat `1dp` divider-separated deadline rows inside when expanded (zero nested bordered boxes).
- **Unified Calendar Grid (`DeadlineCalendar`):** Single `20dp` white `Card` with warm-linen weekday header, `1dp` hairline grid cells, `48dp` minimum tap-target day buttons, cobalt circular Today badge, and compact semantic dot + title event pills.
- **Navigation Bar & Rail (`NavigationBar` / `NavigationRail`):** Pure white / warm walnut surface with `1dp` hairline divider, `80dp` mobile bar height, Cobalt Wash (`#DBEAFE` / `#1C3459`) selection indicator, filled selected icons, and concise single-line localized labels (`Home`, `Calendar`, `Alerts`, `History`, `Profile` / `حسابي`).
- **Voice FAB (`FloatingActionButton.extended`):** Pill-shaped (`StadiumBorder`), `elevation: 0`, Royal Cobalt fill, anchored bottom-right clear of the bottom-left `UpdateButton` in both LTR and Arabic RTL.

## Do's and Don'ts

### Do:
- **Do** read every color and semantic status tone from `SmartDeadlineTheme` and `DeadlineStatusPalette.of(context)` in `app/lib/theme/app_theme.dart` so light and dark modes stay synchronized.
- **Do** use `tabularStyle(...)` (`FontFeature.tabularFigures()`) on every date (`DD/MM/YYYY`), countdown, counter, and MAD currency amount.
- **Do** keep all touch targets at least `48×48dp`, use directional layout widgets (`EdgeInsetsDirectional`, `AlignmentDirectional`), and verify `2×` text scaling in EN, FR, and AR.
- **Do** separate items inside an expanded card with `1dp` `Divider` lines or borderless `WarmInsetPanel` shelves (`14dp` radius).
- **Do** keep navigation labels concise enough to remain single-line at `390dp` across English, French, and Arabic.

### Don't:
- **Don't** nest a bordered `Card` inside another bordered `Card`.
- **Don't** add eyebrow kickers above section headings or one-sided accent stripes on rounded cards.
- **Don't** use Royal Cobalt (`#1D4ED8` / `#60A5FA`) on non-interactive decorative badges, static category icons, or disabled buttons.
- **Don't** stack drop shadows on top of `1dp` card borders—cards use `elevation: 0` plus a single warm hairline border.
- **Don't** rely on color alone for deadline status; always render both the semantic icon and localized status text.
