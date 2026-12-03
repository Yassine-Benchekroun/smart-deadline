# AGENTS.md — Codex development instructions

## Mission
Build Smart Deadline, a real Android-first Flutter application for Moroccan household, vehicle, personal and university deadlines. Deliver a tested installable APK, complete source and an independently operating backend owned by the project owner. Do not substitute a mock or a web prototype.

## Read order and scope
1. Read this file and `progress.md` at the beginning of every task.
2. Read the current phase in `roadmap.md`, the relevant sections of `requirements.md` and, when needed, `architecture.md`, `database.md`, `security.md`, `notifications.md`, `translations.md` and `tests.md`.
3. Inspect the existing working tree, recent commits and relevant implementation before changing it. Do not overwrite unrelated user changes.
4. Implement only the explicitly requested phase or task. Stop at its exit criteria or a real blocker; do not automatically start the next phase.

## `/next` workflow

When the user sends `/next`, follow the [full development workflow](new_commands.md#next) for one phase.

1. Read this file, `roadmap.md` and `progress.md`. Check the working tree, recent commits and recorded verification. Select the earliest incomplete phase, including a partially completed phase with an open exit gate. Verify the preceding phase's completion and identify dependencies before implementing. If every phase is complete, report that and stop.
2. Work on the selected phase only. Read relevant requirements and supporting documents, reuse existing work, and preserve the product contract and security rules. Continue independent work within the phase when a dependency is blocked.
3. Run the relevant compilation, functional, regression and security checks. Fix problems within scope. Record exact results and mark checks that could not run as unverified, with their reasons.
4. Update `progress.md`, update affected documentation when needed, and record a Git checkpoint when Git is configured and available. Report the phase, status, features, changed files, tests, blockers, owner actions and recommended next phase. Stop after this phase, even if the next phase is ready.

## Non-negotiable product rules
- Exactly two app roles: administrator and regular user. Server-side authorization and user data isolation are mandatory.
- Categories, instances, assignments, three-language category names and notification rules are database-driven. No APK rebuild for ordinary administrator configuration changes.
- Regular users enter only a new end date to configure or renew a deadline. The trusted backend sets the start date to the current Africa/Casablanca calendar date on a successful changed-date save. Unchanged dates and unrelated edits must not reset it.
- Notify daily from D−X through D, at administrator-configured local time; overdue reminders are off by default. X and time are not user-editable.
- Generate each notification in the recipient's latest saved language (English, French or Arabic), using the latest published category translations. Arabic requires RTL UI and correct grammar.
- Invalidate old deadline revisions and pending reminders when renewal succeeds. Keep history and prevent cross-user effects and duplicate logical reminders. Already submitted/delivered pushes may not be retractable.
- Use Supabase Auth, PostgreSQL/RLS, Realtime, a backend scheduler and FCM as the proposed stack. Verify current official documentation before implementation. If a change is needed, document trade-offs and request approval for material departures.
- Target 0 MAD initial infrastructure where practical. No paid plans, billing activation, destructive remote actions or production deployments without explicit owner approval. Never invent credentials, deployments, APK files or test results.

## Security and engineering rules
- Use managed auth; never store plaintext or reversible passwords. Store session tokens in platform secure storage; never save the original password for auto-login.
- Client configuration may contain only publishable/client values; service-role keys, FCM server credentials, database passwords and signing secrets must remain in protected environments, never in the app, repo, logs or chat.
- Use explicit authorization checks, least privilege, database constraints, RLS on exposed tables, secure transactional mutations, versioned migrations and dependency lockfiles.
- Build feature modules with clear boundaries between UI, domain logic and data access. Prefer small, testable changes over sweeping rewrites. No fake success states or fake production data.
- Use a controllable clock for date and notification tests. Test negative authorization and renewal cases, not only happy paths.
- Before deploying remote changes, confirm the intended project/environment. Use development/test resources first. Never silently alter existing production data.

## Usage-efficient workflow
- Edit files directly; do not paste whole source files or repeat the specification in chat. Read only relevant sections after the initial architecture review.
- Use targeted search, targeted tests and incremental changes. Run full regression suites at major integration checkpoints and release; do not skip necessary verification just to save usage.
- Reuse existing implementation and Git checkpoints. Do not repeatedly regenerate completed documentation or perform a full repo audit for minor changes.
- Ask one concise question only for a genuinely blocking dependency; continue independent work when safe. Report any unresolved blocker precisely.

## End of each task
Update `progress.md` with actual changes, tests (command and result), blockers, decisions and next step. Update other affected documentation. Record meaningful Git commits when appropriate and possible; never claim a commit or test that was not performed. Keep the response brief:
- Completed work and files changed
- Tests executed and actual results
- Blockers, limitations and owner actions
- Suggested next phase (do not execute it)

`requirements.md` is the product contract; this file controls agent workflow. If any documents conflict, do not silently choose a behavior: record the conflict in `progress.md` and resolve it with the owner before implementing the affected behavior.
