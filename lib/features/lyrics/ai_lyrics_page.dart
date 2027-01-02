import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_dialog.dart';
import '../../design/echo_switch.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/library_care_page.dart';
import '../settings/settings_controller.dart';
import '../settings/settings_rows.dart';
import '../settings/settings_scaffold.dart';
import '../settings/settings_section.dart';
import 'ai_lyrics_preview.dart';
import 'lyric_tool_dialog.dart';

class AiLyricsPage extends StatefulWidget {
  const AiLyricsPage({super.key});
  @override
  State<AiLyricsPage> createState() => _AiLyricsState();
}

class _AiLyricsState extends State<AiLyricsPage> {
  static const files = LocalLibraryFiles();
  String _status = 'loading';
  String? _busy;
  int _bytes = 0;

  @override
  void initState() {
    super.initState();
    _run('status');
  }

  Future<void> _run(String action) async {
    if (_busy != null) return;
    if (action == 'remove') {
      final l = context.l10n;
      if (await showEchoDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(l.aiRemove),
                  content: Text(l.aiRemoveDetail),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(l.cancel),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(l.remove),
                    ),
                  ],
                ),
              ) !=
              true ||
          !mounted) {
        return;
      }
    }
    setState(() => _busy = action);
    try {
      final result = await files.manageLyricModels(action);
      if (!mounted || result == null) return;
      _status = result['status'] as String;
      _bytes = result['cacheBytes'] as int;
      if (action == 'remove') {
        SettingsScope.of(context).setAll({
          'aiLyricsTiming': false,
          'aiLyricsCalibrate': false,
          'aiLyricsMatch': false,
        });
      }
    } on Exception {
      if (!mounted) return;
      if (action == 'status') _status = 'unsupported';
      showEchoToast(
        context,
        action == 'import'
            ? context.l10n.aiModelZipError
            : action == 'download'
            ? context.l10n.alignDownloadFailed
            : context.l10n.libraryActionFailed,
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _batch() async {
    await openLibraryCare(context, lyricsOnly: true);
    if (mounted) await _run('status');
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = SettingsScope.of(context);
    final c = EchoColors.of(context);
    final ready = _status == 'ready';
    final canAct = _busy == null;
    final accent = lyricToolAccent(c);
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 0),
      child: Text(
        text,
        style: TextStyle(color: c.fg2, fontSize: 12, height: 1.5),
      ),
    );
    Widget section(String title, {bool offline = false}) => Padding(
      padding: const EdgeInsets.fromLTRB(6, 22, 6, 9),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [
          Text(
            title,
            style: TextStyle(
              color: c.fg,
              fontWeight: FontWeight.w600,
              fontSize: 16,
              height: 1.35,
            ),
          ),
          if (offline)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_rounded, color: accent, size: 15),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    l.aiOfflineReady,
                    style: TextStyle(
                      color: c.fg2,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
    Widget line([double indent = 16]) => Divider(
      color: c.line,
      thickness: 1,
      height: 1,
      indent: indent,
      endIndent: 16,
    );
    Widget toggle(String key, String title, String detail) {
      final value = settings.flag(key);
      final enabled = canAct && (ready || value);
      void set(bool v) => settings.set(key, v);
      return MergeSemantics(
        child: InkWell(
          onTap: enabled ? () => set(!value) : null,
          child: SettingRowBody(
            label: title,
            labelColor: enabled ? c.fg : c.fg2,
            sub: detail,
            trailing: EchoSwitch(
              value: value,
              onChanged: enabled ? set : null,
              activeColor: accent,
            ),
          ),
        ),
      );
    }

    Widget action(
      IconData icon,
      String label,
      VoidCallback? tap, {
      String? sub,
      Widget? trailing,
      bool danger = false,
    }) => InkWell(
      onTap: tap,
      child: SettingRowBody(
        leading: Icon(
          icon,
          size: 22,
          color: danger ? EchoColors.danger : accent,
        ),
        label: label,
        sub: sub,
        labelColor: danger ? EchoColors.danger : c.fg,
        trailing:
            trailing ??
            Icon(Icons.chevron_right_rounded, size: 21, color: c.fg3),
      ),
    );

    return Material(
      type: MaterialType.transparency,
      child: LargeTitleScaffold(
        title: l.aiLyrics,
        onBack: () => Navigator.maybePop(context),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
            sliver: SliverList.list(
              children: [
                SettingsCard(
                  children: [
                    const AiLyricsPreview(),
                    if (_busy != null)
                      const LinearProgressIndicator(minHeight: 2),
                    if (_status == 'unsupported')
                      Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(l.alignUnsupported),
                      )
                    else if (ready)
                      action(
                        Icons.queue_music_rounded,
                        l.aiBatch,
                        canAct ? _batch : null,
                        sub: l.aiBatchHint,
                      )
                    else if (_status == 'loading')
                      Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(l.aiModelLoading),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'NeriPlayer NLA v3',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 17,
                                color: c.fg,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${l.aiInstallDescription}  CC BY-NC-SA 4.0',
                              style: TextStyle(
                                fontSize: 13,
                                color: c.fg2,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 15),
                            if (_busy != null)
                              Text(
                                _busy == 'download'
                                    ? l.aiDownloading
                                    : l.aiModelLoading,
                                style: TextStyle(fontSize: 14, color: accent),
                              )
                            else
                              Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                children: [
                                  FilledButton.icon(
                                    onPressed: () => _run('download'),
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(48, 46),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                      ),
                                    ),
                                    label: Text(l.aiInstall),
                                    icon: const Icon(
                                      Icons.download_rounded,
                                      size: 19,
                                    ),
                                  ),
                                  Tooltip(
                                    message: l.aiImport,
                                    child: OutlinedButton(
                                      onPressed: () => _run('import'),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size(48, 46),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                        ),
                                      ),
                                      child: Text(l.aiImportShort),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (_status != 'unsupported' && _status != 'loading') ...[
                  section(l.aiPlaybackGroup, offline: ready),
                  SettingsCard(
                    children: [
                      toggle('aiLyricsTiming', l.aiTiming, l.aiTimingDetail),
                      line(),
                      toggle(
                        'aiLyricsCalibrate',
                        l.aiAutoCorrect,
                        l.aiAutoCorrectDetail,
                      ),
                      line(),
                      toggle(
                        'aiLyricsMatch',
                        l.aiAutoMatch,
                        l.aiAutoMatchDetail,
                      ),
                      line(),
                      toggle(
                        'aiLyricsLocalOnly',
                        l.aiLocalOnly,
                        l.aiLocalOnlyDetail,
                      ),
                    ],
                  ),
                  note(l.aiPlayInfo),
                  if (ready || _bytes > 0) ...[
                    section(l.aiStorageGroup),
                    SettingsCard(
                      children: [
                        if (ready) ...[
                          SettingRowBody(
                            leading: Icon(
                              Icons.memory_rounded,
                              color: accent,
                              size: 22,
                            ),
                            label: 'NeriPlayer NLA v3',
                            sub: 'CC BY-NC-SA 4.0',
                          ),
                          line(52),
                        ],
                        action(
                          Icons.cleaning_services_outlined,
                          l.aiClear,
                          canAct && _bytes > 0 ? () => _run('clear') : null,
                          trailing: Text(
                            '${(_bytes / 1048576).toStringAsFixed(2)} MiB',
                            style: TextStyle(color: c.fg2, fontSize: 13),
                          ),
                        ),
                        if (ready) ...[
                          line(52),
                          action(
                            Icons.delete_outline_rounded,
                            l.aiRemove,
                            canAct ? () => _run('remove') : null,
                            danger: true,
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
