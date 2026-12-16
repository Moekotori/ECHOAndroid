import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/press_highlight.dart';
import '../../l10n/localization.dart';
import '../library/device_playlist_actions.dart';
import '../library/share_device_audio.dart';
import 'player_controller.dart';
import 'player_options.dart';
import 'player_sheet.dart';
import 'queue_sheet.dart';
import 'signal_path_sheet.dart';

/// 本机曲库里的文件：能收藏、能分享原音频。远端、电台、播客和 Echo Link 曲目不算。
bool playerOwnsFile(PlayerController p) =>
    p.isNative &&
    p.nativeState.linkTrackId == null &&
    !p.isRadio &&
    !p.isPodcast;

/// 整页样式顶栏「更多」打开的操作抽屉：队列、投送、信号路径、播放方式、分享和播放设置。
void showPlayerMoreSheet(
  BuildContext context, {
  required PlayerController player,
  required PlayerOptions options,
  required VoidCallback onCast,
  required VoidCallback onSettings,
}) {
  final track = player.track;
  if (track == null) return;
  final l10n = context.l10n;
  final canMode = !player.isRadio && !player.isPodcast;
  final canShare = playerOwnsFile(player) && !track.id.startsWith('cloud:');
  // 抽屉里点完先收起，再从播放页打开下一张抽屉。
  final page = context;
  VoidCallback then(BuildContext sheet, VoidCallback go) => () {
    Navigator.of(sheet).pop();
    go();
  };
  showPlayerSheet<void>(
    context,
    title: l10n.moreActions,
    builder: (sheet) => ListenableBuilder(
      listenable: player,
      builder: (sheet, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MoreRow(
            label: l10n.playQueue,
            onTap: then(sheet, () => showQueue(page, player)),
          ),
          _MoreRow(
            label: l10n.castToOtherDevices,
            value: options.target.isLocal ? null : options.target.name,
            onTap: then(sheet, onCast),
          ),
          _MoreRow(
            label: l10n.signalPath,
            onTap: then(sheet, () => showSignalPath(page, options)),
          ),
          if (canMode)
            _MoreRow(
              label: l10n.playModeSemantics(
                player.playMode.localizedLabel(l10n),
              ),
              cycles: true,
              onTap: () {
                HapticFeedback.selectionClick();
                player.playMode = player.nextPlayMode;
              },
            ),
          if (canShare)
            _MoreRow(
              label: l10n.shareOriginalAudio,
              onTap: then(sheet, () => shareDeviceAudio(page, track.id)),
            ),
          _MoreRow(
            label: l10n.playbackSettings,
            onTap: then(sheet, onSettings),
          ),
        ],
      ),
    ),
  );
}

/// 当前曲目的收藏状态：只有本机曲库里的歌能收藏，和 Terminal Code 的 `/like` 一致。
/// 不能收藏时 [favorite] 为 null。
mixin TrackFavorite<T extends StatefulWidget> on State<T> {
  bool? favorite;
  String? _favoriteId;
  bool _saving = false;

  bool get canFavorite => _favoriteId != null;

  @override
  void initState() {
    super.initState();
    localCollectionChanges.addListener(_readFavorite);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.of(context);
    final track = player.track;
    final id =
        track == null ||
            !playerOwnsFile(player) ||
            track.id.startsWith('incoming:')
        ? null
        : track.id;
    if (id == _favoriteId) return;
    _favoriteId = id;
    favorite = id == null ? null : false;
    _readFavorite();
  }

  @override
  void dispose() {
    localCollectionChanges.removeListener(_readFavorite);
    super.dispose();
  }

  Future<void> _readFavorite() async {
    final id = _favoriteId;
    if (id == null || _saving) return;
    try {
      final value = await const LocalCollections().isFavorite(id);
      if (mounted && id == _favoriteId && !_saving) {
        setState(() => favorite = value);
      }
    } on Exception {
      // Room 暂时不可用时保留当前显示。
    }
  }

  Future<void> setFavorite(bool value) async {
    final id = _favoriteId;
    if (id == null || _saving || favorite == value) return;
    _saving = true;
    setState(() => favorite = value);
    final saved = await toggleDeviceFavorite(context, id);
    _saving = false;
    if (mounted && id == _favoriteId) {
      setState(() => favorite = saved ?? !value);
    }
  }
}

/// 操作抽屉里的一行。[cycles] 的行点一下就地切换，不收起抽屉。
class _MoreRow extends StatelessWidget {
  const _MoreRow({
    required this.label,
    required this.onTap,
    this.value,
    this.cycles = false,
  });
  final String label;
  final String? value;
  final bool cycles;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      semanticLabel: value == null
          ? label
          : context.l10n.itemSummary(label, value!),
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.only(left: 24, right: 18),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: c.fg),
                ),
              ),
              if (value case final v?) ...[
                const SizedBox(width: 12),
                Text(v, style: TextStyle(fontSize: 14, color: c.fg2)),
              ],
              const SizedBox(width: 4),
              Icon(
                cycles ? Icons.sync_rounded : Icons.chevron_right_rounded,
                size: cycles ? 17 : 20,
                color: c.fg3,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
