import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';

const recordSleeveRule = Color(0xFFB49A9F);
const recordSleeveRail = Color(0xFFD5C4C7);
const _wine = Color(0xFF78364B);
const recordSleeveBody = 'EchoSleeve';
const recordSleeveSerif = 'EchoSleeveSerif';

/// The cover side reserves its remaining space for the square artwork. On
/// short screens the sleeve scrolls as a whole, including the controls.
class RecordSleeveCover extends StatelessWidget {
  const RecordSleeveCover({
    required this.album,
    required this.artwork,
    required this.identity,
    required this.controls,
    this.preview,
    this.split = false,
    super.key,
  });

  final String album;
  final Widget artwork, identity;
  final List<Widget> controls;
  final Widget? preview;
  final bool split;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final ink = EchoColors.of(context).fg;
      final gutter = split ? 20.0 : 30.0;
      final width = math.min(500.0, math.max(0.0, box.maxWidth - 2 * gutter));
      final scale = MediaQuery.textScalerOf(context).scale(20) / 20;
      final minHeight = (split ? 600.0 : 720.0) + 220 * math.max(0, scale - 1);
      return SingleChildScrollView(
        primary: false,
        physics: box.maxHeight >= minHeight
            ? const NeverScrollableScrollPhysics()
            : null,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            height: math.max(box.maxHeight, minHeight),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: math.max(48, 36 * scale),
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        album.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: ink,
                          fontFamily: recordSleeveBody,
                          fontSize: 11,
                          height: 17 / 11,
                          letterSpacing: 2.5,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: AspectRatio(aspectRatio: 1, child: artwork),
                  ),
                ),
                ?preview,
                const SizedBox(height: 14),
                const Divider(height: 1, thickness: 1, color: recordSleeveRule),
                const SizedBox(height: 10),
                identity,
                const SizedBox(height: 12),
                ...controls,
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class RecordSleeveTrackText extends StatelessWidget {
  const RecordSleeveTrackText({
    super.key,
    required this.title,
    required this.artist,
    this.favorite,
    this.onFavorite,
    this.compact = false,
  });

  final String title, artist;
  final bool? favorite;
  final VoidCallback? onFavorite;
  final bool compact;

  static final _edition = RegExp(r'^(.+?)\s+(\([^()]+\))$');

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    final parts = _edition.firstMatch(title);
    final maxLines = compact ? 2 : 3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final text = parts?.group(1) ?? title;
                  final base = TextStyle(
                    color: colors.fg,
                    fontFamily: recordSleeveSerif,
                    fontFamilyFallback: const ['EchoUiSC'],
                    fontWeight: FontWeight.w500,
                    height: 1.08,
                    letterSpacing: -.5,
                  );
                  final probe = TextPainter(
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                    maxLines: maxLines,
                  );
                  final minSize = compact ? 20.0 : 28.0;
                  var size = compact ? 32.0 : 46.0;
                  while (size > minSize) {
                    probe.text = TextSpan(
                      text: text,
                      style: base.copyWith(fontSize: size),
                    );
                    probe.layout(maxWidth: box.maxWidth);
                    if (!probe.didExceedMaxLines) break;
                    size -= 2;
                  }
                  probe.dispose();
                  return Text(
                    text,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: base.copyWith(fontSize: size),
                  );
                },
              ),
            ),
            if (favorite case final selected?)
              Pressable(
                onTap: onFavorite,
                semanticLabel: selected
                    ? context.l10n.unfavorite
                    : context.l10n.favorite,
                child: SizedBox.square(
                  dimension: 48,
                  child: Icon(
                    selected ? Icons.star : Icons.star_border,
                    size: 29,
                    color: _wine,
                  ),
                ),
              ),
          ],
        ),
        if (parts?.group(2) case final edition?)
          Text(
            edition,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.fg,
              fontFamily: recordSleeveBody,
              fontSize: 12,
              height: 17 / 12,
            ),
          ),
        const SizedBox(height: 8),
        Text(
          artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: colors.fg,
            fontFamily: recordSleeveBody,
            fontSize: compact ? 16 : 20,
            height: 1.3,
          ),
        ),
      ],
    );
  }
}

class RecordSleeveLyricsHeading extends StatelessWidget {
  const RecordSleeveLyricsHeading({
    required this.title,
    required this.artist,
    super.key,
  });

  final String title, artist;

  @override
  Widget build(BuildContext context) {
    final colors = EchoColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.fg,
              fontFamily: recordSleeveSerif,
              fontFamilyFallback: const ['EchoUiSC'],
              fontWeight: FontWeight.w600,
              fontSize: 23,
            ),
          ),
          if (artist.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              artist,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.fg2,
                fontFamily: recordSleeveBody,
                fontSize: 14,
              ),
            ),
          ],
          const SizedBox(height: 20),
          Divider(height: 1, thickness: 1, color: _wine.withValues(alpha: .18)),
        ],
      ),
    );
  }
}
