import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_haptics.dart';
import '../../design/press_highlight.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import 'remote_controller.dart';
import 'remote_mini_player.dart' show pcCover;

Color _outputInk(EchoColors colors, RemotePlayback? now) =>
    colors.tintInk(now == null ? 264 : pcCover(now).hue);

class _OutputIcon extends StatelessWidget {
  const _OutputIcon(this.ink);

  final Color ink;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [ink.withValues(alpha: .19), ink.withValues(alpha: .07)],
      ),
    ),
    child: Icon(Icons.speaker_group_rounded, size: 23, color: ink),
  );
}

class _BetaNotice extends StatelessWidget {
  const _BetaNotice(this.ink);

  final Color ink;

  @override
  Widget build(BuildContext context) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 7,
    runSpacing: 3,
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: ink.withValues(alpha: .11),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          'Beta',
          style: TextStyle(
            fontSize: 11,
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
      ),
      Text(
        context.l10n.pcOutputUntested,
        style: TextStyle(
          fontSize: 12,
          height: 1.4,
          color: EchoColors.of(context).fg2,
        ),
      ),
    ],
  );
}

class PcOutputRow extends StatelessWidget {
  const PcOutputRow({
    super.key,
    required this.remote,
    required this.session,
    required this.now,
  });

  final RemoteController remote;
  final CompanionSession session;
  final RemotePlayback? now;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = _outputInk(c, now);
    final l10n = context.l10n;
    return PressHighlight(
      onTap: remote.busy
          ? null
          : () => showEchoSheet<void>(
              context,
              builder: (_) => _OutputSheet(remote, session),
            ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        child: Row(
          children: [
            SizedBox.square(dimension: 38, child: _OutputIcon(ink)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 9,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        l10n.pcDspOutput,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                      _BetaNotice(ink),
                    ],
                  ),
                  if (_outputLabel(l10n, now) case final label?) ...[
                    const SizedBox(height: 3),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: c.fg2),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Icon(Icons.chevron_right_rounded, size: 22, color: c.fg3),
          ],
        ),
      ),
    );
  }
}

String? _outputLabel(AppLocalizations l10n, RemotePlayback? now) {
  final name = now?.outputDeviceName?.trim();
  final route = switch (now?.outputSelectionId) {
    'automatic' => l10n.pcOutputAuto,
    'default' => l10n.pcOutputDefault,
    _ => null,
  };
  if (name == null || name.isEmpty) return route;
  return route == null ? name : '$route · $name';
}

IconData _deviceIcon(String name) {
  final value = name.toLowerCase();
  if (value.contains('headphone') ||
      value.contains('headset') ||
      value.contains('耳机') ||
      value.contains('耳機') ||
      value.contains('ヘッド')) {
    return Icons.headphones_rounded;
  }
  if (value.contains('bluetooth') ||
      value.contains('蓝牙') ||
      value.contains('藍牙')) {
    return Icons.bluetooth_audio_rounded;
  }
  if (value.contains('usb') || value.contains('dac')) return Icons.usb_rounded;
  if (value.contains('hdmi')) return Icons.monitor_rounded;
  return Icons.speaker_outlined;
}

class _OutputSheet extends StatefulWidget {
  const _OutputSheet(this.remote, this.session);

  final RemoteController remote;
  final CompanionSession session;

  @override
  State<_OutputSheet> createState() => _OutputSheetState();
}

class _OutputSheetState extends State<_OutputSheet> {
  late final _sessionKey = widget.remote.sessionKey;
  String? _lastTarget;
  LinkOutputList? _outputs;
  String? _error;
  String? _pending;
  Completer<void>? _request;

  bool get _online =>
      widget.remote.sessionKey == _sessionKey &&
      identical(widget.remote.companion, widget.session) &&
      widget.remote.connectedDevice?.canControlOutput == true;

  @override
  void initState() {
    super.initState();
    _lastTarget = widget.remote.connectedPlayback?.outputTarget;
    widget.remote.addListener(_sync);
    _read();
  }

  void _sync() {
    if (!_online) {
      _cancel();
      setState(() {
        _outputs = null;
        _error = null;
        _lastTarget = null;
      });
      return;
    }
    final target = widget.remote.connectedPlayback?.outputTarget;
    if (target == _lastTarget &&
        (_outputs != null || _error != null || _request != null)) {
      return;
    }
    _lastTarget = target;
    if (_pending == null && (_outputs == null || _outputs?.target != target)) {
      _read();
    }
  }

  void _cancel() {
    _request?.complete();
    _request = null;
    _pending = null;
  }

  @override
  void dispose() {
    widget.remote.removeListener(_sync);
    _cancel();
    super.dispose();
  }

  Future<void> _read() => _requestOutput();

  Future<void> _requestOutput({String? id}) async {
    if (!_online || _pending != null) return;
    _cancel();
    final request = Completer<void>();
    setState(() {
      _request = request;
      _pending = id;
      _error = null;
      if (id == null) _outputs = null;
    });
    try {
      if (id == null) {
        final result = await widget.session.outputs.read(abort: request.future);
        if (_request != request || !_online) return;
        setState(() => _outputs = result);
      } else {
        await widget.session.outputs.select(
          _outputs!.target,
          id,
          abort: request.future,
        );
        if (_request != request || !_online) return;
        // The reverse animation keeps this sheet mounted during the status
        // refresh. Stop listening before it triggers another device probe.
        widget.remote.removeListener(_sync);
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
        widget.remote.refresh();
      }
    } catch (error) {
      if (_request != request || !_online) return;
      setState(() {
        _outputs = null;
        _error = error is LinkException ? error.code ?? 'failed' : 'failed';
      });
      if (id != null || error is LinkException && error.authorizationRejected) {
        widget.remote.refresh();
      }
    } finally {
      if (_request == request) setState(_cancel);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final c = EchoColors.of(context);
    final ink = _outputInk(c, widget.remote.connectedPlayback);
    final device = widget.remote.connectedDevice;
    final outputs = _outputs;
    final disabled = !_online || _request != null;
    final note = [
      if (device != null) device.name,
      if (device != null && device.playbackZones.length > 1)
        device.activeZone == 1 ? l10n.linkZoneOne : l10n.linkZoneTwo,
    ].join(' · ');

    Widget option(String id, String label, IconData icon, {String? detail}) {
      final selected = outputs?.selectedId == id;
      return ListTile(
        key: ValueKey('pc-output-$id'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        selectedTileColor: ink.withValues(alpha: c.isDark ? .14 : .085),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        horizontalTitleGap: 12,
        minLeadingWidth: 34,
        leading: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: selected
                ? ink.withValues(alpha: .13)
                : c.fg.withValues(alpha: .055),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Icon(icon, color: selected ? ink : c.fg2, size: 20),
        ),
        title: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? ink : c.fg,
          ),
        ),
        subtitle: detail == null
            ? null
            : Text(detail, style: TextStyle(color: c.fg2, fontSize: 13)),
        selected: selected,
        trailing: _pending == id
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : selected
            ? Icon(Icons.check_circle_rounded, size: 21, color: ink)
            : null,
        onTap: disabled || selected
            ? null
            : () {
                EchoHaptics.selectionClick(context);
                _requestOutput(id: id);
              },
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: SheetFrame(
        leading: _OutputIcon(ink),
        title: l10n.pcDspOutput,
        note: _online ? note : l10n.remoteConnectionInterrupted,
        action: IconButton(
          style: IconButton.styleFrom(
            backgroundColor: c.fg.withValues(alpha: .055),
            foregroundColor: c.fg2,
            iconSize: 21,
          ),
          tooltip: l10n.reload,
          onPressed: disabled ? null : _read,
          icon: const Icon(Icons.refresh_rounded),
        ),
        children: [
          if (_online && _error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: Text(switch (_error) {
                'output_external' => l10n.pcOutputExternal,
                'output_changed' || 'output_missing' => l10n.pcOutputChanged,
                _ => l10n.pcOutputUnavailable,
              }),
            )
          else if (_online && outputs == null)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_online && outputs != null)
            Flexible(
              child: Material(
                type: MaterialType.transparency,
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                  children: [
                    option(
                      'automatic',
                      l10n.pcOutputAuto,
                      Icons.auto_awesome_outlined,
                    ),
                    option(
                      'default',
                      l10n.pcOutputDefault,
                      Icons.computer_rounded,
                      detail: outputs.devices
                          .where((d) => d.isDefault && d.mode == null)
                          .firstOrNull
                          ?.name,
                    ),
                    if (outputs.devices.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
                        child: Text(
                          l10n.outputDevice,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.fg2,
                          ),
                        ),
                      ),
                    for (final device in outputs.devices)
                      option(
                        device.id,
                        device.name,
                        _deviceIcon(device.name),
                        detail: switch (device.mode) {
                          'exclusive' => l10n.exclusiveShort,
                          'directsound' => 'DirectSound',
                          'waveout' => 'WaveOut',
                          final mode => mode?.toUpperCase(),
                        },
                      ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
            child: Center(child: _BetaNotice(ink)),
          ),
        ],
      ),
    );
  }
}
