import '../../l10n/localization.dart';

enum HomeSection {
  greeting,
  recent,
  added,
  frequent,
  mixes,
  week,
  artists,
  playlists,
  forgotten,
  decades,
  quality;

  String get key => 'builtin:$name';

  static const device = [greeting, recent, added, frequent, playlists];
  static const sample = [
    greeting,
    mixes,
    added,
    frequent,
    week,
    artists,
    playlists,
    forgotten,
    decades,
    quality,
  ];

  String label(AppLocalizations l10n) => switch (this) {
    greeting => l10n.homeSectionGreeting,
    recent => l10n.libraryRecentPlayback,
    added => l10n.recentlyAdded,
    frequent => l10n.mostPlayedTracks,
    mixes => l10n.homeSectionMixes,
    week => l10n.homeSectionWeek,
    artists => l10n.mostPlayedArtists,
    playlists => l10n.myPlaylists,
    forgotten => l10n.longTimeNoListen,
    decades => l10n.byDecade,
    quality => l10n.localLibrary,
  };
}
