import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/smart_deadline_app.dart';
import 'auth/auth_repository.dart';
import 'auth/backend_config.dart';
import 'auth/secure_session_store.dart';
import 'catalog/catalog_screen.dart';
import 'deadlines/deadline_dashboard.dart';
import 'deadlines/deadline_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = BackendConfig.fromEnvironment();
  if (config == null) {
    runApp(const SmartDeadlineApp());
    return;
  }

  try {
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
    runApp(
      SmartDeadlineApp(
        repository: SupabaseAuthRepository(supabase.client, storage),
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
            ),
      ),
    );
  } catch (_) {
    runApp(const SmartDeadlineApp(startupFailed: true));
  }
}
