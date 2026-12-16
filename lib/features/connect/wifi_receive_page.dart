import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/glass.dart';
import '../../design/toast.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import '../settings/settings_rows.dart' show SettingRowBody;
import '../settings/settings_scaffold.dart';

class WifiReceivePage extends StatefulWidget {
  const WifiReceivePage({super.key, required this.transfer});

  final WifiTransfer transfer;

  @override
  State<WifiReceivePage> createState() => _WifiReceivePageState();
}

class _WifiReceivePageState extends State<WifiReceivePage> {
  late final _states = widget.transfer.states;

  Future<void> _run(Future<void> Function() operation) async {
    try {
      await operation();
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.wifiReceiveFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return StreamBuilder(
      stream: _states,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final phase = state?['phase'];
        final directory = state?['directory'] as String?;
        final address = state?['address'] as String?;
        final pairing = state?['pairingCode'] as String?;
        final receiving = state?['receiving'] as String?;
        final results = (state?['results'] as List?)?.cast<Map>() ?? const [];
        final running = phase == 'running';
        final starting = phase == 'starting';
        return LargeTitleScaffold(
          title: l.wifiReceiveTitle,
          onBack: () => Navigator.of(context).maybePop(),
          slivers: [
            SliverToBoxAdapter(
              child: GlassCard(
                radius: 20,
                margin: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingRowBody(
                      label: l.wifiReceiveFolder,
                      sub: directory ?? l.wifiReceiveSelectFolder,
                      trailing: TextButton(
                        onPressed: state == null
                            ? null
                            : () => _run(widget.transfer.choose),
                        child: Text(l.choose),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 8,
                      ),
                      child: Wrap(
                        spacing: 8,
                        children: [
                          if (running || starting)
                            TextButton(
                              onPressed: () => _run(widget.transfer.stop),
                              child: Text(l.wifiReceiveStop),
                            )
                          else
                            FilledButton.tonal(
                              onPressed: directory == null
                                  ? null
                                  : () => _run(widget.transfer.start),
                              child: Text(l.wifiReceiveStart),
                            ),
                          if (directory != null &&
                              (state?['completed'] as int? ?? 0) > 0)
                            TextButton(
                              onPressed: () => _run(widget.transfer.scan),
                              child: Text(l.wifiReceiveScan),
                            ),
                        ],
                      ),
                    ),
                    BusyBar(busy: starting),
                    if (address != null && pairing != null) ...[
                      SettingRowBody(
                        label: l.wifiReceiveAddress,
                        sub: address,
                        trailing: IconButton(
                          tooltip: l.wifiReceiveCopy,
                          icon: const Icon(Icons.content_copy_rounded),
                          onPressed: () => _run(
                            () =>
                                Clipboard.setData(ClipboardData(text: address)),
                          ),
                        ),
                      ),
                      SettingRowBody(label: l.wifiReceiveCode, sub: pairing),
                      SettingRowBody(label: l.wifiReceiveInstructions),
                    ],
                    if (phase == 'expired')
                      SettingRowBody(label: l.wifiReceiveExpired),
                    if (receiving != null)
                      SettingRowBody(label: l.wifiReceiveInProgress(receiving)),
                    if (snapshot.hasError || state?['error'] != null)
                      SettingRowBody(
                        label: state?['error'] == 'no_lan'
                            ? l.wifiReceiveNoLan
                            : l.wifiReceiveFailed,
                      ),
                    for (final row in results)
                      SettingRowBody(
                        label: row['name'] as String,
                        sub: row['success'] == true
                            ? l.wifiReceiveSaved
                            : l.wifiReceiveFailed,
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
