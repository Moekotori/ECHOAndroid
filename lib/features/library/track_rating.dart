import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_dialog.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_actions.dart';
import 'track.dart';

Future<void> editTrackRating(BuildContext context, Track track) async {
  final l = context.l10n;
  const tools = LocalLibraryTools();
  try {
    final current = await tools.rating(track.id) ?? track.rating;
    if (!context.mounted) return;
    final picked = await showEchoDialog<int>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.rating),
        content: Wrap(
          alignment: WrapAlignment.center,
          children: [
            for (var n = 1; n <= 5; n++)
              IconButton(
                tooltip: l.trackRatingStars(n),
                icon: Icon(
                  n <= current
                      ? Icons.star_rounded
                      : Icons.star_outline_rounded,
                ),
                onPressed: () => Navigator.pop(dialog, n),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, -1),
            child: Text(l.ratingFromFile),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, 0),
            child: Text(l.clearTrackRating),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l.cancel),
          ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    final rating = await tools.setRating(track.id, picked < 0 ? null : picked);
    localCollectionChanges.value++;
    if (context.mounted) {
      showEchoToast(
        context,
        rating == 0 ? l.trackUnrated : l.trackRatingStars(rating),
      );
    }
  } on Exception {
    if (context.mounted) showEchoToast(context, l.libraryActionFailed);
  }
}
