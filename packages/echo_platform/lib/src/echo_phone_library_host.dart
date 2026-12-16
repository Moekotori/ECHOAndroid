import 'package:echo_link/echo_link.dart';
import 'package:flutter/services.dart';

class EchoPhoneLibraryHost
    implements PhoneLibraryHost, PhoneLibraryRevocations {
  const EchoPhoneLibraryHost();

  static const _channel = MethodChannel('app.echo.platform/link/phone-library');
  static final _revoked = const EventChannel(
    'app.echo.platform/link/phone-library/revoked',
  ).receiveBroadcastStream().cast<String>();

  @override
  Stream<String> get revocations => _revoked;

  @override
  Future<PhoneLibraryPublication> start(
    Uri peer, {
    required int listenPort,
  }) async {
    final reply = await _channel.invokeMapMethod<String, Object?>('start', {
      'peerHost': peer.host,
      'peerPort': peer.port,
      'listenPort': listenPort,
    });
    return PhoneLibraryPublication(
      reply!['sessionId'] as String,
      Uri.parse(reply['baseUrl'] as String),
      reply['token'] as String,
    );
  }

  @override
  Future<void> renew(String sessionId) =>
      _channel.invokeMethod<void>('renew', {'sessionId': sessionId});

  @override
  Future<List<PhoneLibraryTrack>> tracks(
    String sessionId,
    List<String> trackIds,
  ) async {
    final reply = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'tracks',
      {'sessionId': sessionId, 'trackIds': trackIds},
    );
    return reply!
        .map((row) {
          final range = (row['sourceRange'] as Map?)?.cast<String, dynamic>();
          return PhoneLibraryTrack(
            id: row['id'] as String,
            title: row['title'] as String,
            artist: row['artist'] as String,
            album: row['album'] as String?,
            durationMs: row['durationMs'] as int,
            hasArtwork: row['hasArtwork'] == true,
            audio: (row['audio'] as Map?)?.cast<String, dynamic>(),
            sourceRange: range == null ? null : LinkSourceRange.fromJson(range),
          );
        })
        .toList(growable: false);
  }

  @override
  Future<void> stop(String sessionId) =>
      _channel.invokeMethod<void>('stop', {'sessionId': sessionId});
}
