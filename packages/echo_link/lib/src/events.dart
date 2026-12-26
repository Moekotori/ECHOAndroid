import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'playback.dart';
import 'transport.dart';

class LinkPlaybackEvent {
  const LinkPlaybackEvent(this.type, this.playback, {this.playlistScope});

  final String type;
  final RemotePlayback playback;
  final Map<String, dynamic>? playlistScope;
}

Stream<LinkPlaybackEvent> linkEvents(
  LinkTransport transport,
  String device,
  Future<void> cancel,
) async* {
  final ticket = await transport.json(
    'POST',
    '/echo-link/v2/events/ticket',
    abort: cancel,
  );
  final key = ticket['ticket'];
  final url = ticket['eventsUrl'];
  final zone = transport.activeZone == 1 ? '' : '&zone=${transport.activeZone}';
  if (key is! String ||
      !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(key) ||
      url != '/echo-link/v2/events?ticket=$key$zone') {
    throw const FormatException('电脑返回了无效的事件票据');
  }
  final abort = Completer<void>();
  final request = http.AbortableRequest(
    'GET',
    transport.endpoint('/echo-link/v2/events', {'ticket': key}),
    abortTrigger: Future.any([cancel, abort.future]),
  )..headers['Accept'] = 'text/event-stream';
  transport.prepare(request, authenticated: false);
  final deadline = Timer(LinkTransport.readTimeout, () => abort.complete());
  try {
    final response = await transport.send(request);
    if (response.statusCode != 200) {
      await transport.readJson(response);
      throw transport.responseError(response.statusCode);
    }
    if (response.headers['content-type']?.split(';').first.trim() !=
        'text/event-stream') {
      throw const FormatException('电脑返回了无效的事件流');
    }
    deadline.cancel();
    yield* _decodeEvents(response, device);
  } finally {
    deadline.cancel();
    if (!abort.isCompleted) abort.complete();
  }
}

Stream<LinkPlaybackEvent> _decodeEvents(
  http.StreamedResponse response,
  String device,
) async* {
  var data = StringBuffer();
  await for (final line in _lines(
    utf8.decoder.bind(response.stream.timeout(const Duration(seconds: 45))),
  )) {
    if (line.startsWith('data:')) {
      if (data.length + line.length > 128 * 1024) {
        throw const FormatException('Echo Link 事件过大');
      }
      final field = line.substring(5);
      data.writeln(field.startsWith(' ') ? field.substring(1) : field);
    } else if (line.isEmpty && data.isNotEmpty) {
      final value = jsonDecode(data.toString());
      data = StringBuffer();
      if (value case {
        'type': String type,
        'snapshot': Map<String, dynamic> snapshot,
      }) {
        yield LinkPlaybackEvent(
          type,
          RemotePlayback.fromSnapshot(device, snapshot),
          playlistScope: value['playlistScope'] as Map<String, dynamic>?,
        );
      }
    }
  }
}

Stream<String> _lines(Stream<String> chunks) async* {
  var line = StringBuffer();
  await for (final chunk in chunks) {
    var start = 0;
    while (start < chunk.length) {
      final newline = chunk.indexOf('\n', start);
      final end = newline < 0 ? chunk.length : newline;
      if (line.length + end - start > 128 * 1024) {
        throw const FormatException('Echo Link 事件过大');
      }
      line.write(chunk.substring(start, end));
      if (newline < 0) break;
      final text = line.toString();
      line = StringBuffer();
      yield text.endsWith('\r') ? text.substring(0, text.length - 1) : text;
      start = end + 1;
    }
  }
}
