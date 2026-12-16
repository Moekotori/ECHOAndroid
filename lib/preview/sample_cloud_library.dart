import 'package:echo_platform/echo_platform.dart';

class SampleCloudLibrary implements CloudLibrary {
  final _sources = [
    const CloudSource(
      id: 'preview-navidrome',
      provider: CloudProvider.navidrome,
      name: 'Demo Navidrome',
      endpoint: 'https://music.example.com/',
      username: 'demo',
    ),
    const CloudSource(
      id: 'dav',
      provider: CloudProvider.webDav,
      name: 'cloud.example.com',
      endpoint: 'https://cloud.example.com/dav/',
    ),
  ];

  @override
  Future<CloudSources> sources() async => CloudSources(
    entries: List.unmodifiable(_sources),
    available: CloudProvider.values.toSet(),
  );

  @override
  Future<void> loginWithPassword(
    CloudProvider provider, {
    required String address,
    required String username,
    required String password,
    required bool save,
  }) async {
    final uri = Uri.parse(
      provider == CloudProvider.navidrome && !address.contains('://')
          ? 'http://$address'
          : address,
    );
    if (uri.host.isEmpty) throw const FormatException();
    if (!save) return;
    _sources.removeWhere((source) => source.endpoint == address);
    _sources.add(
      CloudSource(
        id: address,
        provider: provider,
        name: uri.host,
        endpoint: address,
        username: username,
      ),
    );
  }

  @override
  Future<void> connect(CloudProvider provider) async {
    _sources.add(CloudSource(id: provider.name, provider: provider));
  }

  @override
  Future<CloudDirectoryPageData> browse(
    CloudSource source, {
    String? folder,
    String? cursor,
  }) async => CloudDirectoryPageData([
    if (folder == null) const CloudEntry(key: 'albums', name: 'Albums'),
    for (final (index, title) in [
      'Blue in Green',
      'So What',
      'All Blues',
    ].indexed)
      CloudEntry(
        key: 'track-$index',
        name: '$title.flac',
        title: title,
        trackId: 'cloud:${source.id}:${folder ?? 'root'}:$index',
        artist: 'Miles Davis',
        album: 'Kind of Blue',
        duration: const Duration(minutes: 5, seconds: 37),
      ),
  ]);

  @override
  Future<void> remove(CloudSource source) async {
    _sources.remove(source);
  }
}
