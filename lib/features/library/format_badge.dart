import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import 'track.dart';

/// 格式标签不靠颜色区分：16 bit 无损浅底灰字，Hi-Res 与 DSD 实心反色，有损只描边。
class FormatBadge extends StatelessWidget {
  const FormatBadge(this.quality, {super.key});
  final AudioQuality quality;

  @override
  Widget build(BuildContext context) {
    final label = quality.badge;
    if (label.isEmpty) return const SizedBox.shrink();
    final c = EchoColors.of(context);
    final strong =
        quality.mqa ||
        quality.tier == QualityTier.hiRes ||
        quality.tier == QualityTier.dsd;
    final lossy = quality.tier == QualityTier.lossy;
    final outlined = lossy && !strong;
    return Container(
      // 描边占 1 px，内边距相应收窄，让三种标签外框一样大。
      padding: outlined
          ? const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5)
          : const EdgeInsets.symmetric(horizontal: 5, vertical: 2.5),
      decoration: BoxDecoration(
        color: strong
            ? c.fg
            : lossy
            ? null
            : c.surfaceHigh,
        borderRadius: BorderRadius.circular(5),
        border: outlined ? Border.all(color: c.hair) : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w700,
          letterSpacing: .3,
          color: strong
              ? c.bg
              : lossy
              ? c.fg3
              : c.fg2,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
