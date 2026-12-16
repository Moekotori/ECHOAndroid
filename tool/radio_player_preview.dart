import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/radio_player/radio_deck.dart';
import 'package:echo_mobile/features/radio_player/radio_player.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_radio_deck.dart';
import 'package:material_ui/material_ui.dart';

/// 电台播放页独立预览：与正式版相同的 [RadioPlayer]，状态来自 [SampleRadioDeck]。
///
/// `?theme=light` 浅色；`?station=N` 起始电台（6 为网络台）；`?state=tuning|paused|failed`；
/// `?sleep=30` 睡眠定时进行中。
///
/// flutter build web -t tool/radio_player_preview.dart -o <目录>
void main() => runApp(const _App());

class _App extends StatelessWidget {
  const _App();

  @override
  Widget build(BuildContext context) {
    final light = Uri.base.queryParameters['theme'] == 'light';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('zh'),
      theme: echoTheme(light ? Brightness.light : Brightness.dark),
      home: const _Preview(),
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _query = Uri.base.queryParameters;
  late final _deck = SampleRadioDeck(
    current: int.tryParse(_query['station'] ?? '') ?? 2,
    sleepMinutes: int.tryParse(_query['sleep'] ?? '') ?? 0,
    status: switch (_query['state']) {
      'tuning' => RadioStatus.tuning,
      'paused' => RadioStatus.paused,
      'failed' => RadioStatus.failed,
      _ => RadioStatus.live,
    },
  );

  @override
  void dispose() {
    _deck.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RadioPlayer(
    deck: _deck,
    onClose: () {},
    onCast: () {},
    onSleep: () {},
    onMore: () {},
  );
}
