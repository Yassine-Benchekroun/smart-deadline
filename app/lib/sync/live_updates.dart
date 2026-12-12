import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Connection state of the private refresh channel.
enum LiveState { idle, connecting, live, interrupted }

/// Tells open screens to refetch. Signals carry no data: every screen reloads
/// through the API, so the server decides what is still visible.
abstract class RefreshSource {
  Stream<void> get refreshes;
  ValueListenable<LiveState> get state;

  /// Follows the private topic of [userId], or stops when it is null.
  void watch(String? userId);
}

/// Turns channel events into coalesced refresh requests.
///
/// A burst of signals (one write can touch several tables) becomes one
/// refresh. A rejoin after an interruption also refreshes, because signals
/// sent while disconnected are lost. While the channel is interrupted a
/// bounded fallback refresh keeps open screens current.
class LiveSignal {
  LiveSignal({
    this.coalesce = const Duration(milliseconds: 300),
    this.fallback = const Duration(seconds: 60),
  });

  final Duration coalesce;
  final Duration fallback;
  final _refreshes = StreamController<void>.broadcast();
  final state = ValueNotifier(LiveState.idle);
  Timer? _pending;
  Timer? _fallbackTimer;
  var _wasInterrupted = false;

  Stream<void> get refreshes => _refreshes.stream;

  void connecting() {
    state.value = LiveState.connecting;
  }

  void subscribed() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    final missed = _wasInterrupted;
    _wasInterrupted = false;
    state.value = LiveState.live;
    if (missed) signal();
  }

  void interrupted() {
    if (state.value == LiveState.idle) return;
    _wasInterrupted = true;
    state.value = LiveState.interrupted;
    _fallbackTimer ??= Timer.periodic(fallback, (_) => signal());
  }

  void signal() {
    _pending ??= Timer(coalesce, () {
      _pending = null;
      if (!_refreshes.isClosed) _refreshes.add(null);
    });
  }

  void stop() {
    _pending?.cancel();
    _pending = null;
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
    _wasInterrupted = false;
    state.value = LiveState.idle;
  }

  void dispose() {
    stop();
    unawaited(_refreshes.close());
    state.dispose();
  }
}

/// Private Supabase Realtime topic `user:<id>`, authorized by RLS on
/// `realtime.messages`.
class SupabaseLiveUpdates implements RefreshSource {
  SupabaseLiveUpdates(this._client, {LiveSignal? signal})
    : _signal = signal ?? LiveSignal();

  final SupabaseClient _client;
  final LiveSignal _signal;
  RealtimeChannel? _channel;
  String? _userId;

  @override
  Stream<void> get refreshes => _signal.refreshes;

  @override
  ValueListenable<LiveState> get state => _signal.state;

  @override
  void watch(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    final previous = _channel;
    _channel = null;
    _signal.stop();
    if (previous != null) unawaited(_client.removeChannel(previous));
    if (userId == null) return;

    _signal.connecting();
    final channel = _client.channel(
      'user:$userId',
      opts: const RealtimeChannelConfig(private: true),
    );
    _channel = channel;
    channel
        .onBroadcast(
          event: 'refresh',
          callback: (_) {
            if (_channel == channel) _signal.signal();
          },
        )
        .subscribe((status, _) {
          if (_channel != channel) return;
          switch (status) {
            case RealtimeSubscribeStatus.subscribed:
              _signal.subscribed();
            case RealtimeSubscribeStatus.channelError:
            case RealtimeSubscribeStatus.timedOut:
            case RealtimeSubscribeStatus.closed:
              _signal.interrupted();
          }
        });
  }
}

/// Makes the refresh source available to the screens of a signed-in account.
class LiveRefresh extends InheritedWidget {
  const LiveRefresh({super.key, required this.source, required super.child});

  final RefreshSource source;

  static RefreshSource? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LiveRefresh>()?.source;

  @override
  bool updateShouldNotify(LiveRefresh oldWidget) => source != oldWidget.source;
}

/// Calls [onRefresh] for every coalesced refresh while the widget is mounted.
mixin LiveRefreshListener<T extends StatefulWidget> on State<T> {
  StreamSubscription<void>? _liveSubscription;
  RefreshSource? _liveSource;

  void onLiveRefresh();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final source = LiveRefresh.maybeOf(context);
    if (source == _liveSource) return;
    unawaited(_liveSubscription?.cancel());
    _liveSource = source;
    _liveSubscription = source?.refreshes.listen((_) {
      if (mounted) onLiveRefresh();
    });
  }

  @override
  void dispose() {
    unawaited(_liveSubscription?.cancel());
    super.dispose();
  }
}
