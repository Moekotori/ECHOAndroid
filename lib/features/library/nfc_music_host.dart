import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';

class NfcMusicHost extends StatefulWidget {
  const NfcMusicHost({
    super.key,
    required this.navigator,
    required this.child,
    this.service,
  });

  final GlobalKey<NavigatorState> navigator;
  final NfcMusic? service;
  final Widget child;

  static NfcMusic? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_NfcAvailability>()?.service;

  static Future<void> write(
    BuildContext context,
    String kind,
    String id,
    String label,
  ) async {
    final service = context
        .getInheritedWidgetOfExactType<_NfcAvailability>()
        ?.service;
    if (service == null) return;
    try {
      await service.prepare(kind, id, label);
    } on Exception {
      if (context.mounted) showEchoToast(context, context.l10n.nfcUnavailable);
    }
  }

  @override
  State<NfcMusicHost> createState() => _NfcMusicHostState();
}

class _NfcAvailability extends InheritedWidget {
  const _NfcAvailability({required this.service, required super.child});
  final NfcMusic? service;

  @override
  bool updateShouldNotify(_NfcAvailability oldWidget) =>
      oldWidget.service != service;
}

class _NfcMusicHostState extends State<NfcMusicHost> {
  final _state = ValueNotifier<Map<Object?, Object?>?>(null);
  StreamSubscription<Map<Object?, Object?>?>? _subscription;
  DialogRoute<void>? _dialog;
  NfcMusic? _service;

  @override
  void initState() {
    super.initState();
    if (widget.service case final service?) unawaited(_listen(service));
  }

  Future<void> _listen(NfcMusic service) async {
    try {
      if (!await service.supported() || !mounted) return;
      setState(() => _service = service);
      _subscription = service.states.listen((state) {
        if (!mounted) return;
        _state.value = state;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateRoute(service);
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }, onError: (Object _) {});
    } on Exception {
      // Older Android builds can run without NFC support.
    }
  }

  void _updateRoute(NfcMusic service) {
    final navigator = widget.navigator.currentState;
    final context = widget.navigator.currentContext;
    if (navigator == null || context == null) return;
    if (_state.value == null) {
      final existing = _dialog;
      _dialog = null;
      if (existing != null && existing.isActive) {
        navigator.removeRoute(existing);
      }
      return;
    }
    if (_dialog != null) return;
    final route = _dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ValueListenableBuilder(
        valueListenable: _state,
        builder: (context, value, _) => value == null
            ? const SizedBox.shrink()
            : _NfcDialog(service: service, data: value),
      ),
    );
    unawaited(
      navigator.push(route).then((_) async {
        if (!mounted || !identical(_dialog, route)) return;
        _dialog = null;
        if (_state.value != null) {
          try {
            await service.action('dismiss');
          } on Exception {
            /* The engine may be shutting down. */
          }
        }
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _NfcAvailability(service: _service, child: widget.child);
}

class _NfcDialog extends StatelessWidget {
  const _NfcDialog({required this.service, required this.data});
  final NfcMusic service;
  final Map<Object?, Object?> data;

  Future<void> _run(
    BuildContext context,
    String name, [
    Map<String, Object?>? args,
  ]) async {
    try {
      await service.action(name, args);
    } on Exception {
      if (context.mounted) showEchoToast(context, context.l10n.nfcUnavailable);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final phase = data['phase'];
    final label = data['label'] as String? ?? '';
    final choosing = phase == 'Choosing';
    final busy = phase == 'Working' || data['loading'] == true;
    final hint = switch (phase) {
      'Waiting' => l.nfcWaiting,
      'Working' => l.nfcWorking,
      'Overwrite' => l.nfcOverwriteHint,
      'Verify' => l.nfcVerify,
      'Success' => l.nfcSaved,
      'Missing' => l.nfcMissing,
      'Bound' => l.nfcBound,
      'Disabled' => l.nfcDisabled,
      'LaunchBlocked' => l.nfcLaunchBlocked,
      'Unsupported' => l.nfcUnavailable,
      'Error' => switch (data['problem']) {
        'ReadOnly' => l.nfcReadOnly,
        'TooSmall' => l.nfcTooSmall,
        'Changed' => l.nfcChanged,
        'Storage' => l.nfcStorage,
        'Empty' => l.nfcMissing,
        _ => l.nfcReadFailed,
      },
      _ => '',
    };
    final choices = (data['choices'] as List? ?? const []).cast<Map>();
    TextButton action(String text, String method) =>
        TextButton(onPressed: () => _run(context, method), child: Text(text));
    return AlertDialog(
      title: Text(l.nfcMusic),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label.isNotEmpty)
            Text(label, style: Theme.of(context).textTheme.titleSmall),
          if (hint.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(hint)),
          if (choosing) ...[
            TextField(
              decoration: InputDecoration(labelText: l.searchLibrary),
              maxLength: 100,
              onChanged: (query) => _run(context, 'query', {'query': query}),
            ),
            for (final row in choices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  row['album'] == true
                      ? Icons.album_outlined
                      : Icons.queue_music_rounded,
                ),
                title: Text(row['label'] as String),
                onTap: () => _run(context, 'bind', {'id': row['id']}),
              ),
          ],
          BusyBar(busy: busy),
        ],
      ),
      actions: [
        action(l.dismiss, 'dismiss'),
        if (phase == 'Overwrite') action(l.nfcOverwrite, 'approve'),
        if (phase == 'Missing') action(l.nfcBind, 'choose'),
        if (phase == 'Bound') action(l.play, 'play'),
        if (phase == 'Disabled' || phase == 'LaunchBlocked')
          action(l.settings, 'settings'),
        if (phase == 'Error') action(l.retry, 'retry'),
      ],
    );
  }
}
