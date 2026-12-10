# Relational design and permissions

The Phase 2 migrations implement the application schema in `app_private` and expose a dedicated `api` schema with row-level security and named mutations. Use stable UUIDs, `date` for business dates and `timestamptz` for events.

| Entity | Keys and invariants |
|---|---|
| Managed Auth user, profiles, user_roles | One profile and one role per Auth ID. Role is exactly `admin` or `user`. Profile lifecycle is pending, active, deactivated or deleting. Locale is `en`, `fr` or `ar`. A pending profile may await first language selection. |
| category_templates, deadline_types | Two displayed levels. Each type has one main template. Keep stable IDs, icon, order and publication/archive state. |
| template_translations, type_translations, instance_translations | Unique parent and language pairs with trimmed nonblank names. Publish all three names atomically. An instance either inherits all template names or has a complete custom set. |
| category_assignments, category_instances | One stable assignment per user and template. Instances belong to the same user and template as their assignment. Enforce those relationships with composite foreign keys. Multiple instances per assignment are independent. |
| deadlines | One stable row per instance and type, with a composite constraint for matching owner and template. The date pair is both null at revision 0, or both present with end ≥ start. Use finite, interoperable dates through year 9999. Store date revision, separate write version, optional decimal MAD amount and notes, and creation/update/renewal instants. |
| notification_rules | Mandatory global row and at most one applicable rule per template or type. Scope FKs and checks enforce that each row has exactly the matching scope key. Each override is a full rule. Store nonnegative lead, local minute, repeat mode, optional bounded overdue days, supported priority and version. |
| renewal_history | Owner, stable deadline ID, old/new date pair and revisions, actor, accepted time, optional details snapshot. Unique per deadline and new revision. Immutable through application roles. |
| reminder_ledger | One logical ID per (user, deadline, Casablanca local day); tracks validated revision, rule, scheduled instant and state. Queue state lives here. Earlier revision attempts retain their own recorded state. |
| deadline_dispatch_state | Private compact marker per deadline's current revision for any accepted or uncertain handoff. Reset with a changed date. Retain for the life of that revision so one-shot mode survives history cleanup. |
| device_installations | Stable per-installation ID and proof digest, exclusive active user/session binding and generation, FCM token, permission flag and last seen. Token is unique and access is server-only. |
| device_deliveries, delivery_attempts | One delivery per logical reminder and installation. Append numbered attempts with binding generation, revision, localized content, times, outcome and provider response code/ID. Store lease owner, expiry and fence on the work record. |
| audit_logs | Actor, action, target, timestamp and safe changes. Append through trusted writes. Restrict access and redact sensitive material. |

```mermaid
erDiagram
  AUTH_USERS ||--|| PROFILES : identifies
  PROFILES ||--|| USER_ROLES : authorizes
  PROFILES ||--o{ CATEGORY_ASSIGNMENTS : receives
  CATEGORY_TEMPLATES ||--o{ CATEGORY_ASSIGNMENTS : assigned
  CATEGORY_TEMPLATES ||--o{ DEADLINE_TYPES : defines
  CATEGORY_TEMPLATES ||--o{ TEMPLATE_TRANSLATIONS : translated
  DEADLINE_TYPES ||--o{ TYPE_TRANSLATIONS : translated
  CATEGORY_ASSIGNMENTS ||--o{ CATEGORY_INSTANCES : enables
  CATEGORY_INSTANCES ||--o{ INSTANCE_TRANSLATIONS : named
  CATEGORY_INSTANCES ||--o{ DEADLINES : contains
  DEADLINE_TYPES ||--o{ DEADLINES : describes
  CATEGORY_TEMPLATES o|--o| NOTIFICATION_RULES : overrides
  DEADLINE_TYPES o|--o| NOTIFICATION_RULES : overrides
  DEADLINES ||--o{ RENEWAL_HISTORY : archives
  DEADLINES ||--o{ REMINDER_LEDGER : records
  DEADLINES ||--o| DEADLINE_DISPATCH_STATE : tracks
  REMINDER_LEDGER ||--o{ DEVICE_DELIVERIES : dispatches
  DEVICE_INSTALLATIONS ||--o{ DEVICE_DELIVERIES : receives
  DEVICE_DELIVERIES ||--o{ DELIVERY_ATTEMPTS : records
  PROFILES o|--o{ DEVICE_INSTALLATIONS : binds
  PROFILES o|--o{ AUDIT_LOGS : acts
```

## Writes and invariants

- **End date.** The typed mutation accepts deadline ID, expected date revision and new end date. Lock and authorize against current account, assignment and deadline state. If the currently stored end matches the request, return it unchanged, including after a lost acknowledgment. Otherwise reject stale revisions, sample trusted time after acquiring locks and validate the new end against that Casablanca date. Same-day expiry is valid. Archive the prior configured date pair, set the new pair, increment date and write versions, cancel unsent old-revision work and add admin audit plus affected-user refresh in the same commit. A failed transaction leaves the old schedule intact. Run the same date path for both roles. An independent details mutation checks the write version, edits only allowed details and leaves the date revision untouched.
- **Catalog and assignments.** All/selected materializes the explicit selection of existing eligible accounts at save time. Preview affected users and audit it. New accounts get explicit onboarding assignments. Adding a type to a published template exposes it to owners of authorized instances, with one unconfigured slot per instance and type. Revocation or archive hides current rows and blocks reminders, leaving historical data available to their owners. Restore can reuse the previous stable IDs under current permissions and rules. Seed a personal driving licence type once. Any car shortcut resolves the same user's personal record through current authorization.
- **Move and remove.** Moving a type between templates requires a preview and a destination instance for every existing source deadline. The destination must belong to the same user, with compatible assignment and unique slot. Reject incomplete mappings and collisions before applying changes. Lock both parents in stable order and repoint the type and affected deadline slots in one transaction, preserving IDs, dates and history. Defer only the consistency foreign keys that need to validate at the end of the move. Archive as the routine removal path. Explicit purge checks dependencies, audit and retention. Use restrictive foreign keys except for data deliberately covered by the purge.
- **Rules and translations.** Resolve type → main template → global, with the global row always present. Publish rules and translations atomically. Revalidate pending work against current state at dispatch, including fallback after override removal. Translation, display order or notes changes preserve dates. Bounds, claim and expiry states are defined in [notifications.md](notifications.md).
- **Queries.** Index active lookup and foreign-key paths used by RLS, the due end-date range, lease/retry eligibility and (owner, event time) histories. Use bounded pagination and assess actual query plans with representative data in Phase 2. Compute calendar days and status from expiry, server local date and effective rule.

## Access matrix

| Data/action | Regular user | Verified administrator | Backend |
|---|---|---|---|
| Profile and sessions | Read own safe fields; edit own locale/settings; manage own credentials | Read/manage permitted account fields | Server-only Auth admin and audited lifecycle operations |
| Roles and status | Read own role and status | Govern role/status with MFA and last-admin protection | Check current protected records |
| Catalog, translations, instances, assignments | Read assigned and active rows | Read and manage through named mutations | Read current eligibility |
| Deadlines | Read own active assignments; use own end-date and allowed details mutations | Read permitted active/archived records and use controlled mutations | Read eligible snapshots and cancel stale work |
| Rules | Read safe effective values for own deadlines | Read and manage all scopes | Resolve current rule |
| Renewal and notification history | Read own sanitized history, including prior authorized records | Read safe history and failure diagnostics | Append renewal records; record state and attempts |
| Installations and work tables | Register/revoke own installation via API; read safe status only | Read limited diagnostic metadata | Bind/revoke installation; claim and process scoped work |
| Audit | No access | Read safe audit entries | Append trusted events |

Use explicit grants and RLS with no anonymous application data access. Expose a dedicated API schema with safe projections and narrowly named mutation wrappers. Internal tables and privileged helpers live in unexposed schemas. Prefer invoker views with RLS-protected underlying reads and the minimum column grants. Revoke default function execution from `PUBLIC`, grant only intended roles, and require explicit actor and ownership validation in privileged implementations. The worker has a separate restricted Postgres role with access only to required operations. See [security.md](security.md). [Supabase API exposure](https://supabase.com/docs/guides/api/securing-your-api) · [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)

## Phase 2 database interface

- `api.set_deadline_end_date` accepts an ID, expected date revision and new end date. `api.update_deadline_details` accepts an independent write version. `api.set_language` updates the current profile. The SQL-only calendar test clock has no application execution grant.
- Catalog mutations publish all names together, materialize eligible deadline slots, and allow previewing assignments and moves. A move maps each old instance to a distinct destination instance for the same owner and preserves each deadline ID. Permanent removal is limited to unused archived structure and untouched slots. Archive retains configured data and history.
- `api.effective_deadline_rule` exposes the resolved settings for a deadline the caller may read. `api.notification_history` exposes logical reminders and `api.notification_attempts` exposes their protected delivery outcomes.
- Catalog writes take the exclusive `smartdeadline.catalog` transaction advisory lock. Deadline writes take the shared lock before actor and deadline rows. Lifecycle and dispatch integrations that modify eligibility or hand off reminders should preserve the same order. The private `profile_changes` counter records a refresh signal in the mutation transaction for later Realtime integration.
- The regular catalog reads `api.catalog_snapshot()` through the existing row policies. The function returns the active assigned instances in display order with their three-name maps, icons, and published types keyed by independent deadline slots. Explicit assignments for deactivated accounts receive missing slots when catalog definitions are published. The live account check controls access to those slots.
- `api.dashboard_snapshot()` adds the server’s Casablanca date, next midnight in UTC, saved dates, revisions, details and effective lead days. A regular user reads their own records. A verified administrator supplies the selected account ID. The existing date and details mutations continue to use separate revision checks.
- The test fixtures run inside the disposable local stack. In a hosted development project, set **Exposed schemas** to `api` in the Data API settings after the migrations create it. Confirm managed Auth grants and runtime roles there before production use. [Supabase custom schemas](https://supabase.com/docs/guides/api/using-custom-schemas)
