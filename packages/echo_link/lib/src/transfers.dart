import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'song_files.dart';
import 'transport.dart';

const _transferPath = '/echo-link/v1/transfers';
const _maxSongBytes = 64 * 1024 * 1024 * 1024;
const _fileIdleTimeout = Duration(seconds: 30);

class LinkDownloadGrant {
  const LinkDownloadGrant(this.name, this.url);

  final String name;
  final Uri url;
}

class LinkTransferItem {
  LinkTransferItem.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      size = json['size'] as int,
      direction = json['direction'] as String,
      state = json['state'] as String {
    _validateName(name);
    _validateSize(size);
  }

  final String id, name, direction, state;
  final int size;
}

class LinkSongTransfers {
  LinkSongTransfers(this._transport, [this._storage, this._canSendLyrics]);
  final bool Function()? _canSendLyrics;

  final LinkTransport _transport;
  final LinkSongStorage? _storage;
  final _cancel = Completer<void>();
  bool _uploadingTrack = false;

  LinkSongStorage get _files => _requireStorage(_storage);

  void _ensureOpen() {
    if (_cancel.isCompleted) throw const LinkException('Echo Link 传歌已关闭');
  }

  void close() {
    if (!_cancel.isCompleted) _cancel.complete();
  }

  Future<LinkDownloadGrant> grantDownload(
    String trackId, {
    Future<void>? cancel,
  }) async {
    _ensureOpen();
    final json = await _transport.json(
      'POST',
      '$_transferPath/download',
      query: {'id': trackId},
      abort: cancel == null
          ? _cancel.future
          : Future.any([_cancel.future, cancel]),
    );
    final name = json['name'] as String;
    _validateName(name);
    return LinkDownloadGrant(name, _transport.mediaGrant(json['url']));
  }

  Future<LinkTransferSession> open(
    String phoneName, {
    bool receiveReady = false,
  }) async {
    _ensureOpen();
    final json = await _transport.json(
      'POST',
      '$_transferPath/session',
      body: {
        'version': 1,
        'name': phoneName,
        'receiveReady': receiveReady,
        'maxFileBytes': _maxSongBytes,
      },
    );
    return LinkTransferSession._(
      _transport,
      json['id'] as String,
      _storage,
      _cancel.future,
    );
  }

  bool get hasStorage => _storage != null;

  Future<LinkSavedSong> downloadToPhone(
    String trackId, {
    Future<void>? cancel,
    String? title,
  }) async {
    final files = _files;
    final cancellation = _TransferCancellation([_cancel.future, ?cancel]);
    try {
      final grant = await grantDownload(trackId, cancel: cancellation.signal);
      cancellation.check();
      final request = http.AbortableRequest(
        'GET',
        grant.url,
        abortTrigger: cancellation.signal,
      );
      _transport.prepare(request, authenticated: false);
      final timeout = Timer(LinkTransport.readTimeout, cancellation.abort);
      try {
        final response = await _transport.send(request);
        if (response.statusCode != 200) {
          await _transport.readJson(response);
          throw _transport.responseError(response.statusCode);
        }
        final size = response.contentLength;
        if (size == null) throw const LinkException('电脑未提供歌曲文件大小');
        _validateSize(size);
        timeout.cancel();
        return await files.save(
          _downloadName(grant.name, title),
          size,
          _checkedBytes(response.stream, size),
          cancelled: () => cancellation.isAborted,
        );
      } on http.ClientException {
        throw const LinkException('读取歌曲文件失败');
      } finally {
        timeout.cancel();
      }
    } finally {
      cancellation.finish();
    }
  }

  Future<void> uploadTrack(
    String trackId, {
    LinkTransferSession? session,
    Future<void>? cancel,
  }) async {
    _checkUploadSession(session);
    if (_uploadingTrack) throw const LinkException('正在发送另一首歌曲');
    _uploadingTrack = true;
    final cancellation = _TransferCancellation([
      _cancel.future,
      ?session?._lifetime,
      ?cancel,
    ]);
    LinkSongSource? source;
    try {
      cancellation.check();
      source = await _files.openTrack(trackId);
      cancellation.check();
      await upload(
        source.name,
        source.size,
        source.bytes,
        session: session,
        cancel: cancellation.signal,
      );
    } finally {
      cancellation.finish();
      try {
        await source?.close();
      } finally {
        _uploadingTrack = false;
      }
    }
  }

  void _checkUploadSession(LinkTransferSession? session) {
    _ensureOpen();
    if (session != null && !identical(session._transport, _transport)) {
      throw ArgumentError('传歌会话必须属于同一台电脑');
    }
    session?._ensureOpen();
  }

  Future<void> upload(
    String name,
    int size,
    Stream<List<int>> bytes, {
    LinkTransferSession? session,
    Future<void>? cancel,
  }) => _upload(name, size, bytes, session: session, cancel: cancel);

  Future<void> uploadLyrics(
    String name,
    String text, {
    Future<void>? cancel,
  }) async {
    _ensureOpen();
    if (_canSendLyrics?.call() != true) {
      throw const LinkException('Lyrics upload unavailable');
    }
    if (name.startsWith('.') ||
        !RegExp(
          r'\.(lrc|ttml|lyrics\.json)$',
          caseSensitive: false,
        ).hasMatch(name) ||
        text.trim().isEmpty ||
        text.contains('\u0000')) {
      throw const FormatException('Invalid lyrics document');
    }
    final data = utf8.encode(text);
    if (data.length > 1024 * 1024) {
      throw const FormatException('Lyrics document too large');
    }
    await _upload(
      name,
      data.length,
      Stream.value(data),
      cancel: cancel,
      lyrics: true,
    );
  }

  Future<void> _upload(
    String name,
    int size,
    Stream<List<int>> bytes, {
    LinkTransferSession? session,
    Future<void>? cancel,
    bool lyrics = false,
  }) async {
    _validateName(name);
    _validateSize(size);
    _checkUploadSession(session);
    await _transport.authorize();
    _checkUploadSession(session);
    final abort = Completer<void>();
    final request = _Upload(
      _transport.endpoint(
        lyrics ? '$_transferPath/lyrics' : '$_transferPath/upload',
      ),
      _checkedBytes(bytes, size),
      abortTrigger: Future.any([
        abort.future,
        _cancel.future,
        ?session?._lifetime,
        ?cancel,
      ]),
    )..contentLength = size;
    _transport.prepare(request);
    request.headers.addAll({
      'Content-Type': lyrics
          ? 'text/plain; charset=utf-8'
          : 'application/octet-stream',
      'X-ECHO-Link-File-Name': Uri.encodeComponent(name),
      if (session != null) ...session._header,
    });
    // Allow time for PC confirmation plus the size-dependent transfer budget.
    final timer = Timer(
      Duration(
        seconds: lyrics
            ? 160
            : 135 + (size ~/ (1024 * 1024)).clamp(1800, 24 * 3600),
      ),
      abort.complete,
    );
    try {
      final json = await _transport.readJson(await _transport.send(request));
      if (json['saved'] != true) throw const LinkException('电脑未确认保存歌曲');
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }
}

class LinkTransferSession {
  LinkTransferSession._(
    this._transport,
    this.id,
    this._storage,
    this._sessionClosed,
  );

  final LinkTransport _transport;
  final LinkSongStorage? _storage;
  final Future<void> _sessionClosed;
  final _ended = Completer<void>();
  late final _lifetime = Future.any([_sessionClosed, _ended.future]);
  _TransferCancellation? _saving;
  String? _savingId;
  final String id;
  Map<String, String> get _header => {'X-ECHO-Link-Transfer': id};

  /// Polling renews GPUI's transfer lease and communicates receive readiness.
  Future<List<LinkTransferItem>> poll({required bool receiveReady}) =>
      _poll(receiveReady: receiveReady);

  Future<List<LinkTransferItem>> _poll({
    required bool receiveReady,
    Future<void>? cancel,
    Duration timeout = LinkTransport.readTimeout,
  }) async {
    _ensureOpen();
    final json = await _transport.json(
      'GET',
      '$_transferPath/session',
      query: {'receiveReady': receiveReady ? '1' : '0'},
      headers: _header,
      abort: cancel == null ? _lifetime : Future.any([_lifetime, cancel]),
      timeout: timeout,
    );
    return List.unmodifiable(
      (json['items'] as List).cast<Map<String, dynamic>>().map(
        LinkTransferItem.fromJson,
      ),
    );
  }

  /// A queued file can be opened once. Acknowledge after it is durably saved.
  Stream<List<int>> receive(
    LinkTransferItem item, {
    Future<void>? cancel,
  }) async* {
    _ensureOpen();
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      _transport.endpoint('$_transferPath/file', {'id': item.id}),
      abortTrigger: Future.any([abort.future, _lifetime, ?cancel]),
    );
    _transport.prepare(request);
    request.headers.addAll(_header);
    final timer = Timer(LinkTransport.readTimeout, abort.complete);
    try {
      final response = await _transport.send(request);
      if (response.statusCode != 200) {
        await _transport.readJson(response);
        throw _transport.responseError(response.statusCode);
      }
      if (response.contentLength != item.size) {
        throw const LinkException('电脑返回的文件大小和传歌会话不一致');
      }
      timer.cancel();
      yield* _checkedBytes(response.stream, item.size);
    } on http.ClientException {
      throw const LinkException('读取歌曲文件失败');
    } finally {
      timer.cancel();
      if (!abort.isCompleted) abort.complete();
    }
  }

  /// Keep GPUI's ten-second receive lease alive through network and disk writes.
  Future<LinkReceivedSong> receiveToPhone(
    LinkTransferItem item, {
    Future<void>? cancel,
  }) async {
    final files = _requireStorage(_storage);
    _ensureOpen();
    if (_saving != null ||
        item.direction != 'to-phone' ||
        item.state != 'queued') {
      throw const LinkException('此传歌条目当前无法接收');
    }
    final saving = _saving = _TransferCancellation([_lifetime, ?cancel]);
    _savingId = item.id;
    Object? leaseFailure;
    var polling = false;
    var reading = false;
    Timer? heartbeat;
    try {
      saving.check();
      await _keepReceiveLease(saving, item, opening: true);
      saving.check();
      heartbeat = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (polling || saving.isAborted) return;
        polling = true;
        try {
          await _keepReceiveLease(saving, item);
        } catch (error) {
          leaseFailure = error;
          saving.abort();
        } finally {
          polling = false;
        }
      });
      reading = true;
      final saved = await files.save(
        item.name,
        item.size,
        receive(item, cancel: saving.signal),
        cancelled: () => saving.isAborted,
      );
      reading = false;
      heartbeat.cancel();
      return LinkReceivedSong(saved, acknowledged: await _confirmSaved(item));
    } catch (_) {
      if (reading && !_ended.isCompleted && _savingId == item.id) {
        try {
          await acknowledge(item.id, success: false);
        } on Exception {
          // The receive lease also expires when the PC is unavailable.
        }
      }
      if (leaseFailure case final failure?) throw failure;
      rethrow;
    } finally {
      heartbeat?.cancel();
      saving.finish();
      _saving = null;
      _savingId = null;
    }
  }

  bool _matches(LinkTransferItem row, LinkTransferItem item) =>
      row.id == item.id &&
      row.direction == 'to-phone' &&
      row.name == item.name &&
      row.size == item.size;

  Future<bool> _confirmSaved(LinkTransferItem item) async {
    try {
      await acknowledge(item.id, success: true);
      return true;
    } on LinkException catch (error) {
      if (const {401, 403, 410}.contains(error.status)) return false;
    } on Exception {
      // The PC may already have committed the acknowledgement.
    }
    // Never replay a one-shot download or send a second acknowledgement.
    try {
      final rows = await _poll(
        receiveReady: true,
        timeout: const Duration(seconds: 3),
      );
      return rows.any((row) => _matches(row, item) && row.state == 'completed');
    } on Exception {
      return false;
    }
  }

  Future<void> _keepReceiveLease(
    _TransferCancellation saving,
    LinkTransferItem item, {
    bool opening = false,
  }) async {
    const timeout = Duration(seconds: 3);
    List<LinkTransferItem> rows;
    try {
      rows = await _poll(
        receiveReady: true,
        cancel: saving.signal,
        timeout: timeout,
      );
    } on LinkException catch (error) {
      final status = error.status;
      if (status != null && status != 408 && status != 429 && status < 500) {
        rethrow;
      }
      saving.check();
      rows = await _poll(
        receiveReady: true,
        cancel: saving.signal,
        timeout: timeout,
      );
    }
    if (!rows.any(
      (row) =>
          _matches(row, item) &&
          (row.state == 'queued' || !opening && row.state == 'transferring'),
    )) {
      throw const LinkException('电脑上的传歌条目已变更或取消', code: 'transferChanged');
    }
  }

  Future<void> acknowledge(String itemId, {required bool success}) async {
    _ensureOpen();
    await _transport.json(
      'POST',
      '$_transferPath/ack',
      headers: _header,
      body: {'id': itemId, 'success': success},
      abort: _lifetime,
    );
  }

  Future<void> cancel(String itemId) async {
    _ensureOpen();
    if (_savingId == itemId) {
      _savingId = null;
      _saving?.abort();
    }
    await _transport.json(
      'POST',
      '$_transferPath/cancel',
      headers: _header,
      body: {'id': itemId},
      abort: _lifetime,
    );
  }

  Future<void> end() async {
    if (_ended.isCompleted) return;
    _ended.complete();
    _saving?.abort();
    await _transport.json('DELETE', '$_transferPath/session', headers: _header);
  }

  void _ensureOpen() {
    if (_ended.isCompleted) throw const LinkException('Echo Link 传歌会话已结束');
  }
}

LinkSongStorage _requireStorage(LinkSongStorage? storage) =>
    storage ?? (throw const LinkException('此平台未提供 Echo Link 歌曲存储'));

class _TransferCancellation {
  _TransferCancellation(List<Future<void>> signals) {
    for (final signal in signals) {
      unawaited(signal.then((_) => abort()));
    }
  }

  final _complete = Completer<void>();
  Future<void> get signal => _complete.future;
  bool get isAborted => _complete.isCompleted;

  void abort() {
    if (!isAborted) _complete.complete();
  }

  void finish() => abort();

  void check() {
    if (isAborted) throw const LinkException('Echo Link 传歌已取消');
  }
}

class _Upload extends http.BaseRequest with http.Abortable {
  _Upload(Uri url, this._bytes, {required this.abortTrigger})
    : super('POST', url);

  final Stream<List<int>> _bytes;
  @override
  final Future<void> abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_bytes);
  }
}

Stream<List<int>> _checkedBytes(Stream<List<int>> source, int size) async* {
  var read = 0;
  List<int>? tail;
  await for (final chunk in source.timeout(_fileIdleTimeout)) {
    if (chunk.isEmpty) continue;
    if (read + chunk.length > size) throw const LinkException('歌曲文件超过声明的大小');
    read += chunk.length;
    if (read == size) {
      tail = chunk;
    } else {
      yield chunk;
    }
  }
  if (read != size) throw const LinkException('歌曲文件提前结束');
  yield tail!;
}

final _invalidNameCharacter = RegExp(r'[\x00-\x1f\x7f-\x9f/\\:*?"<>|]');

String _downloadName(String original, String? title) {
  final dot = original.lastIndexOf('.');
  if (title == null ||
      dot <= 0 ||
      original.substring(0, dot).toLowerCase() != 'audio') {
    return original;
  }
  final cleaned = title.replaceAll(_invalidNameCharacter, '_').trim();
  final stem = String.fromCharCodes(
    cleaned.runes.take(50),
  ).replaceAll(RegExp(r'^[. ]+|[. ]+$'), '');
  final name = '$stem${original.substring(dot)}';
  return stem.isNotEmpty && utf8.encode(name).length <= 240 ? name : original;
}

void _validateName(String name) {
  if (name.isEmpty ||
      name.length > 240 ||
      _invalidNameCharacter.hasMatch(name)) {
    throw const FormatException('Echo Link 文件名无效');
  }
}

void _validateSize(int size) {
  if (size < 1 || size > _maxSongBytes) {
    throw const FormatException('Echo Link 文件大小无效');
  }
}
