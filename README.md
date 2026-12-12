# Smart Deadline

Smart Deadline is an Android-first Flutter project for household, vehicle, personal and university deadlines in Morocco. It will provide remotely managed categories, secure accounts, automatic renewal dates, a calendar and localized phone reminders.

## Project status

The repository contains the Flutter launch shell, the local Supabase configuration and a GitHub Actions workflow. Check [progress.md](progress.md) for Phase 1 results. Feature implementation and hosted deployment are later phases.

The online backend will use hosted Supabase. GitHub Pages is a later option for a static project page or approved APK download links. See the [deployment plan](deployment.md).

## Tech stack

Flutter (Dart) · Supabase (PostgreSQL, TypeScript functions) · GitHub Actions

## Local development

Use Flutter 3.47.4 with Dart 3.13.3 and the Android SDK Platform 36, Build-Tools 36.0.0, NDK 28.2.13676358 and CMake 3.22.1. Use a compatible JDK such as Android Studio's bundled JDK 25. From the project root in PowerShell:

```powershell
Set-Location app
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --debug --no-pub
```

Run `flutter run` from `app` with an Android emulator or authorized device. Android debug and profile use `ma.smartdeadline.app.dev`. The local release ID is `ma.smartdeadline.app`, pending owner confirmation before Firebase registration and release signing.

For an authorized development project over HTTPS, pass its publishable client settings from `app/`.

```powershell
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

To receive phone reminders, also pass the development Firebase app's client identifiers. These are client values, not secrets, but keep them out of Git.

```powershell
flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_PUBLISHABLE_KEY=... --dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_APP_ID=... --dart-define=FIREBASE_SENDER_ID=... --dart-define=FIREBASE_PROJECT_ID=...
```

The [authentication setup](deployment.md#phase-3-authentication-setup) covers invitation and recovery templates, the first administrator, and SMTP.

For local Supabase, install Node 24 and start Docker Desktop. On Windows, set **Settings → Resources → Network → Port binding behavior → Localhost only** before starting Supabase. Docker Desktop can publish to all interfaces despite a bridge's loopback setting. From the project root, create the bridge once and then run the pinned CLI.

```powershell
npm ci --ignore-scripts
$env:SUPABASE_TELEMETRY_DISABLED = '1'
$env:SUPABASE_NO_UPDATE_NOTIFIER = '1'
npx --no-install supabase config validate
docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 smart-deadline-local-loopback
npx --no-install supabase start --network-id smart-deadline-local-loopback
```

On Windows, verify the listeners with `Get-NetTCPConnection -State Listen -LocalPort 54321,54322,54323,54324`. Stop this project with `npx --no-install supabase stop` if any of its ports listen beyond loopback. Keep local credentials and the CLI startup output private. [Flutter Android setup](https://docs.flutter.dev/platform-integration/android/setup) · [Supabase local development](https://supabase.com/docs/guides/local-development) · [Docker Desktop port binding](https://docs.docker.com/desktop/features/networking/)

### Isolated backend checks

For container-internal checks, start a disposable `node:24.20.0-bookworm-slim` container as the `node` user on a dedicated bridge. Use zero published ports and no host mounts. Copy `package.json`, `package-lock.json`, and `supabase/config.jsonc` into a writable directory inside the container. Run `npm ci --ignore-scripts` and use the pinned CLI's native Linux runtime with `SUPABASE_EXPERIMENTAL_STACK=1`. Run queries and API checks inside the container and remove it and its bridge afterward. [Verified commands and results](progress.md#phase-1-runtime-verification-completed-on-2026-12-03) · [Supabase native runtime](https://supabase.com/docs/guides/local-development/docker-and-native-runtimes)

## Where to start

- [Requirements](requirements.md) and [development instructions](AGENTS.md) define scope and working rules.
- [Architecture](architecture.md), [data model and permissions](database.md) and [security](security.md) describe implementation boundaries and safeguards.
- [Notifications](notifications.md), [localization](translations.md) and [tests](tests.md) give behavior, edge cases and acceptance criteria.
- [Roadmap](roadmap.md) and [Codex prompts](new_commands.md) support work one requested phase at a time.
- [Owner setup and release plan](deployment.md) lists accounts, manual actions and cost checks. Keep credentials and private signing material out of the repo and chat.
