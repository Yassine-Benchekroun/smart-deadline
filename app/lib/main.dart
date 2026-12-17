import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin_data.dart';
import 'app/smart_deadline_app.dart';
import 'auth/auth_repository.dart';
import 'auth/backend_config.dart';
import 'auth/secure_session_store.dart';
import 'catalog/admin/catalog_admin_data.dart';
import 'catalog/admin/catalog_admin_forms.dart';
import 'catalog/catalog_repository.dart';
import 'catalog/catalog_screen.dart';
import 'deadlines/deadline_dashboard.dart';
import 'deadlines/deadline_repository.dart';
import 'notifications/notification_repository.dart';
import 'notifications/push_registration.dart';
import 'sync/live_updates.dart';
import 'tasks/task_repository.dart';
import 'update/app_update.dart';
import 'voice/voice_api.dart';
import 'voice/voice_recorder.dart';
import 'voice/voice_task_page.dart';
import 'whats_new/whats_new.dart';

/// The public GitHub repository whose Releases hold new APKs. Builds can
/// point elsewhere with `--dart-define=UPDATE_REPOSITORY=owner/name`, or turn
/// the update button off with an empty value.
const _updateRepository = String.fromEnvironment(
  'UPDATE_REPOSITORY',
  defaultValue: 'Yassine-Benchekroun/smart-deadline',
);

AppUpdater? _appUpdater() {
  // The real operating system, so widget tests on a computer skip it.
  if (!Platform.isAndroid) return null;
  if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(_updateRepository)) return null;
  return AppUpdater(
    source: GitHubReleaseSource(_updateRepository),
    platform: AndroidUpdatePlatform(),
    seen: const SecureSeenReleaseStore(),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final updater = _appUpdater();
  final config = BackendConfig.fromEnvironment();
  if (config == null) {
    runApp(SmartDeadlineApp(updater: updater));
    return;
  }

  try {
    // Firebase starts while Supabase restores the session, so the first
    // screen waits for the slower of the two instead of both in a row.
    final firebase = _startFirebase();
    final storage = SecureSessionStore(config.url);
    final supabase = await Supabase.initialize(
      url: config.url.origin,
      publishableKey: config.publishableKey,
      authOptions: FlutterAuthClientOptions(
        localStorage: storage,
        pkceAsyncStorage: storage,
        authFlowType: AuthFlowType.pkce,
        detectSessionInUri: false,
      ),
      debug: false,
    );
    final deadlines = DeadlineRepository(supabase.client);
    final notifications = NotificationRepository(supabase.client);
    final push = _pushRegistrar(config.url, notifications, await firebase);
    runApp(
      SmartDeadlineApp(
        updater: updater,
        liveUpdates: SupabaseLiveUpdates(supabase.client),
        adminData: SupabaseAdminData(supabase.client),
        ruleEditor: (_) =>
            GlobalRulePage(data: CatalogAdminData(supabase.client)),
        repository: SupabaseAuthRepository(
          supabase.client,
          storage,
          beforeSignOut: push?.signOut,
        ),
        catalogBuilder: (context, identity, close) => CatalogScreen(
          client: supabase.client,
          identity: identity,
          onClose: close,
        ),
        dashboardBuilder: (context, identity, {profile, owner, onClose}) =>
            DeadlineDashboard(
              key: ValueKey(
                '${identity.userId}:${owner?.id ?? identity.userId}',
              ),
              repository: deadlines,
              profile: profile,
              ownerId: owner?.id,
              ownerLabel: owner?.name ?? owner?.email,
              onClose: onClose,
              canEdit: owner == null || owner.status == AccountStatus.active,
              loadNotifications: notifications.loadPage,
              push: owner == null ? push : null,
              whatsNew: owner == null
                  ? SupabaseWhatsNew(supabase.client)
                  : null,
              copies: owner == null && identity.role == AccountRole.user
                  ? CatalogRepository(supabase.client)
                  : null,
              voice: owner == null
                  ? VoiceTasks(
                      api: SupabaseVoiceApi(supabase.client),
                      tasks: SupabaseTaskStore(supabase.client),
                      recorder: DeviceVoiceRecorder.new,
                      items: deadlines.loadDashboard,
                    )
                  : null,
            ),
      ),
    );
  } catch (_) {
    runApp(SmartDeadlineApp(startupFailed: true, updater: updater));
  }
}

/// Push is optional: without Firebase settings the app still works and shows
/// notification history, but this device receives no phone reminders.
Future<FirebasePushPlatform?> _startFirebase() async {
  // Push notifications come through Firebase Cloud Messaging, which only
  // runs on phones. The Windows build skips it and works without push.
  if (!Platform.isAndroid && !Platform.isIOS) return null;
  final firebase = FirebaseConfig.fromEnvironment();
  if (firebase == null) return null;
  try {
    return await FirebasePushPlatform.initialize(firebase);
  } catch (_) {
    return null;
  }
}

PushRegistrar? _pushRegistrar(
  Uri project,
  NotificationRepository notifications,
  FirebasePushPlatform? platform,
) {
  if (platform == null) return null;
  return PushRegistrar(
    platform: platform,
    store: SecureInstallationStore(project),
    api: RepositoryInstallationApi(notifications),
  );
}
