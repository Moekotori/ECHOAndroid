import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/morph_tabs.dart';
import 'package:echo_mobile/design/theme.dart';

Widget _host(int index, ValueChanged<int> onChanged) => MaterialApp(
  theme: echoTheme(Brightness.light, palette: EchoColors.light),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: 260,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: MorphTabs(
                  labels: const [
                    'Tracks',
                    'Playlists',
                    'Albums',
                    'Artists',
                    'Folders',
                  ],
                  index: index,
                  onChanged: onChanged,
                ),
              ),
            ),
            const SizedBox(width: 40),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('标签放不下时横向滑动，选中项滚进视野而不是溢出', (tester) async {
    var index = 0;
    late StateSetter set;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          set = setState;
          return _host(index, (i) => setState(() => index = i));
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final scroll = tester.widget<SingleChildScrollView>(
      find.descendant(
        of: find.byType(MorphTabs),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    final position = scroll.controller!.position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, 0);

    set(() => index = 4);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(position.pixels, position.maxScrollExtent);

    final viewport = tester.getRect(find.byType(SingleChildScrollView));
    final last = tester.getRect(find.text('Folders'));
    expect(viewport.contains(last.center), isTrue);
  });
}
