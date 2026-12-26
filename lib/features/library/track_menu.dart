import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/echo_haptics.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/sheet_frame.dart';
import '../../design/sheet_pull.dart';
import '../../design/icon_button.dart';
import '../../design/toast.dart';
import '../connect/connected_device.dart';
import '../connect/pc_playback_route.dart';
import '../player/player_controller.dart';
import '../tag_editor/tag_editor_host.dart';
import '../tag_editor/tag_draft.dart';
import '../tag_editor/tag_edit_error.dart';
import '../tag_editor/tag_editor_page.dart';
import 'album_page.dart';
import 'device_album_catalog.dart';
import 'device_playlist_actions.dart';
import 'track_rating.dart';
import 'track_playlists.dart';
import 'package:echo_platform/echo_platform.dart' show LocalCollections;
import 'artist_page.dart';
import 'format_badge.dart';
import 'track.dart';
import 'track_details.dart';
import '../../l10n/localization.dart';

enum _Action {
  next,
  queue,
  favorite,
  playlist,
  memberships,
  album,
  artist,
  swapOutput,
  removeFromPlaylist,
  sendTrack,
  shareOriginal,
  castTrack,
  editTags,
  versions,
  hide,
  rating,
}

/// 曲目「更多」菜单：贴底通栏的轻抽屉。顶部一行曲目信息与收藏，下面是单列操作，
/// 最高约六成屏，操作多了在抽屉内滚动。
///
/// [catalog] 为空时不提供前往专辑、艺人。
/// 已经在专辑或艺人页里时用 [inAlbum]、[inArtist] 隐去重复的跳转。
Future<void> showTrackMenu(
  BuildContext context, {
  required Track track,
  required LibrarySource source,
  LibraryCatalog? catalog,
  Future<void> Function()? onFavorite,
  Future<void> Function()? onPlaylist,
  Future<void> Function()? onRemoveFromPlaylist,
  Future<void> Function()? onSendTrack,
  Future<void> Function()? onShare,
  Future<void> Function()? onCastTrack,
  Future<void> Function()? onVersions,
  Future<void> Function()? onHide,
  bool inAlbum = false,
  bool inArtist = false,
}) async {
  EchoHaptics.selectionClick(context);
  final c = EchoColors.of(context);
  final device = ConnectedDevice.of(context);
  final onPc = playsOnPc(context, source.kind);
  final canSwap = source.kind == SourceKind.pc && device.controller != null;
  final tags = source.kind == SourceKind.device
      ? TagEditorHost.maybeOf(context)
      : null;
  final local = catalog is DeviceAlbumCatalog && !track.id.startsWith('file:');
  // The artist page keeps a snapshot, so refresh the heart when its menu opens.
  final readFavorite = local && onFavorite == null
      ? const LocalCollections()
            .isFavorite(track.id)
            .onError<Exception>((_, _) => track.favorite)
      : null;
  final action = await showModalBottomSheet<_Action>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: const Color(0x00000000),
    elevation: 0,
    barrierColor: c.isDark ? const Color(0x85000000) : const Color(0x4D14141E),
    sheetAnimationStyle: sheetMotion(context),
    builder: (_) => SheetPullDown(
      child: _TrackMenu(
        track: track,
        readFavorite: readFavorite,
        canRemove: onRemoveFromPlaylist != null,
        canSend: onSendTrack != null,
        canShare: onShare != null,
        canCast: onCastTrack != null,
        canEditTags: tags != null && !track.id.startsWith('file:'),
        canVersions: onVersions != null,
        canHide: onHide != null,
        canRate: local,
        canShowPlaylists: catalog is DeviceAlbumCatalog,
        source: source,
        queueable: !onPc,
        album: catalog != null && !inAlbum && track.album.isNotEmpty,
        artist: catalog != null && !inArtist && track.artist.isNotEmpty,
        swapLabel: !canSwap
            ? null
            : onPc
            ? context.l10n.switchPlaybackToPhone
            : context.l10n.playOnNamedDevice(
                device.name ?? context.l10n.computer,
              ),
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  final player = PlayerScope.read(context);
  switch (action) {
    case _Action.next:
      final idle = player.track == null;
      player.enqueue(track, next: true);
      showEchoToast(
        context,
        idle
            ? context.l10n.loadedTrack(track.title)
            : context.l10n.willPlayNext,
      );
    case _Action.queue:
      final idle = player.track == null;
      player.enqueue(track, next: false);
      showEchoToast(
        context,
        idle
            ? context.l10n.loadedTrack(track.title)
            : context.l10n.addedToQueue,
      );
    case _Action.favorite:
      if (onFavorite != null) {
        await onFavorite();
      } else if (local) {
        await toggleDeviceFavorite(context, track.id);
      } else {
        showEchoToast(context, context.l10n.favoriteFeatureUnavailable);
      }
    case _Action.playlist:
      if (onPlaylist != null) {
        await onPlaylist();
      } else if (local) {
        await chooseDevicePlaylist(context, [track.id]);
      } else {
        showEchoToast(context, context.l10n.addToPlaylistUnavailable);
      }
    case _Action.memberships:
      if (catalog is DeviceAlbumCatalog) {
        await showTrackPlaylists(context, catalog.library, track);
      }
    case _Action.removeFromPlaylist:
      // 移除时那一行会收起，等菜单退完再开始，免得被挡住。
      await afterSheetCloses(context);
      if (!context.mounted) return;
      await onRemoveFromPlaylist!();
    case _Action.sendTrack:
      await onSendTrack!();
    case _Action.shareOriginal:
      await onShare!();
    case _Action.castTrack:
      await onCastTrack!();
    case _Action.hide:
      await onHide!();
    case _Action.rating:
      await editTrackRating(context, track);
    case _Action.versions:
      await onVersions!();
    case _Action.editTags:
      TagValues? values;
      try {
        values = await tags!.read(track);
      } on Exception catch (error) {
        if (context.mounted) {
          showEchoToast(context, tagEditError(context.l10n, error));
        }
        return;
      }
      if (!context.mounted) return;
      if (values == null) {
        showEchoToast(context, context.l10n.tagFileReadOnly);
        return;
      }
      final saved = await openTagEditor(
        context,
        track: track,
        values: values,
        target: TagEditorHost.targetFor(track),
        onSave: (draft) => tags.save(track, draft),
        genres: tags.genres,
        pickCover: tags.pickCover,
        pickLyrics: tags.pickLyrics,
      );
      if (saved && context.mounted) {
        showEchoToast(context, context.l10n.tagSaved);
      }
    case _Action.album:
      openAlbum(
        context,
        catalog: catalog!,
        source: source,
        album: Album(
          id: track.albumId,
          title: track.album,
          artist: local ? track.albumArtist ?? track.artist : track.artist,
          lead: track,
        ),
      );
    case _Action.artist:
      openArtistNamed(
        context,
        catalog: catalog!,
        source: source,
        name: track.artist,
      );
    case _Action.swapOutput:
      if (onPc) {
        player.play(track);
      } else {
        playOnPcNow(context, track);
      }
  }
}

class _TrackMenu extends StatefulWidget {
  const _TrackMenu({
    required this.track,
    required this.readFavorite,
    required this.source,
    required this.queueable,
    required this.album,
    required this.artist,
    required this.swapLabel,
    required this.canRemove,
    required this.canSend,
    required this.canShare,
    required this.canCast,
    required this.canEditTags,
    required this.canVersions,
    required this.canHide,
    required this.canRate,
    required this.canShowPlaylists,
  });

  final Track track;
  final LibrarySource source;
  final Future<bool>? readFavorite;
  final bool queueable, album, artist, canRemove, canSend, canCast, canShare;
  final bool canEditTags, canVersions, canHide, canRate, canShowPlaylists;
  final String? swapLabel;

  @override
  State<_TrackMenu> createState() => _TrackMenuState();
}

class _TrackMenuState extends State<_TrackMenu>
    with SingleTickerProviderStateMixin {
  bool _details = false;

  /// 曲目信息在抽屉滑入后就预先建好、高度为零地挂着，点开时不必现建十几行
  /// 可选文字；收起时内容留在原处随高度一起淡出，不会先消失再缩。
  bool _detailsBuilt = false;
  final _scroll = ScrollController();
  late final _reveal = AnimationController(vsync: this)
    ..addListener(_followReveal);
  late final _size = CurvedAnimation(
    parent: _reveal,
    curve: Motion.emphasized,
    reverseCurve: Motion.emphasized.flipped,
  );

  /// 先让出一点空间再淡入；收起时前半段就淡完。
  late final _fade = CurvedAnimation(
    parent: _reveal,
    curve: const Interval(.25, 1, curve: Curves.easeOut),
    reverseCurve: const Interval(.5, 1, curve: Curves.easeIn),
  );
  Animation<double>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reveal.duration = Motion.of(context, Motion.medium);
    final route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeStatusListener(_onRouteStatus);
    _route = route;
    if (route == null || route.isCompleted) {
      _detailsBuilt = true;
    } else {
      route.addStatusListener(_onRouteStatus);
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || _detailsBuilt) return;
    _route?.removeStatusListener(_onRouteStatus);
    if (mounted) setState(() => _detailsBuilt = true);
  }

  /// 抽屉长到上限后改在内部滚动；展开时跟住底部，新露出的信息始终在视野里。
  void _followReveal() {
    if (_reveal.status != AnimationStatus.forward || !_scroll.hasClients) {
      return;
    }
    final p = _scroll.position;
    if (p.maxScrollExtent > p.pixels) p.jumpTo(p.maxScrollExtent);
  }

  void _toggleDetails() {
    EchoHaptics.selectionClick(context);
    setState(() {
      _details = !_details;
      _detailsBuilt = true;
    });
    if (_details) {
      _reveal.forward().whenCompleteOrCancel(() {
        // 最后一帧的增长在布局后才知道，补齐到底。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_details || !_scroll.hasClients) return;
          final p = _scroll.position;
          if (p.maxScrollExtent > p.pixels) p.jumpTo(p.maxScrollExtent);
        });
      });
    } else {
      _reveal.reverse();
    }
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_onRouteStatus);
    _size.dispose();
    _fade.dispose();
    _reveal.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pick(_Action a) {
    EchoHaptics.selectionClick(context);
    Navigator.of(context).pop(a);
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final mq = MediaQuery.of(context);
    final t = widget.track;
    const top = BorderRadius.vertical(top: Radius.circular(22));
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: mq.size.height * .62),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.isDark ? const Color(0xFF1D1D23) : const Color(0xFFFFFFFF),
          borderRadius: top,
        ),
        child: ClipRRect(
          borderRadius: top,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.hair,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              FutureBuilder<bool>(
                future: widget.readFavorite,
                initialData: t.favorite,
                builder: (context, snapshot) => _Header(
                  favorite: snapshot.data ?? t.favorite,
                  track: t,
                  source: widget.source,
                  onFavorite: t.id.startsWith('file:')
                      ? null
                      : () => _pick(_Action.favorite),
                ),
              ),
              Container(height: .5, color: c.line),
              Flexible(
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: EdgeInsets.only(
                    top: 4,
                    bottom: mq.padding.bottom + 8,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.queueable) ...[
                        _Row(
                          icon: Icons.playlist_play_rounded,
                          label: context.l10n.playNext,
                          onTap: () => _pick(_Action.next),
                        ),
                        _Row(
                          icon: Icons.queue_music_rounded,
                          label: context.l10n.addToQueue,
                          onTap: () => _pick(_Action.queue),
                        ),
                      ],
                      if (!t.id.startsWith('file:'))
                        _Row(
                          icon: Icons.playlist_add_rounded,
                          label: context.l10n.addToPlaylist,
                          onTap: () => _pick(_Action.playlist),
                        ),
                      if (widget.canRemove)
                        _Row(
                          icon: Icons.playlist_remove,
                          label: context.l10n.libraryRemoveFromPlaylist,
                          onTap: () => _pick(_Action.removeFromPlaylist),
                        ),
                      if (widget.canShowPlaylists)
                        _Row(
                          icon: Icons.library_music_outlined,
                          label: context.l10n.playlistMembership,
                          onTap: () => _pick(_Action.memberships),
                        ),
                      if (widget.canShare)
                        _Row(
                          icon: Icons.share_outlined,
                          label: context.l10n.shareOriginalAudio,
                          onTap: () => _pick(_Action.shareOriginal),
                        ),
                      if (widget.canSend)
                        _Row(
                          icon: Icons.upload,
                          label: context.l10n.linkSendTrack,
                          onTap: () => _pick(_Action.sendTrack),
                        ),
                      if (widget.canCast)
                        _Row(
                          icon: Icons.cast,
                          label: context.l10n.linkCastTrack,
                          onTap: () => _pick(_Action.castTrack),
                        ),
                      if (widget.swapLabel case final label?)
                        _Row(
                          icon: widget.queueable
                              ? Icons.desktop_windows_outlined
                              : Icons.smartphone_rounded,
                          label: label,
                          onTap: () => _pick(_Action.swapOutput),
                        ),
                      if (widget.album)
                        _Row(
                          icon: Icons.album_outlined,
                          label: context.l10n.goToAlbum,
                          detail: t.album,
                          onTap: () => _pick(_Action.album),
                        ),
                      if (widget.artist)
                        _Row(
                          icon: Icons.person_outline_rounded,
                          label: context.l10n.goToArtist,
                          detail: t.artist,
                          onTap: () => _pick(_Action.artist),
                        ),
                      if (widget.canVersions)
                        _Row(
                          icon: Icons.layers_outlined,
                          label: context.l10n.libraryVersions,
                          onTap: () => _pick(_Action.versions),
                        ),
                      if (widget.canRate)
                        _Row(
                          icon: Icons.star_outline_rounded,
                          label: context.l10n.rating,
                          onTap: () => _pick(_Action.rating),
                        ),
                      if (widget.canHide)
                        _Row(
                          icon: Icons.visibility_off_outlined,
                          label: context.l10n.hideTrack,
                          onTap: () => _pick(_Action.hide),
                        ),
                      if (widget.canEditTags)
                        _Row(
                          icon: Icons.edit_note_rounded,
                          label: context.l10n.editTags,
                          onTap: () => _pick(_Action.editTags),
                        ),
                      _Row(
                        icon: Icons.info_outline_rounded,
                        label: context.l10n.trackInfo,
                        expanded: _details,
                        onTap: _toggleDetails,
                      ),
                      if (_detailsBuilt)
                        SizeTransition(
                          sizeFactor: _size,
                          alignment: Alignment.topCenter,
                          child: FadeTransition(
                            opacity: _fade,
                            child: IgnorePointer(
                              ignoring: !_details,
                              child: ExcludeSemantics(
                                excluding: !_details,
                                child: RepaintBoundary(
                                  child: _Details(
                                    track: t,
                                    source: widget.source,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一行曲目信息：小封面、标题、格式与艺人专辑，右侧收藏。
class _Header extends StatelessWidget {
  const _Header({
    required this.favorite,
    required this.track,
    required this.source,
    required this.onFavorite,
  });
  final Track track;
  final LibrarySource source;
  final VoidCallback? onFavorite;
  final bool favorite;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final byline = [
      track.artist,
      track.album,
    ].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 12),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 44,
            child: CoverImage(track.cover, radius: 8),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    height: 21 / 15.5,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    FormatBadge(track.quality),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        byline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: c.fg2),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (onFavorite != null)
            EchoIconButton(
              icon: favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: favorite ? context.l10n.unfavorite : context.l10n.favorite,
              onTap: onFavorite!,
              size: 44,
              iconSize: 22,
              color: favorite ? c.fg : c.fg2,
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.expanded,
  });
  final IconData icon;
  final String label;
  final String? detail;

  /// 非空时是展开行，右侧显示可翻转的箭头。
  final bool? expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: detail == null ? label : '$label，$detail',
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Icon(icon, size: 21, color: c.fg2),
              const SizedBox(width: 16),
              Text(label, style: TextStyle(fontSize: 15, color: c.fg)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  detail ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(fontSize: 13, color: c.fg3),
                ),
              ),
              if (expanded case final open?)
                AnimatedRotation(
                  turns: open ? .5 : 0,
                  duration: Motion.of(context, Motion.medium),
                  curve: Motion.emphasized,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: c.fg3,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 展开的曲目信息：与操作文字左对齐的两列，只列标签里确实有的字段。
class _Details extends StatelessWidget {
  const _Details({required this.track, required this.source});
  final Track track;
  final LibrarySource source;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(57, 0, 20, 8),
    child: DetailTable(
      rows: trackDetailRows(context.l10n, track, source: source),
    ),
  );
}
