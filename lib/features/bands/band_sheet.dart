import 'package:material_ui/material_ui.dart';

import '../../design/sheet_frame.dart';

/// Put the ink surface above the sheet's glass, and scroll the rows beneath
/// the heading even on a short screen or at a large text scale.
Future<T?> showBandSheet<T>(
  BuildContext context, {
  required String title,
  String? note,
  Widget? leading,
  Widget? action,
  required List<Widget> Function(BuildContext) rows,
}) => showEchoSheet<T>(
  context,
  builder: (sheet) => SheetFrame(
    title: title,
    note: note,
    leading: leading,
    action: action,
    children: [
      Flexible(
        child: Material(
          type: MaterialType.transparency,
          child: ListTileTheme(
            data: ListTileTheme.of(sheet).copyWith(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            ),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: rows(sheet),
            ),
          ),
        ),
      ),
    ],
  ),
);
