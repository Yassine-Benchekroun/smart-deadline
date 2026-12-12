import 'package:flutter/material.dart';

import '../../sync/live_updates.dart';
import 'catalog_admin_text.dart';

Future<bool> openCatalogForm(BuildContext context, Widget page) async =>
    await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => page)) ??
    false;

Future<bool> confirmCatalogChange(
  BuildContext context, {
  required CatalogText action,
  required String message,
  Widget? details,
}) async =>
    await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (dialogContext) => AlertDialog(
        title: Text(action.of(dialogContext)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(message), ?details],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(CatalogText.cancel.of(dialogContext)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(CatalogText.confirm.of(dialogContext)),
          ),
        ],
      ),
    ) ??
    false;

class CatalogPageData<T extends Object> extends StatefulWidget {
  const CatalogPageData({
    super.key,
    required this.title,
    required this.load,
    required this.body,
    this.onBack,
    this.refreshable = true,
  });

  final String title;
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, VoidCallback) body;
  final VoidCallback? onBack;
  final bool refreshable;

  @override
  State<CatalogPageData<T>> createState() => _CatalogPageDataState<T>();
}

class _CatalogPageDataState<T extends Object> extends State<CatalogPageData<T>>
    with LiveRefreshListener {
  late Future<T> _data = widget.load();
  T? _shown;
  var _silent = false;

  // A live change reloads quietly: the current page stays visible until the
  // new data arrives, so an open list does not flash a spinner.
  @override
  void onLiveRefresh() {
    final pending = widget.load();
    setState(() {
      _silent = true;
      _data = pending;
    });
  }

  void _reload() {
    final pending = widget.load();
    setState(() {
      _silent = false;
      _data = pending;
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: widget.onBack == null
          ? null
          : BackButton(onPressed: widget.onBack),
      title: Text(widget.title),
      actions: [
        if (widget.refreshable)
          IconButton(
            onPressed: _reload,
            tooltip: CatalogText.refresh.of(context),
            icon: const Icon(Icons.refresh),
          ),
      ],
    ),
    body: FutureBuilder<T>(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          final shown = _shown;
          if (_silent && shown != null) {
            return widget.body(context, shown, _reload);
          }
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CatalogActionError(error: snapshot.error!),
                  TextButton(
                    onPressed: _reload,
                    child: Text(CatalogText.retry.of(context)),
                  ),
                ],
              ),
            ),
          );
        }
        final data = _shown = snapshot.data as T;
        return widget.body(context, data, _reload);
      },
    ),
  );
}

class CatalogActionError extends StatelessWidget {
  const CatalogActionError({super.key, required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      catalogOperationError(context, error),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}

int? localizedInteger(String? value) {
  final number = (value ?? '').trim().replaceAllMapped(RegExp('[٠-٩۰-۹−]'), (
    match,
  ) {
    final code = match[0]!.codeUnitAt(0);
    if (code == 0x2212) return '-';
    return (code - (code < 0x06f0 ? 0x0660 : 0x06f0)).toString();
  });
  if (!RegExp(r'^-?[0-9]+$').hasMatch(number)) return null;
  final result = int.tryParse(number);
  return result != null && result >= -2147483648 && result <= 2147483647
      ? result
      : null;
}
