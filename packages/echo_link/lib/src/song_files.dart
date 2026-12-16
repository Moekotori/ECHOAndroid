/// A completed platform file. The handle is opaque to Echo Link.
class LinkSavedSong {
  const LinkSavedSong(this.name, this.size, this.handle);

  final String name, handle;
  final int size;
}

class LinkReceivedSong {
  const LinkReceivedSong(this.file, {required this.acknowledged});

  final LinkSavedSong file;
  final bool acknowledged;
}

abstract interface class LinkSongSource {
  String get name;
  int get size;
  Stream<List<int>> get bytes;
  Future<void> close();
}

abstract interface class LinkSongStorage {
  Future<LinkSongSource> openTrack(String trackId);

  /// Publish only when the exact number of bytes has been durably written.
  Future<LinkSavedSong> save(
    String name,
    int size,
    Stream<List<int>> bytes, {
    required bool Function() cancelled,
  });
}
