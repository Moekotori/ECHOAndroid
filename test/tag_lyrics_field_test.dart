import 'package:echo_mobile/design/colors.dart';
import 'package:echo_mobile/design/toast.dart';
import 'package:echo_mobile/features/tag_editor/tag_draft.dart';
import 'package:echo_mobile/features/tag_editor/tag_fields.dart';
import 'package:echo_mobile/features/tag_editor/tag_lyrics_field.dart';
import 'package:echo_mobile/l10n/localization.dart';
import 'package:echo_mobile/preview/sample_lyrics_formats.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<TagDraft> pump(
    WidgetTester tester,
    String lyrics, {
    String? imported,
  }) async {
    final draft = TagDraft(
      TagValues({
        TagField.title: 't',
        TagField.artist: 'a',
        TagField.lyrics: lyrics,
      }),
      target: TagWriteTarget.file,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: const [EchoColors.light]),
        home: Scaffold(
          body: SingleChildScrollView(
            child: TagLyricsField(
              draft: draft,
              accent: const Color(0xFF6040C0),
              hue: 260,
              duration: const Duration(minutes: 1),
              pickLyrics: (_) async => (
                name: '晚班车.ttml',
                text: imported ?? sampleLyricsFiles['晚班车.ttml']!,
              ),
            ),
          ),
        ),
      ),
    );
    return draft;
  }

  testWidgets('导入另一种格式后重新识别并预览', (tester) async {
    final draft = await pump(tester, sampleLyricsFiles['晚班车.lrc']!);
    expect(find.text('LRC'), findsOneWidget);
    expect(find.text('双语'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('导入歌词文件'));
    await tester.pumpAndSettle();

    expect(draft.changed(TagField.lyrics), isTrue);
    expect(find.text('TTML'), findsOneWidget);
    expect(find.text('逐字'), findsOneWidget);
    expect(find.text('8 行'), findsOneWidget);
  });

  testWidgets('超长歌词导入后提示并阻止保存，可缩短到写入上限', (tester) async {
    final atLimit = '词' * LocalTrackTags.maxLyricsLength;
    final draft = await pump(tester, '', imported: '${atLimit}词');

    await tester.tap(find.bySemanticsLabel('导入歌词文件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('262,144'), findsOneWidget);
    expect(draft.canSave, isFalse);
    expect(draft[TagField.lyrics].length, LocalTrackTags.maxLyricsLength + 1);

    draft.set(TagField.lyrics, atLimit);
    expect(draft.canSave, isTrue);
  });

  testWidgets('全屏编辑原文时状态跟着更新，解析失败给出说明，完成后写回草稿', (tester) async {
    final draft = await pump(tester, '');
    await tester.tap(find.bySemanticsLabel('编辑歌词'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '[00:01.00]灯亮了');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('LRC'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '<tt><p begin="1s">x');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('TTML'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '<!DOCTYPE x><tt></tt>');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('无法解析'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '[00:01.00]灯亮了');
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(draft[TagField.lyrics], '[00:01.00]灯亮了');
    expect(find.text('LRC'), findsOneWidget);
  });

  testWidgets('选流派：输入新流派或挑已有的，可以清除', (tester) async {
    final draft = TagDraft(
      TagValues({TagField.genre: '民谣'}),
      target: TagWriteTarget.file,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: const [EchoColors.light]),
        home: Scaffold(
          body: TagGenreRow(
            draft: draft,
            accent: const Color(0xFF6040C0),
            genres: const ['民谣', '摇滚', '爵士'],
          ),
        ),
      ),
    );
    await tester.tap(find.text('民谣'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('爵士'));
    await tester.pumpAndSettle();
    expect(draft[TagField.genre], '爵士');

    await tester.tap(find.text('爵士'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '后摇');
    await tester.pump();
    await tester.tap(find.text('使用「后摇」'));
    await tester.pumpAndSettle();
    expect(draft[TagField.genre], '后摇');

    await tester.tap(find.text('后摇'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除流派'));
    await tester.pumpAndSettle();
    expect(draft[TagField.genre], '');
  });

  testWidgets('无法解析或没有歌词行时，预览给出说明并能切到原文', (tester) async {
    await pump(tester, '<!DOCTYPE x><tt></tt>');
    expect(find.text('这份歌词无法解析，保存时原文照常写入。'), findsWidgets);
    await tester.tap(find.text('查看原文'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, '[ti:只有标签]');
    await tester.pumpAndSettle();
    expect(find.text('没有识别到歌词行，可以看看原文。'), findsOneWidget);
  });

  testWidgets('导入失败给出提示，草稿不变', (tester) async {
    final draft = TagDraft(
      TagValues({TagField.lyrics: '[00:01.00]原样'}),
      target: TagWriteTarget.file,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: ThemeData(extensions: const [EchoColors.light]),
        home: ToastHost(
          bottom: 24,
          child: Scaffold(
            body: SingleChildScrollView(
              child: TagLyricsField(
                draft: draft,
                accent: const Color(0xFF6040C0),
                hue: 260,
                duration: const Duration(minutes: 1),
                pickLyrics: (_) async => throw Exception('denied'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('导入歌词文件'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('操作失败，请重试'), findsOneWidget);
    expect(draft.changed(TagField.lyrics), isFalse);
    await tester.pump(const Duration(seconds: 4));
  });
}
