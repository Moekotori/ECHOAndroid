import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/features/library/track.dart';
import 'package:echo_mobile/features/player/player_options.dart';
import 'package:echo_mobile/features/player/signal_path.dart';
import 'package:echo_mobile/features/player/signal_path_sheet.dart';
import 'package:echo_mobile/features/settings/output_info.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

/// 信号路径各状态的样例：`?state=usb|dsd|dop|eq|system|cast`，`?theme=light` 切浅色。
void main() => runApp(const _Preview());

const _usb = OutputInfo(
  device: 'FiiO KA17',
  mode: 'Bit-Perfect',
  format: '24 bit / 96 kHz',
  usb: true,
  exclusive: true,
  needsPermission: false,
  sampleRateHz: 96000,
  bitDepth: 24,
);

const _speaker = OutputInfo(
  device: '手机扬声器',
  mode: '系统混音',
  format: '未在播放',
  usb: false,
  exclusive: false,
  needsPermission: false,
);

OutputInfo _dsd(LocalDsdMode mode) => OutputInfo(
  device: 'FiiO KA17',
  mode: mode == LocalDsdMode.native ? 'Native DSD' : 'DoP',
  format: 'DSD128 / 5.6448 MHz',
  usb: true,
  exclusive: true,
  needsPermission: false,
  dsdMode: mode,
  dsdRateHz: 5644800,
);

const _effects = [
  SignalEffect('耳机校正', 'Sennheiser HD 600', icon: Icons.headphones_rounded),
  SignalEffect('均衡器', '人声', icon: Icons.equalizer_rounded),
  SignalEffect('防削波限制器', '-1.0 dB', icon: Icons.vertical_align_top_rounded),
];

final _states = <String, SignalInputs>{
  'usb': const SignalInputs(
    quality: AudioQuality.hiRes('24/96'),
    sampleRateHz: 96000,
    output: _usb,
    effects: _effects,
    effectsBypassed: true,
  ),
  'dsd': SignalInputs(
    quality: const AudioQuality.dsd('DSD128'),
    output: _dsd(LocalDsdMode.native),
  ),
  'dop': SignalInputs(
    quality: const AudioQuality.dsd('DSD128'),
    output: _dsd(LocalDsdMode.dop),
  ),
  'eq': const SignalInputs(
    quality: AudioQuality.hiRes('24/96'),
    sampleRateHz: 96000,
    output: _speaker,
    effects: _effects,
  ),
  'system': const SignalInputs(
    quality: AudioQuality.lossless('FLAC'),
    sampleRateHz: 44100,
    origin: SignalOrigin.pcLibrary,
    output: _speaker,
  ),
  'cast': const SignalInputs(
    quality: AudioQuality.hiRes('24/192'),
    output: _speaker,
    casting: CastTarget(
      id: 'pc',
      name: '书房 PC',
      detail: 'Echo Link',
      icon: Icons.desktop_windows_outlined,
      output: 'WASAPI 独占',
    ),
  ),
};

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  var _state = Uri.base.queryParameters['state'] ?? 'usb';
  final _light = Uri.base.queryParameters['theme'] == 'light';

  @override
  Widget build(BuildContext context) {
    final c = _light ? EchoColors.light : EchoColors.dark;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      theme: ThemeData(
        brightness: c.brightness,
        extensions: [c],
        fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei'],
      ),
      home: Builder(
        builder: (context) => Scaffold(
          backgroundColor: c.isDark
              ? const Color(0xFF050507)
              : const Color(0xFFBDBDC4),
          body: SafeArea(
            child: Column(
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    for (final key in _states.keys)
                      TextButton(
                        onPressed: () => setState(() => _state = key),
                        child: Text(
                          key,
                          style: TextStyle(color: key == _state ? c.fg : c.fg3),
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    reverse: true,
                    child: Container(
                      margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      padding: const EdgeInsets.only(top: 10, bottom: 16),
                      decoration: BoxDecoration(
                        color: c.isDark
                            ? const Color(0xFF1D1D23)
                            : const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(26),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 36,
                              height: 5,
                              decoration: BoxDecoration(
                                color: c.hair,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 14, 18, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.l10n.signalPath,
                                  style: TextStyle(
                                    fontSize: 19,
                                    height: 26 / 19,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.2,
                                    color: c.fg,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '南方姑娘 · 赵雷',
                                  style: TextStyle(fontSize: 13, color: c.fg2),
                                ),
                              ],
                            ),
                          ),
                          SignalPathView(
                            key: ValueKey(_state),
                            path: buildSignalPath(
                              _states[_state]!,
                              context.l10n,
                            ),
                            controls: _state == 'cast'
                                ? null
                                : _Controls(state: _state),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 样例里的输出开关，只切换本地状态。
class _Controls extends StatefulWidget {
  const _Controls({required this.state});
  final String state;
  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  late var _usb = widget.state != 'eq' && widget.state != 'system';
  late var _bitPerfect = _usb;
  late var _eq = widget.state != 'system';

  @override
  Widget build(BuildContext context) => SignalControlCard(
    children: [
      SignalControlRow(
        icon: Icons.usb_rounded,
        title: 'USB 独占',
        status: _usb ? '独占' : null,
        value: _usb,
        onChanged: (v) => setState(() => _usb = v),
      ),
      if (_usb)
        SignalControlRow(
          icon: Icons.verified_outlined,
          title: 'Bit-Perfect',
          value: _bitPerfect,
          onChanged: (v) => setState(() => _bitPerfect = v),
        ),
      SignalControlRow(
        icon: Icons.equalizer_rounded,
        title: '均衡器',
        status: !_eq
            ? null
            : _usb && _bitPerfect
            ? '未生效'
            : '人声',
        value: _eq,
        onChanged: (v) => setState(() => _eq = v),
      ),
    ],
  );
}
