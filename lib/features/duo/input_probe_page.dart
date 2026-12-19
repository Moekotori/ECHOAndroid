import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'deck_key.dart';

/// Debug-only surface for comparing the two input paths without playing audio.
class InputProbePage extends StatefulWidget {
  const InputProbePage({super.key});

  @override
  State<InputProbePage> createState() => _InputProbePageState();
}

class _InputProbePageState extends State<InputProbePage> {
  static const _channel = BasicMessageChannel<Object?>(
    'app.echo/duo_input',
    StandardMessageCodec(),
  );
  static const _mint = Color(0xff76efd0);
  static const _muted = Color(0xffb1bfce);
  static const _panel = Color(0xff1b2734);
  final _counts = {'channel': InputTally(), 'view': InputTally()};
  var _path = 'channel';
  var _round = '';
  var _busy = true;
  var _hint = '正在连接…';
  InputTally get _tally => _counts[_path]!;

  @override
  void initState() {
    super.initState();
    _channel.setMessageHandler(_onMessage);
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_request('ready'));
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _channel.setMessageHandler(null);
    super.dispose();
  }

  Future<void> _request(String type) async {
    setState(() => _busy = true);
    try {
      final reply = await _channel
          .send({'type': type})
          .timeout(const Duration(seconds: 3));
      if (!mounted || type == 'exit') return;
      if (reply is! Map ||
          reply['ready'] != true ||
          !_counts.containsKey(reply['path'])) {
        setState(() => _hint = '未连接，请重试');
        return;
      }
      setState(() {
        final next = reply['path'] as String;
        _hint = type == 'switch' && next == _path ? '请松开按键后再切换' : '';
        if (next != _path) _tally.held.clear();
        _path = next;
        _round = reply['round'] as String;
      });
    } on TimeoutException {
      if (mounted) setState(() => _hint = '等待超时，请重试');
    } on PlatformException {
      if (mounted) setState(() => _hint = '连接失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Map<String, Object> _accept(DeckKey key, String phase, int stamp) {
    final effect = _tally.accept(key, phase);
    setState(() => _hint = '');
    return {
      'type': 'seen',
      'key': key.code,
      'phase': phase,
      'ms': stamp,
      'effect': effect,
      'count': _tally.presses[key] ?? 0,
    };
  }

  Future<Object?> _onMessage(Object? data) async {
    if (data is! Map || data['type'] != 'key' || _path != 'channel') {
      return null;
    }
    final key = DeckKey.byCode[data['key']];
    final phase = data['phase'];
    final stamp = data['ms'];
    if (key == null || phase is! String || stamp is! int) return null;
    return _accept(key, phase, stamp);
  }

  bool _onKey(KeyEvent event) {
    final key = DeckKey.byLogical[event.logicalKey];
    if (key == null) return false;
    if (_path != 'view' || event.synthesized) return true;
    final phase = switch (event) {
      KeyDownEvent() => 'down',
      KeyRepeatEvent() => 'repeat',
      KeyUpEvent() => 'up',
      _ => null,
    };
    if (phase == null) return false;
    // Flutter 3.50.1 Android writes KeyEvent.eventTime (ms) into the raw µs field.
    final receipt = _accept(key, phase, event.timeStamp.inMicroseconds);
    unawaited(_channel.send(receipt));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final tally = _tally;
    final last = tally.last;
    final status = last == null
        ? '等待按键'
        : tally.held.contains(last)
        ? '按下'
        : '已松开';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'EchoUiSC',
        colorSchemeSeed: _mint,
      ),
      home: Scaffold(
        backgroundColor: const Color(0xff0c141f),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _path == 'channel' ? '01   专用通道' : '02   FlutterView',
                        style: const TextStyle(
                          color: _mint,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _request(_round.isEmpty ? 'ready' : 'switch'),
                      child: Text(_round.isEmpty ? '重试连接' : '切换路径'),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton(
                      onPressed: () => _request('exit'),
                      child: const Text('退出测试'),
                    ),
                  ],
                ),
                Expanded(
                  flex: 5,
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            last?.label ?? '—',
                            style: const TextStyle(
                              fontSize: 92,
                              height: 1.12,
                              color: _mint,
                              fontFamily: 'EchoOutfit',
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        flex: 5,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _hint.isNotEmpty
                                    ? _hint
                                    : last?.action ?? '请按实体手柄键',
                                style: const TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$status   ·   动作 ${tally.actions} 次   ·   连发 ${tally.repeats} 次',
                              style: const TextStyle(
                                fontSize: 16,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                for (final row in [
                  DeckKey.values.take(4),
                  DeckKey.values.skip(4),
                ])
                  Expanded(
                    flex: 3,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final key in row) Expanded(child: _tile(key)),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '已测 ${tally.presses.length}/10',
                      style: const TextStyle(color: _mint, fontSize: 16),
                    ),
                    const Spacer(),
                    const Text(
                      '仅测按键，不控制播放',
                      style: TextStyle(color: _muted, fontSize: 14),
                    ),
                    const Spacer(),
                    Text(
                      _round.isEmpty
                          ? '未连接'
                          : '#${_round.substring(_round.length - 6)}',
                      style: const TextStyle(
                        color: _muted,
                        fontFamily: 'EchoMono',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tile(DeckKey key) {
    final held = _tally.held.contains(key);
    final count = _tally.presses[key] ?? 0;
    final color = held
        ? const Color(0xff0c141f)
        : count > 0
        ? _mint
        : _muted;
    return Container(
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: held ? _mint : _panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _tally.last == key ? _mint : _panel,
          width: 2,
        ),
      ),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                key.label,
                style: TextStyle(
                  fontSize: 26,
                  color: color,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text('$count 次', style: TextStyle(fontSize: 15, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
