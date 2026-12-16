import 'package:echo_platform/echo_platform.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/share_card.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'history_format.dart';

class MonthlyRecapDialog extends StatefulWidget {
  const MonthlyRecapDialog({super.key, required this.source});

  final DeviceListeningHistory source;

  @override
  State<MonthlyRecapDialog> createState() => _MonthlyRecapDialogState();
}

class _MonthlyRecapDialogState extends State<MonthlyRecapDialog> {
  int _month = 0;
  late var _recap = widget.source.monthlyRecap(_month);
  bool _sharing = false;

  Future<void> _share(String heading, List<String> stats, String? top) async {
    setState(() => _sharing = true);
    try {
      await shareEchoCard(
        context,
        heading: heading,
        body: stats.join('\n'),
        footer: top,
      );
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return FutureBuilder(
      future: _recap,
      builder: (context, snapshot) {
        final recap = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        final month = recap == null
            ? null
            : DateFormat.yMMM(l.intlLocale).format(recap.start);
        final stats = recap == null
            ? <String>[]
            : [
                historyDuration(l, recap.listenedMs),
                historyPlays(l, recap.plays),
                l.historyTracksStat(recap.tracks),
                l.historyArtistsStat(recap.artists),
              ];
        final title = recap?.topTitle;
        final artist = recap?.topArtist;
        final top = title == null
            ? null
            : l.monthlyRecapTop(
                artist == null || artist.isEmpty ? title : '$title · $artist',
              );
        return AlertDialog(
          title: Text(l.monthlyRecap),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButton<int>(
                value: _month,
                isExpanded: true,
                items: [
                  DropdownMenuItem(
                    value: 0,
                    child: Text(l.monthlyRecapThisMonth),
                  ),
                  DropdownMenuItem(
                    value: 1,
                    child: Text(l.monthlyRecapLastMonth),
                  ),
                ],
                onChanged: _sharing
                    ? null
                    : (value) {
                        if (value == null || value == _month) return;
                        setState(() {
                          _month = value;
                          _recap = widget.source.monthlyRecap(value);
                        });
                      },
              ),
              const SizedBox(height: 12),
              // 读取、失败、空月与统计之间淡入淡出，对话框高度跟着过渡。
              Swap(
                resize: true,
                alignment: AlignmentDirectional.topStart,
                child: snapshot.connectionState == ConnectionState.waiting
                    ? const LinearProgressIndicator(key: ValueKey('loading'))
                    : snapshot.hasError
                    ? Text(l.libraryActionFailed, key: const ValueKey('error'))
                    : recap?.plays == 0
                    ? Text(l.monthlyRecapEmpty, key: const ValueKey('empty'))
                    : Column(
                        key: ValueKey(('stats', _month)),
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (month != null) Text(month),
                          for (final value in stats) Text(value),
                          if (top != null) ...[
                            const SizedBox(height: 12),
                            Text(top),
                          ],
                        ],
                      ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.close),
            ),
            TextButton(
              onPressed:
                  _sharing || recap == null || recap.plays == 0 || month == null
                  ? null
                  : () => _share('ECHO · $month', stats, top),
              child: Text(l.monthlyRecapShare),
            ),
          ],
        );
      },
    );
  }
}
