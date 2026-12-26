import 'package:echo_link/echo_link.dart';

import '../features/connect/remote_controller.dart';

/// 样例电脑：固定从「Teardrop」2:07 开始；遥控模式点播会换成选中的歌并从头播放。
class SampleRemote implements RemoteSession, PcQueueTarget {
  SampleRemote({this.device = 'MyGO'});
  final String device;
  final _clock = Stopwatch();
  int _anchor = 127000;
  int _duration = 329000;
  String _title = 'Teardrop', _artist = 'Massive Attack';
  List<PcQueueEntry> _queue = const [];
  int _index = 0;

  @override
  Future<RemotePlayback> read() async {
    final position = (_anchor + _clock.elapsedMilliseconds).clamp(0, _duration);
    if (position == _duration) {
      _clock.stop();
    }
    return RemotePlayback(
      device: device,
      trackId: _queue.isEmpty ? null : _queue[_index].id,
      canPrevious: _queue.length > 1,
      canNext: _queue.length > 1,
      title: _title,
      artist: _artist,
      playing: _clock.isRunning,
      positionMs: position,
      durationMs: _duration,
    );
  }

  @override
  Future<RemotePlayback> toggle() async {
    if (_clock.isRunning) {
      _anchor += _clock.elapsedMilliseconds;
      _clock
        ..stop()
        ..reset();
    } else {
      if (_anchor >= _duration) _anchor = 0;
      _clock.start();
    }
    return read();
  }

  @override
  Future<RemotePlayback> seek(int milliseconds) async {
    _anchor = milliseconds.clamp(0, _duration);
    _clock.reset();
    return read();
  }

  @override
  Future<RemotePlayback> playQueue(
    List<PcQueueEntry> queue,
    int startIndex,
  ) async {
    _queue = queue;
    return _start(startIndex.clamp(0, queue.length - 1));
  }

  @override
  Future<RemotePlayback> skip(int delta) async {
    if (_queue.isEmpty) return read();
    return _start((_index + delta) % _queue.length);
  }

  Future<RemotePlayback> _start(int index) {
    _index = index;
    final entry = _queue[index];
    _title = entry.title;
    _artist = entry.artist;
    _duration = entry.durationMs;
    _anchor = 0;
    _clock
      ..reset()
      ..start();
    return read();
  }

  @override
  void close() => _clock.stop();
}
