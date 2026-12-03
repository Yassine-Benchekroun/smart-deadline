# Codex prompts and workflow

These are ordinary natural-language prompts, not automatically installed slash commands. If a slash command is not recognized by the interface, send its full instruction as text.

## First message — Phase 0

Read AGENTS.md, requirements.md, roadmap.md, progress.md and the supporting Markdown files in this project. Execute Phase 0 only. Review and refine the proposed architecture, ERD, permissions, notification algorithm, UI wireframes, folder structure, security risks, costs and manual setup requirements. Preserve all R01–R33 requirements. Verify current official technical documentation where relevant. Inspect the environment without installing paid services or modifying remote projects. Update the relevant files and progress.md. Do not write application code or begin Phase 1. Keep the final response concise: decisions, files changed, blockers, required owner actions and next phase. Minimize unnecessary context and repeated output, without compromising security or quality.

## Implement a phase

Read AGENTS.md and progress.md. Implement Phase N only according to roadmap.md and relevant requirements. Run the relevant tests, record actual results and update progress.md. Do not begin the next phase.

## /next

Send `/next` to execute the next incomplete Smart Deadline development phase. The instructions below can also be sent as a standalone prompt.

### Before implementation

1. Read `AGENTS.md`, `roadmap.md` and `progress.md`. Verify the project state, working tree, recent commits and recorded test evidence.
2. Identify the earliest incomplete phase. Resume a partially completed phase at its remaining work or exit gates. Verify the preceding phase was completed and validated before moving forward. If every phase is complete, report that and stop.
3. Read only the relevant sections of `requirements.md` and supporting documents. Identify dependencies and blockers, and preserve all current functional and security requirements.

### Implementation and validation

1. Implement the selected phase directly in the project. Reuse working code and components, keep the architecture modular, and preserve compatibility with completed features. Respect authentication, authorization and credential protections. Obtain explicit owner approval for paid services and follow the project's rules for remote changes.
2. Limit searches and edits to the phase. Avoid repeated repository reviews, unnecessary commands and full source dumps. Use targeted testing and run broader checks where the phase requires them.
3. Run the relevant functional tests, compilation checks, security checks and compatibility checks. Fix identified issues within scope. Record the actual commands and results. Mark checks that could not run and the affected behavior as unverified, with the reason.
4. If an account, credential or permission blocks the work, specify the exact owner action through the approved setup channel. Keep credentials out of chat and continue independent work within the same phase.

### Progress and stopping condition

Update `progress.md` with the phase number and name, completed work, created or modified files, implemented features, commands and actual test results, remaining tasks, bugs, blockers, required owner actions and the next incomplete phase. Update other documentation when needed and create a Git checkpoint if Git is configured and available.

Stop after this one phase. If an essential exit gate remains open, save the work and report what is still incomplete. Give a concise report of the phase, completion status, implemented features, changed files, test results, bugs or blockers, required manual actions and recommended next phase.

## Resume in a new session

Read AGENTS.md and progress.md. Inspect existing work and the requested phase in roadmap.md. Recover state without repeating completed work. Report blockers, then execute only the current requested task.

## /review

Review the requested scope against the requirements and existing implementation. Report concrete gaps, bugs and evidence; do not rewrite verified code unnecessarily. Update progress.md.

## /test or /test phase N

Run the complete available suite (or relevant tests for phase N). Report exact commands, results, skipped cases and blockers. Do not invent passing results. Update tests.md and progress.md.

## /security

Review the requested scope for auth, RLS, secret exposure, privilege escalation, data leakage and notification token security. Run targeted security tests. Fix verified vulnerabilities within the authorized scope; request approval before destructive remote actions. Update security.md and progress.md.

## /progress

Read progress.md and verify against the current working tree and available test evidence. Give a concise summary of completed, partial and remaining phases. Do not start implementation.

## /notifications

Review the notification engine against R07–R09, R20, R22 and notifications.md. Verify schedule, locale, revisions, cancellation, retries and deduplication using a controllable clock. Update actual results.

## /translate

Verify static and dynamic translation coverage, pluralization, Arabic RTL, and recipient-specific notification language. Test changes without affecting dates or notification times. Report missing strings and update relevant files.

## Generate APK — Phase 11 only

After checking release gates, verify authorization for deployment, run final required tests, build a signed Android release APK using protected signing credentials and verify installation. Supply the actual APK file or accessible artifact location, SHA-256 hash, complete source archive excluding secrets, deployment instructions, test/security reports and limitations. If the environment cannot build or deploy, give exact reproducible steps and state what has not been verified. Do not fabricate artifacts.
