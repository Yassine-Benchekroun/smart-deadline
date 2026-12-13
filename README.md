# Smart Deadline

Smart Deadline is an Android app that keeps track of the deadlines that matter in everyday life in Morocco: car insurance and technical inspection, household bills and contracts, ID and passport renewals, university dates and more. It works out the next renewal date for you, shows everything on a calendar and a dashboard, and reminds you on your phone before a deadline is missed.

The app is available in **English, French and Arabic** (with right-to-left layout).

## Features

- **Invite-only accounts.** Nobody can sign up on their own. An administrator sends an invitation, and the person joins with an invitation code, chooses a password and completes a short onboarding.
- **Administrator area with two-step sign-in.** Administrators must use TOTP multi-factor authentication (an authenticator app such as Google Authenticator). They manage accounts, deadline categories, default reminder rules and can see an overview and an activity log.
- **Deadlines calendar and dashboard.** A dashboard groups deadlines into overdue, due soon and later. A month calendar shows every due date. Each deadline keeps its history of renewals, and renewing one fills in the next date automatically.
- **Phone reminders.** Push notifications (Firebase Cloud Messaging) are planned on the server and sent ahead of each deadline according to reminder rules. A notification history is kept in the app.
- **Live updates.** Changes made on one phone or by an administrator appear on the other devices right away, with an offline banner when the connection drops.
- **In-app updates.** A round update button lights up when a newer version is published on GitHub Releases. One tap downloads and installs it.
- **Switch account.** Several accounts can be signed in on the same phone and you can switch between them from the settings, without typing the password again. No password is ever stored.
- **Encrypted notes.** Personal notes on deadlines and renewals are encrypted at rest in the database with AES-256. The key is held in Supabase Vault.
- **Security by default.** Row-level security on every table, sessions kept in the phone's secure storage, and an automatic secret scan on every push to this repository.

## Tech stack

| Part | Technology |
| --- | --- |
| Mobile app | Flutter (Dart), Material 3 |
| Backend | Supabase: PostgreSQL with row-level security, Auth, Realtime, Vault, Cron |
| Server functions | Supabase Edge Functions (TypeScript) |
| Notifications | Firebase Cloud Messaging |
| CI | GitHub Actions (tests, analysis, Gitleaks secret scan) |
| App updates | GitHub Releases |

## Project structure

```
app/                Flutter application (lib/, test/, android/)
supabase/
  migrations/       Database schema, permissions and server logic
  functions/        Edge Functions: notification worker, account admin
  templates/        Invitation and password-recovery emails
  tests/            Backend test suites
tool/               publish-update script for new app releases
.github/workflows/  Continuous integration and secret scan
*.md                Requirements, architecture, security and deployment notes
```

## Getting started

### Requirements

- Flutter 3.47.4 or newer (Dart 3.13.3) — see `.flutter-version`
- Android SDK (Platform 36) and a JDK, for example the one bundled with Android Studio
- A Supabase project (the free plan is enough)
- Optionally, a Firebase project for push notifications
- Node 24 and Docker Desktop, only if you want to run Supabase locally

### 1. Set up the backend

Create a Supabase project, then apply the database migrations and deploy the two Edge Functions from the project root:

```bash
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase db push
npx supabase functions deploy notification-worker
npx supabase functions deploy account-admin
```

Server keys (service role key, Firebase service account, worker secret) are set as **Supabase secrets**, never in the code. The full step-by-step guide, including the first administrator, email templates and the reminder schedule, is in [deployment.md](deployment.md).

### 2. Run the app

From the `app` folder, pass your project's public client settings:

```bash
cd app
flutter pub get
flutter run \
  --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

For push notifications, also add `FIREBASE_API_KEY`, `FIREBASE_APP_ID`, `FIREBASE_SENDER_ID` and `FIREBASE_PROJECT_ID` as `--dart-define` values. These are public client identifiers, but keep them out of Git anyway.

### 3. Build an APK

```bash
cd app
flutter build apk --release \
  --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=...
```

The APK is written to `app/build/app/outputs/flutter-apk/app-release.apk`.

### 4. Publish an update to phones

On Windows, double-click `tool\publish-update.bat`. It raises the version number, builds the APK and publishes it as a GitHub Release. Phones that already have the app will see the update button light up. Always build on the same computer, because Android only accepts an update signed with the same key.

## Running the checks

```bash
cd app
flutter analyze
flutter test
```

Backend test commands and expected results are described in [tests.md](tests.md).

## Documentation

- [Requirements](requirements.md) — what the app must do
- [Architecture](architecture.md) — how the app and backend fit together
- [Database and permissions](database.md)
- [Security](security.md) — access rules, encryption and secret handling
- [Notifications](notifications.md) — reminder planning and delivery
- [Translations](translations.md)
- [Deployment](deployment.md) — owner setup and release steps
- [Progress](progress.md) — what is done and what is verified

## Security

Do not commit passwords, keys, `.env` files, keystores or service-account files. They are ignored by Git and every push is scanned automatically. If you find a security problem, please contact the repository owner privately instead of opening a public issue.
