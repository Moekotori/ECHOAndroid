import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';

/// Artwork and playback controls share a pane. Lyrics scroll independently.
class PlayerLandscape extends StatelessWidget {
  const PlayerLandscape({
    super.key,
    required this.artwork,
    required this.trackInfo,
    required this.controls,
    required this.lyrics,
    this.coverDetails,
    this.coverPane,
    this.lyricsHeader,
  });

  final Widget artwork;
  final Widget trackInfo;
  final List<Widget> controls;
  final Widget lyrics;
  final Widget? coverDetails;
  final Widget? coverPane;
  final Widget? lyricsHeader;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _split(context, tall: box.maxHeight >= 560),
  );

  /// 平板够高时和 PC 端一样，封面与歌词之间不画分隔线。
  Widget _split(BuildContext context, {required bool tall}) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child:
            coverPane ??
            LayoutBuilder(
              builder: (context, box) {
                // 平板横屏够高：封面放大，曲名与控制排在封面下方。
                if (box.maxHeight >= 560 && box.maxWidth >= 400) {
                  return _stacked(box);
                }
                final gutter = box.maxWidth < 310 ? 18.0 : 28.0;
                final artworkSize = (box.maxWidth * .29).clamp(
                  64.0,
                  (box.maxHeight * .4).clamp(64.0, 200.0),
                );
                return SingleChildScrollView(
                  primary: false,
                  padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 8),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (box.maxHeight - 16).clamp(
                        0.0,
                        double.infinity,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            SizedBox.square(
                              dimension: artworkSize,
                              child: artwork,
                            ),
                            const SizedBox(width: 14),
                            Expanded(child: trackInfo),
                          ],
                        ),
                        ?coverDetails,
                        const SizedBox(height: 8),
                        ...controls,
                      ],
                    ),
                  ),
                );
              },
            ),
      ),
      if (!tall)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: SizedBox(
            width: 1,
            child: ColoredBox(color: EchoColors.of(context).hair),
          ),
        ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?lyricsHeader,
            Expanded(child: lyrics),
          ],
        ),
      ),
    ],
  );

  Widget _stacked(BoxConstraints box) {
    const gutter = 40.0;
    final artworkSize = math.min(
      math.min(box.maxWidth - gutter * 2, box.maxHeight * .5),
      440.0,
    );
    final width = math.max(artworkSize, 340.0);
    return SingleChildScrollView(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: (box.maxHeight - 24).clamp(0.0, double.infinity),
        ),
        child: Center(
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: SizedBox.square(
                    dimension: artworkSize,
                    child: artwork,
                  ),
                ),
                const SizedBox(height: 28),
                trackInfo,
                ?coverDetails,
                const SizedBox(height: 12),
                ...controls,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
