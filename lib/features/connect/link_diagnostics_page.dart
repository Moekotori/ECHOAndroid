import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../settings/settings_rows.dart' show SettingRowBody;
import '../settings/settings_scaffold.dart';
import 'remote_controller.dart';

class LinkDiagnosticsPage extends StatefulWidget {
  const LinkDiagnosticsPage({
    super.key,
    required this.session,
    required this.remote,
  });
  final CompanionSession session;
  final RemoteController remote;

  @override
  State<LinkDiagnosticsPage> createState() => _LinkDiagnosticsPageState();
}

enum _Step { discovery, access, library, audio }

enum _Result {
  waiting,
  running,
  ok,
  unavailable,
  denied,
  empty,
  noRange,
  failed,
}

class _LinkDiagnosticsPageState extends State<LinkDiagnosticsPage> {
  final _results = <_Step, _Result>{};
  Completer<void>? _cancel;
  bool _running = false;

  bool _current(Completer<void> cancel) =>
      mounted &&
      !cancel.isCompleted &&
      identical(widget.remote.companion, widget.session);

  @override
  void dispose() {
    _cancel?.complete();
    super.dispose();
  }

  Future<void> _test() async {
    if (_running) return;
    final cancel = _cancel = Completer<void>();
    final session = widget.session;
    setState(() {
      _results.clear();
      _running = true;
      _results[_Step.discovery] = _Result.running;
    });
    final discovery = _discover(session, cancel);
    try {
      if (!await _step(_Step.access, cancel, () async {
        final device = await session.connect();
        if (device.canControlPlayback) {
          await session.read();
        } else {
          await session.catalog.device();
        }
        return _Result.ok;
      })) {
        return;
      }
      LinkCatalogEntry? track;
      if (!await _step(_Step.library, cancel, () async {
        final songs = await session.catalog.browse();
        track = songs.entries
            .where((row) => row.kind == 'track' && row.canPlay)
            .firstOrNull;
        return track == null ? _Result.empty : _Result.ok;
      })) {
        return;
      }
      if (track == null) {
        if (_current(cancel)) {
          setState(() => _results[_Step.audio] = _Result.unavailable);
        }
        return;
      }
      await _step(_Step.audio, cancel, () async {
        final stream = widget.session.currentDevice?.canControlPlayback == true
            ? await session.catalog.phoneStream(
                track!.id,
                sourceRange: true,
                acceptDsd: LocalPlayback.supportsDsd,
                acceptTta: LocalPlayback.supportsTta,
              )
            : await session.catalog.stream(
                track!.id,
                sourceRange: true,
                acceptDsd: LocalPlayback.supportsDsd,
              );
        if (!_current(cancel)) return _Result.unavailable;
        await session.catalog.probeStream(stream, abort: cancel.future);
        return _Result.ok;
      });
    } finally {
      await discovery;
      if (_current(cancel)) setState(() => _running = false);
    }
  }

  Future<void> _discover(
    CompanionSession session,
    Completer<void> cancel,
  ) async {
    var result = _Result.unavailable;
    if (EchoLinkPlatform.supported) {
      StreamSubscription<List<DiscoveredLinkDevice>>? probe;
      Timer? timer;
      final found = Completer<bool>();
      void finish(bool value) {
        if (!found.isCompleted) found.complete(value);
      }

      try {
        probe = EchoLinkPlatform.devices.listen(
          (rows) {
            if (rows.any(
              (row) =>
                  row.origin == session.target.origin ||
                  session.currentDevice?.id == row.id,
            )) {
              finish(true);
            }
          },
          onError: (Object _) => finish(false),
          onDone: () => finish(false),
        );
        timer = Timer(const Duration(seconds: 3), () => finish(false));
        result =
            await Future.any([found.future, cancel.future.then((_) => false)])
            ? _Result.ok
            : _Result.unavailable;
      } finally {
        timer?.cancel();
        await probe?.cancel();
      }
    }
    if (_current(cancel)) setState(() => _results[_Step.discovery] = result);
  }

  Future<bool> _step(
    _Step step,
    Completer<void> cancel,
    Future<_Result> Function() check,
  ) async {
    if (!_current(cancel)) return false;
    setState(() => _results[step] = _Result.running);
    _Result result;
    try {
      result = await check();
    } on LinkException catch (error) {
      result = error.authorizationRejected
          ? _Result.denied
          : error.code == 'mobileRangeUnsupported'
          ? _Result.noRange
          : _Result.failed;
    } on Exception {
      result = _Result.failed;
    }
    if (!_current(cancel)) return false;
    setState(() => _results[step] = result);
    return result == _Result.ok || result == _Result.empty;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final steps = {
      _Step.discovery: l.linkTestDiscovery,
      _Step.access: l.linkTestAccess,
      _Step.library: l.linkTestLibrary,
      _Step.audio: l.linkTestAudio,
    };
    return LargeTitleScaffold(
      title: l.linkDiagnostics,
      onBack: () => Navigator.maybePop(context),
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            children: [
              for (final entry in steps.entries)
                SettingRowBody(
                  label: entry.value,
                  sub: switch (_results[entry.key] ?? _Result.waiting) {
                    _Result.waiting => l.linkTestWaiting,
                    _Result.running => l.linkTestRunning,
                    _Result.ok => l.linkTestPassed,
                    _Result.unavailable when entry.key == _Step.discovery =>
                      l.linkTestNotAdvertised,
                    _Result.unavailable => l.linkTestWaiting,
                    _Result.denied => l.linkTestAuthorizeAgain,
                    _Result.empty => l.linkTestNoSongs,
                    _Result.noRange => l.linkTestRangeFailed,
                    _Result.failed =>
                      entry.key == _Step.access
                          ? l.linkTestReachFailed
                          : l.linkTestOperationFailed,
                  },
                ),
              FilledButton(
                onPressed:
                    _running ||
                        !identical(widget.remote.companion, widget.session)
                    ? null
                    : _test,
                child: Text(l.linkTestConnection),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
