import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../../design/echo_dialog.dart';

class ListeningHostPage extends StatefulWidget {
  const ListeningHostPage({super.key});

  @override
  State<ListeningHostPage> createState() => _ListeningHostPageState();
}

class _ListeningHostPageState extends State<ListeningHostPage> {
  static const _host = ListeningHost();
  late final _states = _host.states;
  final _name = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on PlatformException catch (error) {
      if (mounted) showEchoToast(context, _message(context.l10n, error.code));
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.listenHostFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showQr(String invite) {
    final qr = QrImage(
      QrCode.fromData(data: invite, errorCorrectLevel: QrErrorCorrectLevel.M),
    );
    showEchoDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.listenHostQr),
        content: AspectRatio(
          aspectRatio: 1,
          child: CustomPaint(painter: _InvitePainter(qr)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.dismiss),
          ),
        ],
      ),
    );
  }

  String _message(AppLocalizations l, String code) => switch (code) {
    'listenHostUsb' => l.listenHostSystemAudio,
    'listenHostNetwork' => l.wifiReceiveNoLan,
    'listenHostOpus' => l.listenHostEncoder,
    _ => l.listenHostFailed,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.listenHostOpen)),
      body: StreamBuilder(
        stream: _states,
        builder: (context, snapshot) {
          final status = snapshot.data;
          final active = status?['active'] == true;
          final invite = status?['invite'] as String?;
          final reason = status?['error'] as String?;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(l.listenHostHelp),
              const SizedBox(height: 16),
              if (reason != null || snapshot.hasError)
                Text(_message(l, reason ?? 'listenHostFailed')),
              if (!active) ...[
                TextField(
                  controller: _name,
                  maxLength: 48,
                  decoration: InputDecoration(labelText: l.listenHostName),
                ),
                FilledButton(
                  onPressed: _busy || status == null
                      ? null
                      : () => _run(() => _host.start(_name.text)),
                  child: Text(l.listenHostStart),
                ),
              ] else ...[
                Text(l.listenHostCount(status?['count'] as int? ?? 1)),
                if (invite != null)
                  OutlinedButton.icon(
                    onPressed: () => _showQr(invite),
                    icon: const Icon(Icons.qr_code_rounded),
                    label: Text(l.listenHostQr),
                  ),
                if (invite != null)
                  FilledButton.icon(
                    icon: const Icon(Icons.content_copy_rounded),
                    onPressed: () => _run(
                      () => Clipboard.setData(ClipboardData(text: invite)),
                    ),
                    label: Text(l.listenHostCopy),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => _run(_host.stop),
                  child: Text(l.listenHostStop),
                ),
              ],
              BusyBar(busy: _busy),
            ],
          );
        },
      ),
    );
  }
}

class _InvitePainter extends CustomPainter {
  const _InvitePainter(this.image);
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final side = size.shortestSide;
    final step = side / (image.moduleCount + 8);
    final offset = 4 * step;
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (image.isDark(row, column)) {
          canvas.drawRect(
            Rect.fromLTRB(
              (offset + column * step).roundToDouble(),
              (offset + row * step).roundToDouble(),
              (offset + (column + 1) * step).roundToDouble(),
              (offset + (row + 1) * step).roundToDouble(),
            ),
            ink,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_InvitePainter oldDelegate) => oldDelegate.image != image;
}
