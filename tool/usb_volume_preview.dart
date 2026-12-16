import 'dart:async';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/theme.dart';
import 'package:echo_mobile/features/player/usb_volume_hud.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// USB 音量提示样例：底部按钮或方向键上下模拟音量键，L 切锁定；`?theme=light` 切浅色。
void main() => runApp(const _Preview());

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _light = Uri.base.queryParameters['theme'] == 'light';
  final _events = StreamController<UsbVolumeKeyEvent>.broadcast();
  var _step = 240;
  var _locked = false;

  void _press(int direction) {
    if (_locked) {
      _events.add(const UsbVolumeKeyEvent(locked: true, device: 'FiiO KA17'));
      return;
    }
    _step = (_step + direction * 10).clamp(0, 300);
    _events.add(
      UsbVolumeKeyEvent(
        db: (_step - 300) / 5,
        muted: _step == 0,
        device: 'FiiO KA17',
      ),
    );
  }

  @override
  void dispose() {
    _events.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = _light ? Brightness.light : Brightness.dark;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationDelegates,
      theme: echoTheme(brightness),
      builder: (context, child) =>
          UsbVolumeHud(events: _events.stream, child: child!),
      home: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _press(1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _press(-1),
          const SingleActivator(LogicalKeyboardKey.keyL): () =>
              setState(() => _locked = !_locked),
        },
        child: Focus(
          autofocus: true,
          child: Builder(
            builder: (context) => _Player(
              locked: _locked,
              onPress: _press,
              onLock: () => setState(() => _locked = !_locked),
            ),
          ),
        ),
      ),
    );
  }
}

class _Player extends StatelessWidget {
  const _Player({
    required this.locked,
    required this.onPress,
    required this.onLock,
  });

  final bool locked;
  final void Function(int) onPress;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 28, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color(0xFFE9B872),
                        Color(0xFFB4436C),
                        Color(0xFF2E294E),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Text(
                '南方姑娘',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: c.fg,
                ),
              ),
              const SizedBox(height: 4),
              Text('赵雷 · FiiO KA17', style: TextStyle(color: c.fg2)),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton(
                    onPressed: () => onPress(-1),
                    child: const Text('音量 −'),
                  ),
                  TextButton(
                    onPressed: () => onPress(1),
                    child: const Text('音量 +'),
                  ),
                  TextButton(
                    onPressed: onLock,
                    child: Text(locked ? 'Bit-perfect：开' : 'Bit-perfect：关'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
