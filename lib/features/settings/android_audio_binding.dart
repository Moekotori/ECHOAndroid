import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';

import 'settings_controller.dart';

class AndroidAudioBinding {
  AndroidAudioBinding(this.settings) {
    settings.addListener(sync);
    sync();
  }

  final SettingsController settings;
  static const _host = AndroidAudioSettings();
  ({
    String interruption,
    bool mute,
    bool task,
    bool restart,
    bool mode,
    bool stop,
  })?
  _listening;
  Map<String, Object>? _usb;

  void sync() {
    final listening = (
      interruption: settings.text('audioInterruptionPolicy') == 'pause'
          ? 'pause'
          : 'duck',
      mute: settings.flag('pauseOnMute'),
      task: settings.flag('stopOnTaskRemoved'),
      restart: settings.flag('restartTrackOnLaunch'),
      mode: settings.flag('mediaModeButton'),
      stop: settings.flag('mediaStopButton'),
    );
    if (_listening != listening) {
      _listening = listening;
      unawaited(
        _host
            .setListeningPolicy(
              interruption: listening.interruption,
              pauseOnMute: listening.mute,
              stopOnTaskRemoved: listening.task,
              restartTrackOnLaunch: listening.restart,
              mediaModeButton: listening.mode,
              mediaStopButton: listening.stop,
            )
            .onError<Exception>((error, _) {
              if (_listening == listening) _listening = null;
              debugPrint('播放行为设置同步失败：$error');
            }),
      );
    }

    final usb = <String, Object>{
      for (final key in [
        'usbSampleRate',
        'usbBitDepth',
        'usbChannels',
        'usbKeepAliveByDevice',
        'usbDopLimits',
        'usbVolumeMode',
        'usbBufferMode',
      ])
        key: settings.text(key),
      'usbKeepAlive': settings.flag('usbKeepAlive'),
    };
    if (!mapEquals(_usb, usb)) {
      _usb = usb;
      unawaited(
        _host.setUsbOptions(usb).onError<Exception>((error, _) {
          if (identical(_usb, usb)) _usb = null;
          debugPrint('USB 高级设置同步失败：$error');
        }),
      );
    }
  }

  void dispose() => settings.removeListener(sync);
}
