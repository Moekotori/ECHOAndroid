import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:echo_link/echo_link.dart';
import 'package:flutter_test/flutter_test.dart';

const _bytes = [0, 1, 128, 255];
const _offer = {
  'id': 'offer',
  'size': 4,
  'name': '测试.flac',
  'direction': 'to-phone',
  'state': 'queued',
};

void main() {
  test('one upload at a time and ended receiver cannot send files', () async {
    var uploads = 0;
    final storage = _Storage(
      (_, _, _, _) async => throw StateError('unexpected download'),
    );
    final session = await _pc(storage, (request) async {
      if (request.uri.path.endsWith('/session')) {
        return _json(request, {'id': 'session'});
      }
      expect(request.uri.path.endsWith('/upload'), isTrue);
      uploads++;
      await request.drain<void>();
      return _json(request, {'saved': true});
    });
    final transfer = await session.transfers.open('Phone');
    final sending = session.transfers.uploadTrack(
      'test-song',
      session: transfer,
    );
    await expectLater(
      session.transfers.uploadTrack('test-song'),
      throwsA(isA<LinkException>()),
    );
    await sending;
    await transfer.end();
    await expectLater(
      session.transfers.uploadTrack('test-song', session: transfer),
      throwsA(isA<LinkException>()),
    );
    expect(uploads, 1);
    expect(storage.source.closed, isTrue);
  });

  for (final cancelled in [false, true]) {
    test(
      cancelled
          ? 'withdrawn offer is never opened'
          : 'lost ack is reconciled without replay',
      () async {
        var saved = 0, downloads = 0, acks = 0;
        final storage = _Storage((name, size, bytes, cancelled) async {
          expect(bytes, _bytes);
          saved++;
          return LinkSavedSong(name, size, 'file');
        });
        final session = await _pc(storage, (request) async {
          switch (request.uri.pathSegments.last) {
            case 'session':
              if (request.method == 'POST') {
                return _json(request, {'id': 'session'});
              }
              return _json(request, {
                'items': [
                  {
                    ..._offer,
                    'state': cancelled
                        ? 'cancelled'
                        : acks == 0
                        ? 'queued'
                        : 'completed',
                  },
                ],
              });
            case 'file':
              downloads++;
              request.response.contentLength = _bytes.length;
              request.response.add(_bytes);
              return request.response.close();
            case 'ack':
              expect(saved, 1);
              acks++;
              await request.drain<void>();
              request.response.statusCode = 503;
              return _json(request, {
                'error': {'code': 'unavailable'},
              });
            default:
              throw StateError('Unexpected request');
          }
        });
        final receiver = await session.transfers.open(
          'Phone',
          receiveReady: true,
        );
        final result = receiver.receiveToPhone(
          LinkTransferItem.fromJson(_offer),
        );
        if (cancelled) {
          await expectLater(
            result,
            throwsA(
              isA<LinkException>().having(
                (e) => e.code,
                'code',
                'transferChanged',
              ),
            ),
          );
        } else {
          expect((await result).acknowledged, isTrue);
        }
        expect([downloads, saved, acks], cancelled ? [0, 0, 0] : [1, 1, 1]);
      },
    );
  }

  test('ending a receiver aborts an in-flight poll', () async {
    final polling = Completer<void>();
    final ended = Completer<void>();
    final storage = _Storage((name, size, bytes, cancelled) async {
      throw StateError('No song should be saved');
    });
    final session = await _pc(storage, (request) async {
      expect(request.uri.path, '/echo-link/v1/transfers/session');
      switch (request.method) {
        case 'POST':
          return _json(request, {'id': 'receiver'});
        case 'GET':
          polling.complete();
          return;
        case 'DELETE':
          ended.complete();
          return _json(request, {});
        default:
          throw StateError('Unexpected method ${request.method}');
      }
    });
    final receiver = await session.transfers.open('Phone', receiveReady: true);
    final result = expectLater(
      receiver.poll(receiveReady: true),
      throwsA(isA<LinkException>()),
    );
    await polling.future;
    await receiver.end();
    expect(ended.isCompleted, isTrue);
    await result.timeout(const Duration(seconds: 2));
  });

  test('接收期间续租，落盘完成后再确认，确认丢失保留文件', () async {
    final heartbeat = Completer<void>();
    final commits = <String>[];
    final storage = _Storage((name, size, bytes, cancelled) async {
      expect(bytes, _bytes);
      await heartbeat.future.timeout(const Duration(seconds: 4));
      expect(cancelled(), isFalse);
      commits.add(name);
      return LinkSavedSong(name, size, 'test-handle');
    });
    var polls = 0;
    final session = await _pc(storage, (request) async {
      switch (request.uri.pathSegments.last) {
        case 'session':
          if (request.method == 'POST') {
            return _json(request, {'id': 'fixture-session'});
          }
          expect(request.uri.queryParameters['receiveReady'], '1');
          if (++polls == 2) {
            request.response.statusCode = 503;
            return _json(request, {
              'error': {'code': 'song_transfer_busy'},
            });
          }
          if (polls == 3) heartbeat.complete();
          return _json(request, {
            'items': [_offer],
          });
        case 'file':
          request.response.contentLength = _bytes.length;
          request.response.add(_bytes);
          return request.response.close();
        case 'ack':
          expect(commits, ['测试.flac']);
          expect(jsonDecode(await utf8.decoder.bind(request).join()), {
            'id': 'offer',
            'success': true,
          });
          request.response.statusCode = 410;
          return _json(request, {
            'error': {'code': 'song_transfer_session_unavailable'},
          });
        default:
          throw StateError('unexpected transfer route');
      }
    });
    final transfer = await session.transfers.open('Phone', receiveReady: true);
    final result = await transfer.receiveToPhone(
      LinkTransferItem.fromJson(_offer),
    );
    expect(result.file.handle, 'test-handle');
    expect(result.acknowledged, isFalse);
    expect(polls, 3);
  });

  test('曲库下载和上传沿用原始字节，下载授权流不携带会话头', () async {
    final storage = _Storage((name, size, bytes, cancelled) async {
      expect(bytes, _bytes);
      expect(cancelled(), isFalse);
      return LinkSavedSong(name, size, 'test-handle');
    });
    final session = await _pc(storage, (request) async {
      switch (request.uri.pathSegments.last) {
        case 'download':
          expect(request.method, 'POST');
          final id = request.uri.queryParameters['id'];
          expect(id, anyOf('test-song', 'generic-file'));
          return _json(request, {
            'name': id == 'generic-file' ? 'audio.mp3' : '测试.flac',
            'url': 'http://advertised.local/echo-link/media/grant',
          });
        case 'grant':
          expect(request.headers.value('x-echo-link-direct'), isNull);
          expect(request.headers.value('authorization'), isNull);
          request.response.contentLength = _bytes.length;
          request.response.add(_bytes);
          return request.response.close();
        case 'upload':
          expect(request.contentLength, _bytes.length);
          expect(
            Uri.decodeComponent(
              request.headers.value('X-ECHO-Link-File-Name')!,
            ),
            '测试.flac',
          );
          expect(await request.expand((chunk) => chunk).toList(), _bytes);
          return _json(request, {'saved': true});
        default:
          throw StateError('unexpected transfer route');
      }
    });
    final named = await session.transfers.downloadToPhone(
      'test-song',
      title: '也有标题',
    );
    expect(named.size, 4);
    expect(named.name, '测试.flac');
    final generic = await session.transfers.downloadToPhone(
      'generic-file',
      title: '测试 / 现场?',
    );
    expect(generic.name, '测试 _ 现场_.mp3');
    expect(generic.size, 4);
    await session.transfers.uploadTrack('test-song');
    expect(storage.source.closed, isTrue);
  });
}

Future<CompanionSession> _pc(
  LinkSongStorage storage,
  Future<void> Function(HttpRequest) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen(handler);
  final session = CompanionSession(
    LinkTarget.parse('http://127.0.0.1:${server.port}'),
    songStorage: storage,
  );
  addTearDown(session.close);
  return session;
}

Future<void> _json(HttpRequest request, Map<String, Object> body) async {
  if (request.method == 'POST' &&
      !request.uri.path.endsWith('/ack') &&
      !request.uri.path.endsWith('/upload')) {
    await request.drain<void>();
  }
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(body));
  await request.response.close();
}

class _Storage implements LinkSongStorage {
  _Storage(this.persist);

  final Future<LinkSavedSong> Function(String, int, List<int>, bool Function())
  persist;
  final source = _Source();

  @override
  Future<LinkSongSource> openTrack(String trackId) async {
    expect(trackId, 'test-song');
    return source;
  }

  @override
  Future<LinkSavedSong> save(
    String name,
    int size,
    Stream<List<int>> bytes, {
    required bool Function() cancelled,
  }) async => persist(
    name,
    size,
    await bytes.expand((chunk) => chunk).toList(),
    cancelled,
  );
}

class _Source implements LinkSongSource {
  bool closed = false;
  @override
  String get name => '测试.flac';
  @override
  int get size => _bytes.length;
  @override
  Stream<List<int>> get bytes => Stream.value(_bytes);
  @override
  Future<void> close() async => closed = true;
}
