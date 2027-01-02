import 'package:echo_link/echo_link.dart';

import '../../l10n/localization.dart';

/// These are peer catalog codes. The same code must reach playCatalog and
/// subsequent stream pages, including the native order of albums and playlists.
String pcDefaultSort(LinkCatalogKind kind, LinkCatalogParent? parent) =>
    switch ((kind, parent)) {
      (LinkCatalogKind.songs, LinkCatalogParent.album) => 'albumOrder',
      (LinkCatalogKind.songs, LinkCatalogParent.playlist) => 'playlistOrder',
      _ => 'titleAsc',
    };

Map<String, String> pcSortChoices(
  AppLocalizations l,
  LinkCatalogKind kind,
  LinkCatalogParent? parent,
) {
  final choices = <String, String>{};
  void pair(String code, String label, {String? asc, String? desc}) {
    choices[asc ?? '${code}Asc'] = '$label ↑';
    choices[desc ?? '${code}Desc'] = '$label ↓';
  }

  final tracks = kind == LinkCatalogKind.songs || kind == LinkCatalogKind.liked;
  final albums =
      kind == LinkCatalogKind.albums || kind == LinkCatalogKind.likedAlbums;
  final artists = kind == LinkCatalogKind.artists;
  final albumTracks = tracks && parent == LinkCatalogParent.album;
  final playlistTracks = tracks && parent == LinkCatalogParent.playlist;
  if (albumTracks) choices['albumOrder'] = l.pcAlbumOrder;
  if (playlistTracks) choices['playlistOrder'] = l.pcPlaylistOrder;
  if (playlistTracks || kind == LinkCatalogKind.liked) pair('added', l.pcAdded);
  pair('title', tracks ? l.trackTitle : l.name);
  if (tracks || albums) pair('artist', l.artist, asc: 'artist');
  if (albumTracks) {
    choices['filename'] = l.fileName;
    pair('duration', l.duration);
    pair('audioSpec', l.pcAudioSpec);
    pair('bitrate', l.pcBitrate);
    return choices;
  }
  if (tracks) {
    choices['artistAlbum'] = '${l.artist} · ${l.albumTitle}';
    pair('album', l.albumTitle, asc: 'album');
    choices['trackNumber'] = l.trackNumber;
  }
  if (tracks || albums) pair('year', l.releaseYear);
  if (albums || artists || kind == LinkCatalogKind.genres) {
    pair('trackCount', l.numberOfTracks);
  }
  if (artists) pair('albumCount', l.pcAlbumCount);
  if (tracks || albums || artists) {
    pair('duration', l.duration);
    choices['lastPlayed'] = l.libraryRecentPlayback;
    pair('playCount', l.playCount);
    if (albums) pair('albumRating', l.rating);
    if (tracks) pair('bpm', 'BPM');
    if (!artists) pair('audioSpec', l.pcAudioSpec);
    if (tracks) {
      pair('quality', l.audioQuality);
      pair('codec', l.fileFormat);
      pair('bitrate', l.pcBitrate);
    }
  }
  if (tracks || albums || artists || kind == LinkCatalogKind.playlists) {
    pair('created', l.pcCreated);
    if (!artists) pair('fileModified', l.modifiedTime);
    if (kind != LinkCatalogKind.playlists) choices['recent'] = l.pcUpdated;
  }
  return choices;
}
