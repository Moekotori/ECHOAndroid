import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/icon_button.dart';
import '../../design/pressable.dart';
import '../../l10n/localization.dart';

/// 本机曲库的多选入口和歌单操作都直接显示文字。
class TrackSelectionButton extends StatelessWidget {
  const TrackSelectionButton({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        alignment: Alignment.center,
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: onTap == null ? c.fg3 : c.fg,
          ),
        ),
      ),
    );
  }
}

class DeviceTrackSelectionBar extends StatelessWidget {
  const DeviceTrackSelectionBar({
    super.key,
    required this.count,
    required this.onAdd,
    required this.onRemove,
    required this.onEdit,
    required this.onCancel,
    this.onSelectAll,
    this.onMove,
    this.allSelected = false,
    this.busy = false,
  });

  final int count;
  final VoidCallback onAdd, onEdit, onCancel;
  final VoidCallback? onRemove, onSelectAll, onMove;
  final bool allSelected, busy;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    final add = TrackSelectionButton(
      label: l.addToPlaylist,
      onTap: count == 0 ? null : onAdd,
    );
    return AbsorbPointer(
      absorbing: busy,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 8, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l.playlistSelectedCount(count),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                ),
                if (onSelectAll != null)
                  Flexible(
                    child: TrackSelectionButton(
                      label: allSelected
                          ? l.playlistClearSelection
                          : l.playlistSelectAll,
                      onTap: onSelectAll,
                    ),
                  ),
                if (onRemove == null) Flexible(child: add),
                Semantics(
                  label: l.editTags,
                  button: true,
                  enabled: count > 0,
                  onTap: count == 0 ? null : onEdit,
                  excludeSemantics: true,
                  child: TrackSelectionButton(
                    label: l.editTagsShort,
                    onTap: count == 0 ? null : onEdit,
                  ),
                ),
                EchoIconButton(
                  icon: Icons.close_rounded,
                  label: l.cancel,
                  iconSize: 22,
                  onTap: onCancel,
                ),
              ],
            ),
            if (onRemove != null)
              Row(
                children: [
                  Expanded(child: add),
                  if (onMove != null)
                    Expanded(
                      child: TrackSelectionButton(
                        label: l.playlistMoveTo,
                        onTap: count == 0 ? null : onMove,
                      ),
                    ),
                  Expanded(
                    child: TrackSelectionButton(
                      label: l.libraryRemoveFromPlaylist,
                      onTap: count == 0 ? null : onRemove,
                    ),
                  ),
                ],
              ),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }
}
