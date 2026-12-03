# Smart Deadline — complete product requirements

Status: owner-provided requirements consolidated from the 33-section specification and follow-up decisions. Architecture choices are proposed until Phase 0 verification. No implementation or test is claimed by this document.

## R01. Objective and scope
Build a secure, reliable, multilingual mobile application for administrative, financial, household, vehicle and university deadlines in Morocco. Users must receive native phone reminders before expiry. Administrators must manage configuration remotely without a new APK. Android is the initial target; maintain iOS-compatible source where practical. Deliver a functioning product, not a visual prototype. All ordinary application operation must be independent of the coding agent after deployment.

## R02. Authentication
Support email/password account creation (admin-managed or regular registration subject to the onboarding policy), login, password recovery and modification, persistent sessions, automatic session restoration, manual logout, refresh, revocation, deactivation and secure account deletion. Users do not re-enter passwords on each launch while a valid session can be restored. Use managed password hashing, not reversible encryption or plaintext; administrators cannot read passwords. Use secure device token storage, HTTPS, rate limits and server-side authorization. Do not hardcode credentials. See `security.md`.

## R03. Roles
Exactly two application roles: administrator and regular user. The same APK routes users to the appropriate UI after verified authentication.

Administrator: create/search/view/edit/activate/deactivate/remove accounts; view and modify all authorized application user deadlines; manage categories, subcategories, instances, assignment, order, icons, translations, archive/restore and safe removal; configure global and specific reminder settings; inspect notification and renewal history and audit logs. Record sensitive actions with actor, target, timestamp and relevant before/after values.

Regular user: view only assigned categories and own deadlines; configure or renew their own end dates; view start dates, remaining days, status, calendar, history and notifications; choose own language and account settings. Cannot modify category definitions, assignment, reminder timing/periods, roles, protected start dates or other users' data. Enforce permissions in backend and database, not only UI.

## R04. Dynamic hierarchical categories
Two displayed levels: large main category/instance cards and smaller deadline-type cards. Database-driven templates and independent user instances. Admin may create, rename, move, reorder, archive/restore, delete safely, or assign to one, selected or all users. New definitions become available automatically; categories are not hardcoded into client logic. Seed examples are editable database records, not permanent code constants.

Initial examples:
- Car 1 / Car 2: carte grise (registration), assurance automobile (insurance), visite technique (inspection), vignette automobile (vehicle tax), permis de conduire (driving licence if desired), other documents.
- House 1 / House 2: Wi-Fi/internet, water, electricity, home insurance, rent and other bills.
- University: semester 1 and semester 2 tuition, registration, scholarship deadlines, other education obligations.
- Personal administrative documents: CIN, passport, driving licence, other documents.

Each car, house and user has independent deadline records. A licence normally belongs to a person; prefer a personal record or nonduplicating references to it if shown under cars. The owner may add more categories/instances later. Do not encode assumed Moroccan legal validity durations or billing intervals. No automatic renewal without a saved new end date. Preserve historical records during reorganization.

## R05. Deadline data and editing
Each deadline has stable ID, user, instance, type, start date, end date, revision/version, created/updated timestamps, last renewal, optional MAD amount and notes. Status and remaining calendar days are derived; avoid stale redundant values. Unconfigured deadlines show no dates and generate no reminders. End dates may be many years in the future; provide intuitive day/month/year picker and direct year navigation. Display DD/MM/YYYY where appropriate; localize labels. The end date is entered from the actual obligation, not an assumed duration.

## R06. Automatic start date (mandatory)
The user never manually enters the start date. On first successful save of an end date, the trusted backend sets start date to the current Africa/Casablanca calendar date. On each successful save of a *different* end date, set start date to that day's current date and increment the revision. Apply to regular user and admin edits. Preview is read-only; authoritative value comes from server. Reject a newly supplied end date earlier than the new automatic start date; same-day expiry is allowed. Existing unchanged expired dates can remain visible and unrelated notes can be edited. Do not reset start date on viewing, app launch, language change, notes/amount edits, unchanged end date or failed save. Archive the former start/end on a changed-date save. The start date means date registered/renewed in the app, not official document issuance. For offline edits, no success until server acceptance; if supported, the acceptance date is authoritative. Example: change 12/12/2029 to 12/12/2037 on 10/12/2029 → start 10/12/2029, end 12/12/2037.

## R07. Notifications and administrator rules
Use backend scheduling and native push notifications (FCM for Android and APNs integration for iOS when configured). Alerts should reach the native phone notification panel while the app is backgrounded/closed, subject to OS permissions, connectivity and platform behavior. Local notifications are optional; do not introduce them if they make cancellation or deduplication unreliable. No always-running app process required.

Admin-only rules: global default, main-category override, deadline-type override (most specific wins); reminder lead X nonnegative calendar days, local sending time, daily repetition (default true), overdue reminders (default false), supported priority. Proposed initial default X=3 and 10:00 Africa/Casablanca, editable by admin. Different types may use different times. When daily repetition is disabled, the proposed behavior is one reminder at the start of the eligible window (catch up on first eligible dispatch if configured later); confirm this policy in Phase 0. Define safe overdue limits if enabled. No user override of schedule.

Daily default: send one logical reminder per deadline per eligible local calendar day D−X through D inclusive; D is end date. Example D=12/12/2029, X=3, time=10:00: Dec 9 (3 days), 10 (2 days), 11 (tomorrow), 12 (today). None on Dec 8 or Dec 13 by default. Each notification includes app name, localized main/category name, deadline name, days remaining, end date and clear urgency. Tap opens matching authorized record. Show red urgent state in app and suitable OS importance/accent/sound/vibration where permitted; exact red color or exact delivery time cannot be guaranteed by Android/iOS. Distinguish send attempt, provider acceptance and confirmed device delivery. Handle multiple deadlines, token rotation, restart, permission changes, offline operation, rule changes and retry without duplicate logical reminders. See `notifications.md`.

## R08. Notification language (mandatory)
Exactly English (`en`), French (`fr`) and Arabic (`ar`). The recipient's saved application language determines the notification title, category names, body, pluralization, expiry/overdue text and supported action labels. Do not use the admin's, device's or default backend language instead. Read latest language and published translations at dispatch. Existing submitted/delivered notifications need not be retroactively changed; regenerate local pending notifications if used and synchronized. Language changes do not alter dates or times. Missing translations prevent publication; unexpected missing translations must be logged and handled without silently sending English to Arabic/French users. Examples: “Your vehicle insurance expires in 3 days.” / “Votre assurance automobile expire dans 3 jours.” / “ستنتهي صلاحية التأمين على سيارتك بعد 3 أيام.” See `translations.md`.

## R09. Renewal and obsolete notification cancellation
A changed end date must transactionally archive prior dates, set new dates, increment revision, invalidate prior pending jobs and create durable rescheduling intent or dynamically calculate the new eligibility. Do not schedule thousands of notifications years ahead. Immediately before dispatch revalidate account, assignment, deadline revision and rule. Reconcile local reminders on synchronization if used. Prevent stale future reminders from being newly generated after renewal; already submitted pushes may be non-retractable. Record this limitation. If save fails, keep prior active schedule and dates intact. Applies to both roles. Example: user renews on Dec 10 2029 before 10:00 to Dec 12 2037; no old reminders Dec 10–12; new reminders Dec 9–12 2037 with unchanged X/time. If renewal occurs after today's alert, it may already have appeared.

## R10. Quick renewal
Every configured document card has a Renew action. Flow: select item → choose new expiry → Save. Show previous start/end, read-only new start preview, new end picker, Save/Cancel and optional notes/amount. For unconfigured items show Set deadline. Pressing Renew, opening dialog or cancelling cannot disable reminders. Only successful changed-date save completes renewal. Show success only after acceptance; refresh dashboard/calendar/history. Saving an unchanged date is not a renewal.

## R11. Dashboard and visual status
Large expandable main-category cards with smaller document cards, localized names/icons, read-only start/end dates, remaining days, status, details and Renew/Set deadline. Show total, valid, upcoming, urgent, expired, unconfigured counts; urgent and expired prominently at top. Grey=no date, green=valid far from expiry, orange=approaching urgent window, red=within reminder period including today, dark red=expired. Orange threshold must be defined consistently (proposed lead X plus 7 days, UI-only; confirm in Phase 0). Do not rely on color alone; provide labels/icons. Accurate counts, empty/loading/error states.

## R12. Calendar
Dedicated real calendar, independent of home view. Daily, weekly, monthly and yearly overview/navigation, direct month/year selection, previous/next and Today. Show small localized event boxes inside the actual expiry/due day; overflow count expands to all events. Filter by main category, subcategory, status, urgent/expired/all. Tap opens authorized details. Show active deadlines, including still-active expired dates when navigating past dates; do not show every reminder by default. On edit/renewal, remove old active event and display new one; history remains separately. Calendar data must synchronize automatically.

## R13. Application language
Exactly English, French and Arabic initially. Each account selects language independently, stored in profile and restored after reopen or on another device. Immediate interface change without restart. Translate menus, forms, calendar, buttons, notifications, settings, errors, validation, statuses, authentication, history and admin screens. Arabic full RTL layout, direction-aware icons and appropriate fonts. Use localization resources and pluralization for static text.

## R14. Dynamic translations
Admin creation/edit of both hierarchy levels requires nonempty names in all three languages before publication. Store translations in DB. Example main: Car 1 / Voiture 1 / السيارة 1; type: Vehicle insurance / Assurance automobile / التأمين على السيارة. Admin fields include three names, parent, icon, order, assignment, active status, optional notification override. Translation changes propagate to dashboard, calendar and future notifications, without changing dates/history or releasing APK. If instance names are separate from template names they also need three translations.

## R15. Renewal history
Immutable to regular users; record user, deadline, old/new start/end, revision(s), actor, timestamp, optional amount/notes. Users view own records; admin views all. Retain history when a category is archived or renamed. Explicit account deletion and retention policy may override retention obligations (see security). No accidental cascading deletion.

## R16. Notification history
Record user/deadline, revision, language, title/body, scheduled local day/time or UTC timestamp, processing time and result. States include pending, submitted/provider accepted, confirmed delivered only if observable, failed, cancelled/invalidated, and uncertain submission where applicable. Users view own history, admin inspects failures. Do not misrepresent delivery receipts. Keep retention and sensitive data exposure minimal.

## R17. Admin dashboard
Overview: active/total users, categories, configured/urgent/expired deadlines, notification processing and failures. User management, category/instance management, translations, assignments, deadline management, rules, notification/renewal history, audit log, settings. All writes validated by backend, destructive actions confirmed. Audit account/permission/category/translation/deadline/rule changes. Reconcile affected reminder rules without duplicating already sent logical daily reminders.

## R18. Navigation
Regular user bottom navigation: Home, Calendar, Notifications, Renewal history, Profile/settings. Admin dedicated navigation: overview, users, categories/instances, translations, deadlines, rules, histories, audit, settings. Both interfaces work on mobile, accessible and responsive.

## R19. Database
Relational PostgreSQL schema, versioned migrations, stable IDs, PK/FK, uniqueness, indexes, validation constraints, protected server mutations, access policies. Entities include profiles, roles, category templates/types, translations, instances, assignments, deadlines, rules, jobs/dispatch ledger, history, device registrations and admin audit logs. Ensure user data isolation, independent instances, safe archive and explicit delete behavior. See `database.md`; final schema may improve proposed design without removing requirements.

## R20. Date and time
Use IANA Africa/Casablanca as business time zone including Moroccan seasonal/Ramadan transitions. Date-only values for start/end; UTC timestamps for events; calculate local calendar-day differences (not elapsed seconds/24h). Handle leap years, different month lengths and far-future dates. Today's deadline=0; expired status for negative difference. Trusted server clock authoritative. Test with injected clock.

## R21. Stack and budget
Proposed Flutter/Dart, Supabase Auth/Postgres/RLS/Realtime, server functions and Cron or reliable scheduler, FCM, optional native local notification integration, platform secure storage, Flutter localization, Git/GitHub. Android first, iOS-compatible architecture. Verify current SDK/docs/free-tier quotas at implementation. Target 0 MAD initially, not a guarantee; no paid services or billing without approval. Note hosting pause/quota, publication and iOS build limitations.

## R22. Scheduling architecture
Periodically identify due reminders based on local time and eligibility. Check active account, active assignment/type, revision, current effective rule, prior logical notification, current language and translations; create localized payload; send to eligible registered devices and record result. Use atomic job claims, leases/locking, unique keys, safe retry and concurrency handling. Define one logical reminder per user/deadline/local day (delivery may fan out to multiple devices). Do not send multiple times on same day solely because language/rule/revision changed. Revoke/disassociate tokens at logout/deactivation. See `notifications.md` for the proposed catch-up and failure policy; validate at Phase 0.

## R23. Offline and synchronization
Cache previously authorized data securely where practical, show stale/offline indicators. Prefer online-only writes in initial release; if offline edits supported, queue securely, show unsynced status, resolve conflicts, use server acceptance date and do not claim server reminder cancellation until committed. Clear private cache on logout. Reconcile on launch, resume and reconnection. Push delivery offline is not guaranteed. No assumption background realtime listeners always run.

## R24. UI and accessibility
Modern clean card UI, icons, light/dark modes, accessible contrast, status labels, responsive layouts, readable typography, intuitive date pickers, RTL, confirmations, loading/error/success states. Minimize steps; support users without technical knowledge. No nonfunctional buttons or simulated production features.

## R25. Security and privacy
Managed auth, strong hashes, secure session storage, TLS, server validation, row-level isolation, role checks, no user-editable privilege fields, least privilege, no exposed secrets, secure server-side config, audit, account deletion/retention, minimal personal data. Prefer MFA for administrators; protect admin operations and bootstrap. Verify IDOR, privilege escalation, injection, brute-force protection, revocation and token ownership. Never commit signing key/passwords/private credentials. See `security.md`.

## R26. Testing and acceptance
Unit, integration, security and physical-device/manual end-to-end tests. Verify auth persistence/revocation, cross-user isolation, roles, dynamic categories, translation/RTL, date/renewal cases, calendar, scheduling, rules, deduplication, cancellation, offline/restart and multi-device. The mandatory integration scenario uses a controllable clock: A Arabic, B French, both end 12/12/2029; X=3, 10:00; both receive localized Dec 9 alert; A changes end to 12/12/2037 on Dec 10 before 10:00. A start becomes Dec 10 2029, history and calendar update, no further newly generated 2029 alerts; B continues independently. B changes language to English after Dec 10 alert; Dec 11–12 alerts are English. A next window starts Dec 9 2037. See `tests.md`.

## R27. Development process
Phase 0 architecture/risks/requirements/ERD/role matrix/wireframes/algorithm/folder structure/roadmap/cost and manual setup assessment before coding. Implement incrementally, only requested phase. Run relevant tests, fix defects, record evidence and blockers, update progress and docs, make appropriate Git checkpoints. Never fabricate completion. See `roadmap.md` and `AGENTS.md`.

## R28. Documentation
Maintain AGENTS.md, requirements.md, architecture.md, roadmap.md, database.md, security.md, notifications.md, translations.md, tests.md, progress.md, deployment.md, README.md, new_commands.md and .env.example. Document changes, actual commands, setup, deployment, costs, limitations and verified results.

## R29. Final deliverables
Installable signed Android APK, complete downloadable source/ZIP, iOS-compatible source (not necessarily a built iOS app), real configured backend or explicit reproducible deployment instructions, migrations and access policies, all UI and admin functionality, calendar, notifications and histories, localized interface, tests/results, security report, first-admin setup and maintenance/update instructions. APK and backend must be tested in a real environment before claiming full release readiness.

## R30. Mandatory implementation rules
No hardcoded categories, translations of dynamic entities, rule timing or periods; no manual start date; no plaintext/reversible passwords or private credentials in app; no privilege bypass, cross-user effects, obsolete newly generated alerts, fake test results or fake deployment. Preserve prior functionality; no paid infrastructure without approval. Keep docs synchronized. Platform limitations must be disclosed.

## R31. Real-time administration synchronization
Centralized backend is authoritative. Admin creates/renames/reorders/moves/archives/removes categories, changes translations/icons/assignments/rules/deadlines/account status; authorized affected users see changes in near real time while online and open, without manual refresh, restart, logout or APK update. Closed app: backend rules apply immediately to future dispatch; refresh on reopen. Offline: sync on reconnect, display stale state honestly. Protect subscriptions and avoid leaked changes. Preserve dates/history when changing labels/order, and invalidate affected pending reminders on archive, rule/assignment/deadline changes. Admin changes must not affect unrelated users. Deactivation denies subsequent server access and future reminders; clear cache when device learns of revocation. Code-level/new native features generally require a new APK, unlike configuration.

## R32. APK delivery
AI agent is responsible for building/testing and compiling an installable signed release APK where environment and authorization permit. Provide actual file path/download or reproducible build steps and clearly report blockers if no build environment/signing access. Same APK for admin/user. Support private direct APK distribution; preserve signing identity securely for upgrades. Provide full source ZIP, migrations, deployment/admin instructions, test/security report and known limitations. Do not claim completion based only on generated code.

## R33. Backend ownership and manual setup
Owner retains control of GitHub, Supabase and Firebase resources, signing identity and recovery. Agent generates migrations, auth/RLS, functions, subscriptions, scheduler, FCM integration, secure secret config and tests; deploys only with authorized access. User handles account creation/authorization, secure secret entry, first admin bootstrap, and physical-device checks as needed. Provide exact console/menu/action and purpose for manual steps, using up-to-date documentation. Never request private keys/passwords in chat. No invented credentials or simulated backend; application operates independently of AI platform. No paid plans without approval.
