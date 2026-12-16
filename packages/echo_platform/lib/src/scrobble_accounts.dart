import 'dart:async';

import 'package:flutter/services.dart';

enum LastFmOption { enabled, nowPlaying, scrobble, loveSync }

class ScrobbleAccounts {
  const ScrobbleAccounts();

  static const _methods = MethodChannel('app.echo.platform/scrobble');
  static const _events = EventChannel('app.echo.platform/scrobble/status');

  static Map<Object?, Object?>? _latest;
  static int _listeners = 0;

  static final _nativeStatus = _events
      .receiveBroadcastStream()
      .cast<Map<Object?, Object?>>()
      .map((status) => _latest = status);

  // A detail page may open while its parent already listens for account status.
  static final _statuses = Stream<Map<Object?, Object?>>.multi((listener) {
    _listeners++;
    if (_latest case final status?) listener.add(status);
    final subscription = _nativeStatus.listen(
      listener.add,
      onError: listener.addError,
      onDone: listener.close,
    );
    listener.onCancel = () {
      if (--_listeners == 0) _latest = null;
      return subscription.cancel();
    };
  }, isBroadcast: true);

  Stream<Map<Object?, Object?>> get status => _statuses;

  Future<void> connectListenBrainz(String token) =>
      _methods.invokeMethod('connectListenBrainz', {'token': token});

  Future<String?> beginLastFm() => _methods.invokeMethod<String>('beginLastFm');

  Future<void> finishLastFm({bool automatic = false}) =>
      _methods.invokeMethod<void>('finishLastFm', {'automatic': automatic});

  Future<void> setLastFmOption(LastFmOption option, bool enabled) =>
      _methods.invokeMethod<void>('setLastFmOption', {
        'option': option.name,
        'enabled': enabled,
      });

  Future<void> refreshLastFm() => _methods.invokeMethod<void>('refreshLastFm');

  Future<void> importLastFm() => _methods.invokeMethod<void>('importLastFm');

  Future<void> cancelLastFmImport() =>
      _methods.invokeMethod<void>('cancelLastFmImport');

  Future<void> disconnect(String provider) =>
      _methods.invokeMethod('disconnect', {'provider': provider});
}
