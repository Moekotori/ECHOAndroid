import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class ChannelTestToneBackend {
  ChannelTestToneBackend(void Function()? onInterrupted);

  web.AudioContext? _context;
  web.AudioBufferSourceNode? _source;
  web.ChannelMergerNode? _merger;
  web.GainNode? _left, _right;
  bool _started = false;

  Future<void> play(
    Float32List samples,
    int rate,
    Duration duration,
    double left,
    double right,
  ) async {
    _disconnect();
    final context = _context ??= web.AudioContext();
    final buffer = context.createBuffer(1, samples.length, rate);
    buffer.copyToChannel(samples.toJS, 0);
    final source = _source = context.createBufferSource()
      ..buffer = buffer
      ..loop = true;
    final merge = _merger = context.createChannelMerger(2)
      ..connect(context.destination);
    final leftNode = _left = context.createGain()..connect(merge, 0, 0);
    final rightNode = _right = context.createGain()..connect(merge, 0, 1);
    leftNode.gain.value = left;
    rightNode.gain.value = right;
    source.connect(leftNode);
    source.connect(rightNode);
    await context.resume().toDart;
    if (_source != source) return;
    source.start();
    source.stop(context.currentTime + duration.inMilliseconds / 1000);
    _started = true;
  }

  Future<void> setGains(double left, double right) async {
    final now = _context?.currentTime;
    if (now == null) return;
    _left?.gain.setTargetAtTime(left, now, .015);
    _right?.gain.setTargetAtTime(right, now, .015);
  }

  void _disconnect() {
    if (_started) _source?.stop();
    _started = false;
    _source?.disconnect();
    _left?.disconnect();
    _right?.disconnect();
    _merger?.disconnect();
    _source = null;
    _left = null;
    _right = null;
    _merger = null;
  }

  Future<void> stop() async => _disconnect();

  Future<void> close() async {
    _disconnect();
    final context = _context;
    _context = null;
    if (context != null) await context.close().toDart;
  }
}
