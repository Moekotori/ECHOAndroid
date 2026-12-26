import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/sheet_frame.dart';
import '../../l10n/localization.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../library/playlist_picker.dart';

Future<NavidromeOfflinePolicy?> navidromeOfflineOptions(
  BuildContext context,
  NavidromeOfflinePolicy initial,
) {
  var policy = initial;
  final l = context.l10n;
  return showEchoDialog<NavidromeOfflinePolicy>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: Text(l.navidromeOfflineSettings),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.navidromeOfflineWifiOnly),
              value: policy.wifiOnly,
              onChanged: (value) => update(() {
                policy = (wifiOnly: value, favorites: policy.favorites);
              }),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.navidromeOfflineSyncFavorites),
              subtitle: Text(l.navidromeOfflineSyncFavoritesDetail),
              value: policy.favorites,
              onChanged: (value) => update(() {
                policy = (wifiOnly: policy.wifiOnly, favorites: value);
              }),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, policy),
            child: Text(l.save),
          ),
        ],
      ),
    ),
  );
}

Future<bool?> confirmNavidromeDelete(BuildContext context, String name) =>
    showEchoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.navidromeDeletePlaylist),
        content: Text(context.l10n.navidromeDeletePlaylistDetail(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.remove),
          ),
        ],
      ),
    );

String navidromeSortLabel(AppLocalizations l10n, NavidromeSort sort) =>
    switch (sort) {
      NavidromeSort.alphabeticalByName => l10n.navidromeSortAlphabetical,
      NavidromeSort.newest => l10n.navidromeSortNewest,
      NavidromeSort.recent => l10n.navidromeSortRecent,
      NavidromeSort.frequent => l10n.navidromeSortFrequent,
    };

typedef NavidromeSettings = ({int bitRate, bool scrobble});

Future<NavidromeSettings?> navidromeSettings(
  BuildContext context,
  int initialRate,
  bool initialScrobble,
) {
  var bitRate = initialRate;
  var scrobble = initialScrobble;
  return showEchoDialog<NavidromeSettings>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final l10n = context.l10n;
        return AlertDialog(
          title: Text(l10n.navidromePlaybackSettings),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<int>(
                initialValue: bitRate,
                decoration: InputDecoration(
                  labelText: l10n.navidromeStreamQuality,
                ),
                items: [
                  DropdownMenuItem(
                    value: 0,
                    child: Text(l10n.navidromeOriginal),
                  ),
                  for (final rate in [96, 128, 192, 256, 320])
                    DropdownMenuItem(
                      value: rate,
                      child: Text('MP3 · $rate kbps'),
                    ),
                ],
                onChanged: (rate) {
                  if (rate != null) update(() => bitRate = rate);
                },
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                title: Text(l10n.navidromeScrobble),
                contentPadding: EdgeInsets.zero,
                value: scrobble,
                onChanged: (value) => update(() => scrobble = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(
                context,
              ).pop((bitRate: bitRate, scrobble: scrobble)),
              child: Text(l10n.save),
            ),
          ],
        );
      },
    ),
  );
}

bool canEditNavidromePlaylist(NavidromeRow playlist, String username) =>
    !playlist.readOnly &&
    (playlist.owner.isEmpty || playlist.owner == username);

String navidromePlaylistSource(CloudSource source) =>
    source.name.trim().isEmpty ? 'Navidrome' : source.name.trim();

Future<PlaylistDestination?> pickNavidromePlaylist(
  BuildContext context,
  NavidromeLibrary library,
  CloudSource source,
) => showEchoSheet<PlaylistDestination>(
  context,
  builder: (_) => PlaylistPicker.paged(
    pending: 1,
    sourceName: navidromePlaylistSource(source),
    nameLimit: 256,
    errorText: cloudError,
    page: (query, offset) async {
      final data = await library.page(
        source.id,
        NavidromeView.playlists,
        query: query,
        offset: offset,
      );
      return (
        rows: [
          for (final item in data.entries)
            if (canEditNavidromePlaylist(item, source.username))
              PlaylistTarget(
                id: item.key,
                title: item.name,
                count: item.songCount,
                covers: const [],
              ),
        ],
        nextOffset: data.nextOffset,
      );
    },
  ),
);

Future<({String name, String comment, bool public})?> navidromePlaylistOptions(
  BuildContext context,
  String initialName,
  String initialComment,
  bool initialPublic,
) {
  var name = initialName;
  var comment = initialComment;
  var public = initialPublic;
  return showEchoDialog(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) {
        final l10n = context.l10n;
        return AlertDialog(
          title: Text(l10n.playlists),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: initialName,
                  decoration: InputDecoration(labelText: l10n.name),
                  onChanged: (value) => update(() => name = value),
                ),
                TextFormField(
                  initialValue: initialComment,
                  decoration: InputDecoration(labelText: l10n.parityComment),
                  onChanged: (value) => update(() => comment = value),
                ),
                SwitchListTile(
                  value: public,
                  onChanged: (value) => update(() => public = value),
                  title: Text(l10n.parityPublicPlaylist),
                  contentPadding: EdgeInsets.zero,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed:
                  name.trim().isEmpty ||
                      (name.trim() == initialName.trim() &&
                          comment.trim() == initialComment.trim() &&
                          public == initialPublic)
                  ? null
                  : () {
                      if (ModalRoute.isCurrentOf(context) == false) return;
                      Navigator.pop(context, (
                        name: name.trim(),
                        comment: comment.trim(),
                        public: public,
                      ));
                    },
              child: Text(l10n.save),
            ),
          ],
        );
      },
    ),
  );
}
