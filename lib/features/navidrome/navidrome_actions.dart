import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';
import '../../design/sheet_pull.dart';
import '../../l10n/localization.dart';
import '../broadcast/broadcast_widgets.dart';
import '../cloud/cloud_connection_sheet.dart';
import '../../design/echo_dialog.dart';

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

Future<String?> navidromeName(
  BuildContext context,
  String title, {
  String? original,
}) => showEchoDialog<String>(
  context: context,
  builder: (context) {
    var name = original ?? '';
    void save() {
      if (name.trim().isNotEmpty) Navigator.of(context).pop(name.trim());
    }

    return AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: original,
        maxLength: 256,
        autofocus: true,
        decoration: InputDecoration(
          labelText: context.l10n.name,
          counterText: '',
        ),
        onChanged: (value) => name = value,
        onFieldSubmitted: (_) => save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(onPressed: save, child: Text(context.l10n.save)),
      ],
    );
  },
);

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

Future<String?> pickNavidromePlaylist(
  BuildContext context,
  NavidromeLibrary library,
  CloudSource source,
) => showModalBottomSheet<String>(
  context: context,
  useRootNavigator: true,
  showDragHandle: true,
  sheetAnimationStyle: sheetMotion(context),
  builder: (_) => SheetPullDown(
    child: _PlaylistPicker(library: library, source: source),
  ),
);

class _PlaylistPicker extends StatefulWidget {
  const _PlaylistPicker({required this.library, required this.source});

  final NavidromeLibrary library;
  final CloudSource source;

  @override
  State<_PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends State<_PlaylistPicker> {
  late Future<NavidromePageData> _page = _read(0);
  final _items = <NavidromeRow>[];
  int _offset = 0;

  Future<NavidromePageData> _read(int offset) async {
    final data = await widget.library.page(
      widget.source.id,
      NavidromeView.playlists,
      offset: offset,
    );
    if (mounted) {
      _items.addAll(
        data.entries.where(
          (playlist) =>
              canEditNavidromePlaylist(playlist, widget.source.username),
        ),
      );
    }
    return data;
  }

  void _load(int offset) {
    final page = _read(offset);
    // The request can fail before FutureBuilder subscribes on the next frame.
    page.ignore();
    setState(() {
      _offset = offset;
      _page = page;
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: FutureBuilder<NavidromePageData>(
      future: _page,
      builder: (context, snapshot) {
        final l10n = context.l10n;
        final next = snapshot.data?.nextOffset;
        return ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: const Icon(Icons.add_rounded),
              title: Text(l10n.newPlaylist),
              onTap: () => Navigator.of(context).pop(''),
            ),
            for (final item in _items)
              ListTile(
                title: Text(item.name),
                onTap: () => Navigator.of(context).pop(item.key),
              ),
            if (snapshot.connectionState == ConnectionState.waiting)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (snapshot.hasError)
              BroadcastFeedback(
                cloudError(context, snapshot.error),
                onRetry: () => _load(_offset),
              )
            else if (next != null)
              TextButton(
                onPressed: () => _load(next),
                child: Text(l10n.cloudLoadMore),
              ),
          ],
        );
      },
    ),
  );
}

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
                  onChanged: (value) => name = value,
                ),
                TextFormField(
                  initialValue: initialComment,
                  decoration: InputDecoration(labelText: l10n.parityComment),
                  onChanged: (value) => comment = value,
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
              onPressed: () {
                if (name.trim().isNotEmpty) {
                  Navigator.pop(context, (
                    name: name.trim(),
                    comment: comment.trim(),
                    public: public,
                  ));
                }
              },
              child: Text(l10n.save),
            ),
          ],
        );
      },
    ),
  );
}
