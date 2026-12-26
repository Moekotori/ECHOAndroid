import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_tint.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';
import '../player/player_sheet.dart';
import 'radio_decor.dart';
import 'radio_deck.dart';
import 'tuner_dial.dart';

/// 我的电台：收藏在前，其余在后；左列是频率，网络台写 NET。点一行换台。
Future<void> showRadioStationList(
  BuildContext context, {
  required RadioDeck deck,
  required double hue,
  required ValueChanged<int> onPick,
}) => showPlayerSheet<void>(
  context,
  title: context.l10n.myStations,
  listenable: deck,
  subtitleBuilder: (sheet) =>
      sheet.l10n.radioStationCount(deck.channels.length),
  builder: (sheet) {
    final channels = deck.channels;
    final current = deck.current;
    return CoverTint(
      hue: hue,
      child: _StationList(
        channels: channels,
        current: current,
        onPick: (i) {
          // 从按下到松手之间，电台库可能刚加载完，原来的下标已经属于另一个台。
          if (!context.mounted ||
              ModalRoute.isCurrentOf(sheet) == false ||
              current != deck.current ||
              i >= deck.channels.length ||
              channels[i].id != deck.channels[i].id) {
            return;
          }
          Navigator.of(sheet).pop();
          onPick(i);
        },
      ),
    );
  },
);

/// 播出记录：这次收听里电台推送过的节目或歌名，按时间串成一条细线。
Future<void> showRadioOnAirLog(
  BuildContext context, {
  required String station,
  required List<OnAirEntry> entries,
}) => showPlayerSheet<void>(
  context,
  title: context.l10n.radioOnAirLog,
  subtitle: station,
  tall: true,
  builder: (_) => _OnAirLog(entries: entries),
);

class _StationList extends StatelessWidget {
  const _StationList({
    required this.channels,
    required this.current,
    required this.onPick,
  });
  final List<RadioChannel> channels;
  final int current;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l10n = context.l10n;
    final accent = c.tintInk(CoverTint.of(context));
    Widget row(int i) {
      final s = channels[i];
      final playing = i == current;
      return Pressable(
        key: ValueKey(s.id),
        onTap: () => onPick(i),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 11, 24, 11),
          child: Row(
            children: [
              SizedBox(
                width: 58,
                child: Text(
                  s.frequency ?? 'NET',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: playing ? accent : c.fg2,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: playing ? FontWeight.w600 : FontWeight.w500,
                        color: playing ? accent : c.fg,
                      ),
                    ),
                    if (s.genre.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        s.genre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.fg3),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (playing)
                RadioSignalBars(level: 4, color: accent, dim: accent),
            ],
          ),
        ),
      );
    }

    final favorites = [
      for (var i = 0; i < channels.length; i++)
        if (channels[i].favorite) i,
    ];
    final others = [
      for (var i = 0; i < channels.length; i++)
        if (!channels[i].favorite) i,
    ];
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (channels.length > 1)
          TunerDial(
            key: ObjectKey(channels),
            marks: [for (final channel in channels) channel.mark],
            index: current,
            accent: accent,
            onTuned: onPick,
          ),
        if (favorites.isNotEmpty) SheetLabel(l10n.favorite),
        for (final i in favorites) row(i),
        if (others.isNotEmpty && favorites.isNotEmpty)
          SheetLabel(l10n.radioOtherStations),
        for (final i in others) row(i),
      ],
    );
  }
}

class _OnAirLog extends StatelessWidget {
  const _OnAirLog({required this.entries});
  final List<OnAirEntry> entries;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final accent = c.tintInk(CoverTint.of(context));
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 20),
      children: [
        for (final (i, entry) in entries.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 52,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 13),
                      child: Text(
                        clockTime(entry.at),
                        style: TextStyle(
                          fontSize: 12,
                          color: i == 0 ? accent : c.fg3,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 22,
                    child: CustomPaint(
                      painter: _TimelinePainter(
                        dot: i == 0 ? accent : c.fg3,
                        line: c.hair,
                        first: i == 0,
                        last: i == entries.length - 1,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: i == 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: i == 0 ? c.fg : c.fg2,
                            ),
                          ),
                          if (i == 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                context.l10n.radioOnAirNow,
                                style: TextStyle(fontSize: 12, color: accent),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 时间轴：一根细线串起每条记录，正在播出的那一点用封面色。
class _TimelinePainter extends CustomPainter {
  const _TimelinePainter({
    required this.dot,
    required this.line,
    required this.first,
    required this.last,
  });
  final Color dot, line;
  final bool first, last;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    const y = 20.0;
    final stroke = Paint()
      ..color = line
      ..strokeWidth = 1;
    if (!first) canvas.drawLine(Offset(x, 0), Offset(x, y - 6), stroke);
    if (!last) {
      canvas.drawLine(Offset(x, y + 6), Offset(x, size.height), stroke);
    }
    canvas.drawCircle(Offset(x, y), first ? 3.5 : 2.5, Paint()..color = dot);
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.dot != dot ||
      old.line != line ||
      old.first != first ||
      old.last != last;
}
