import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/echo_haptics.dart';
import '../../design/frosted_header.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../library/track.dart';
import 'discard_sheet.dart';
import 'tag_draft.dart';
import 'tag_advanced_fields.dart';
import 'tag_edit_error.dart';
import 'tag_fields.dart';
import 'tag_lyrics_field.dart';

/// 写标签的实现。返回 true 表示已写入，编辑页随即关闭。
typedef TagSaver = Future<bool> Function(TagDraft draft);

/// 从下往上推入标签编辑页。返回 true 表示已保存。
Future<bool> openTagEditor(
  BuildContext context, {
  required Track track,
  required TagValues values,
  required TagWriteTarget target,
  required TagSaver onSave,
  List<String> genres = const [],
  Future<Uint8List?> Function()? pickCover,
  LyricsPicker? pickLyrics,
}) async {
  final saved = await Navigator.of(context, rootNavigator: true).push<bool>(
    PageRouteBuilder(
      fullscreenDialog: true,
      transitionDuration: Motion.of(context, const Duration(milliseconds: 460)),
      reverseTransitionDuration: Motion.of(
        context,
        const Duration(milliseconds: 300),
      ),
      // 编辑页推在根导航上，外壳的轻提示不在祖先里；在页面之上自带一个，
      // 页面和其中各区块的 showEchoToast 都能找到。
      pageBuilder: (context, _, _) => ToastHost(
        bottom: MediaQuery.paddingOf(context).bottom + 24,
        child: TagEditorPage(
          track: track,
          values: values,
          target: target,
          onSave: onSave,
          genres: genres,
          pickCover: pickCover,
          pickLyrics: pickLyrics,
        ),
      ),
      transitionsBuilder: (_, a, _, child) {
        final curved = CurvedAnimation(
          parent: a,
          curve: Motion.emphasized,
          reverseCurve: Motion.exit,
        );
        return SlideTransition(
          position: Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    ),
  );
  return saved ?? false;
}

/// 编辑一首本机曲目的标签：封面、曲目、专辑、流派和内嵌歌词。
/// 改过的字段带封面色圆点与还原按钮；有改动时离开需要确认。
class TagEditorPage extends StatefulWidget {
  const TagEditorPage({
    super.key,
    required this.track,
    required this.values,
    required this.target,
    required this.onSave,
    this.genres = const [],
    this.pickCover,
    this.pickLyrics,
  });

  final Track track;
  final TagValues values;
  final TagWriteTarget target;
  final TagSaver onSave;
  final Future<Uint8List?> Function()? pickCover;
  final LyricsPicker? pickLyrics;

  /// 曲库里已有的流派，作为快捷选项。
  final List<String> genres;

  @override
  State<TagEditorPage> createState() => _TagEditorPageState();
}

class _TagEditorPageState extends State<TagEditorPage> {
  late final _draft = TagDraft(
    widget.values,
    target: widget.target,
    format: widget.track.quality.codec,
  );
  final _scroll = ScrollController();
  final _frost = FrostController();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() => _frost.update(_scroll.offset));
  }

  @override
  void dispose() {
    _draft.dispose();
    _scroll.dispose();
    _frost.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    // 保存进行中不离开，免得写到一半关掉页面、结果无处提示。
    if (_draft.saving) return;
    FocusScope.of(context).unfocus();
    if (_draft.dirty && !await confirmDiscardTags(context)) return;
    if (!mounted) return;
    _done = true;
    Navigator.of(context).pop(false);
  }

  Future<void> _save() async {
    if (!_draft.canSave) return;
    FocusScope.of(context).unfocus();
    EchoHaptics.lightImpact(context);
    setState(_draft.beginSave);
    var ok = false;
    try {
      ok = await widget.onSave(_draft);
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, tagEditError(context.l10n, error));
    }
    if (!mounted) return;
    if (ok) {
      _done = true;
      Navigator.of(context).pop(true);
    } else {
      setState(_draft.endSave);
    }
  }

  Future<void> _changeCover() async {
    if (_draft.saving) return;
    EchoHaptics.selectionClick(context);
    final picker = widget.pickCover;
    if (picker == null) {
      _draft.changeCover((_draft.coverSeed ?? widget.track.cover.seed) + 6);
      return;
    }
    try {
      final bytes = await picker();
      if (mounted && bytes != null) _draft.replaceCover(bytes);
    } on Exception catch (error) {
      if (mounted) showEchoToast(context, tagEditError(context.l10n, error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final pad = MediaQuery.paddingOf(context);
    final hue = widget.track.cover.hue;
    final accent = c.tintInk(hue);
    return ListenableBuilder(
      listenable: _draft,
      builder: (context, body) => PopScope(
        canPop: _done || (!_draft.saving && !_draft.dirty),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: body!,
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: AbsorbPointer(
          absorbing: _draft.saving,
          child: ExcludeFocus(
            excluding: _draft.saving,
            child: CustomScrollView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: FrostedHeaderDelegate(
                    extent: pad.top + 52,
                    frost: _frost,
                    child: Padding(
                      padding: EdgeInsets.only(top: pad.top),
                      child: ListenableBuilder(
                        listenable: _draft,
                        builder: (_, _) => _TopBar(
                          draft: _draft,
                          saving: _draft.saving,
                          onCancel: _leave,
                          onSave: _save,
                        ),
                      ),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: ListenableBuilder(
                    listenable: _draft,
                    builder: (_, _) => _CoverHero(
                      draft: _draft,
                      track: widget.track,
                      accent: accent,
                      onChange: _changeCover,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: TagLabelScope(
                    width: TagLabelScope.measure(context, [
                      for (final f in TagField.values)
                        if (f != TagField.trackGain &&
                            f != TagField.albumGain &&
                            f != TagField.lyrics)
                          tagLabel(context, f),
                      l.tagSectionTrack,
                      l.tagSectionAlbum,
                    ]),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TagGroup(
                          title: l.tagSectionTrack,
                          children: [
                            TagTextRow(
                              draft: _draft,
                              field: TagField.title,
                              accent: accent,
                            ),
                            TagTextRow(
                              draft: _draft,
                              field: TagField.artist,
                              accent: accent,
                            ),
                            TagTextRow(
                              draft: _draft,
                              field: TagField.composer,
                              accent: accent,
                            ),
                            TagGenreRow(
                              draft: _draft,
                              accent: accent,
                              genres: widget.genres,
                            ),
                          ],
                        ),
                        TagGroup(
                          title: l.tagSectionAlbum,
                          children: [
                            TagTextRow(
                              draft: _draft,
                              field: TagField.album,
                              accent: accent,
                            ),
                            TagTextRow(
                              draft: _draft,
                              field: TagField.albumArtist,
                              accent: accent,
                              hint: _draft[TagField.artist],
                            ),
                            TagNumberPair(draft: _draft, accent: accent),
                            TagTextRow(
                              draft: _draft,
                              field: TagField.year,
                              accent: accent,
                              last: true,
                            ),
                          ],
                        ),
                        if (_draft.target == TagWriteTarget.file)
                          TagGroup(
                            title: 'ReplayGain',
                            children: [
                              TagTextRow(
                                draft: _draft,
                                field: TagField.trackGain,
                                accent: accent,
                                label: l.tagSectionTrack,
                                unit: 'dB',
                              ),
                              TagTextRow(
                                draft: _draft,
                                field: TagField.albumGain,
                                accent: accent,
                                label: l.tagSectionAlbum,
                                unit: 'dB',
                                last: true,
                              ),
                            ],
                          ),
                        if (_draft.target == TagWriteTarget.indexOnly &&
                            _draft.original.extraTags.isNotEmpty)
                          TagGroup(
                            title: 'CUE',
                            children: [
                              for (final entry
                                  in _draft.original.extraTags.entries)
                                ListTile(
                                  title: Text(entry.key),
                                  subtitle: Text(entry.value.join(' · ')),
                                ),
                            ],
                          ),
                        if (_draft.target == TagWriteTarget.file)
                          TagGroup(
                            title: l.lyrics,
                            children: [
                              TagLyricsField(
                                draft: _draft,
                                accent: accent,
                                hue: hue,
                                duration: widget.track.duration,
                                pickLyrics: widget.pickLyrics,
                              ),
                            ],
                          ),
                        if (_draft.target == TagWriteTarget.file)
                          TagAdvancedFields(draft: _draft, accent: accent),
                        SizedBox(height: pad.bottom + 32),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏：左取消，中间标题与改动数，右侧保存胶囊。
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.draft,
    required this.saving,
    required this.onCancel,
    required this.onSave,
  });
  final TagDraft draft;
  final bool saving;
  final VoidCallback onCancel, onSave;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final n = draft.changeCount;
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          SizedBox(
            width: 88,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Pressable(
                scale: .9,
                semanticLabel: l.cancel,
                onTap: onCancel,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  child: Text(
                    l.cancel,
                    style: TextStyle(fontSize: 16, color: c.fg),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  l.editTags,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                    color: c.fg,
                  ),
                ),
                AnimatedSize(
                  duration: Motion.of(context, Motion.fast),
                  curve: Motion.emphasized,
                  child: n == 0
                      ? const SizedBox(width: 0)
                      : Text(
                          saving ? l.tagSaving : l.tagChanges(n),
                          style: TextStyle(fontSize: 11.5, color: c.fg3),
                        ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 88,
            child: Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 14),
                child: _SaveButton(
                  enabled: draft.canSave,
                  saving: saving,
                  onTap: onSave,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveButton extends StatelessWidget {
  const _SaveButton({
    required this.enabled,
    required this.saving,
    required this.onTap,
  });
  final bool enabled, saving;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final on = enabled || saving;
    return Pressable(
      scale: .92,
      semanticLabel: context.l10n.save,
      onTap: enabled && !saving ? onTap : null,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.fast),
        curve: Motion.emphasized,
        height: 34,
        width: 64,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? c.fg : c.surfaceHigh,
          borderRadius: BorderRadius.circular(17),
        ),
        child: saving
            ? SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.bg),
              )
            : Text(
                context.l10n.save,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: on ? c.bg : c.fg3,
                ),
              ),
      ),
    );
  }
}

/// 居中封面，右下角相机徽章更换；下面实时回显标题与艺人，再下面一行说明写到哪里。
class _CoverHero extends StatelessWidget {
  const _CoverHero({
    required this.draft,
    required this.track,
    required this.accent,
    required this.onChange,
  });
  final TagDraft draft;
  final Track track;
  final Color accent;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final l = context.l10n;
    final seed = draft.coverSeed;
    final art = draft.removeArtwork
        ? CoverArt(track.cover.seed)
        : seed == null
        ? track.cover
        : CoverArt(seed);
    final hasEmbeddedArtwork =
        draft.original.hasEmbeddedArtwork ?? (track.cover.localTrackId != null);
    final file = draft.target == TagWriteTarget.file;
    String live(TagField f, String fallback) =>
        draft[f].trim().isEmpty ? fallback : draft[f].trim();
    final byline = [
      live(TagField.artist, ''),
      live(TagField.album, ''),
    ].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
      child: Column(
        children: [
          Pressable(
            scale: .97,
            semanticLabel: l.tagChangeCover,
            onTap: onChange,
            child: SizedBox.square(
              dimension: 150,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        boxShadow: [
                          BoxShadow(
                            color: Color(c.isDark ? 0x66000000 : 0x1F14141E),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: AnimatedSwitcher(
                        duration: Motion.of(context, Motion.medium),
                        switchInCurve: Motion.emphasized,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(
                            scale: Tween(begin: .94, end: 1.0).animate(a),
                            child: child,
                          ),
                        ),
                        child: switch (draft.coverBytes) {
                          final bytes? => ClipRRect(
                            key: ObjectKey(bytes),
                            borderRadius: BorderRadius.circular(18),
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.cover,
                              cacheWidth: 450,
                            ),
                          ),
                          null => CoverImage(
                            art,
                            key: ValueKey(art),
                            radius: 18,
                          ),
                        },
                      ),
                    ),
                  ),
                  Positioned(
                    right: -6,
                    bottom: -6,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.fg,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.bg, width: 3),
                      ),
                      child: Icon(
                        Icons.photo_camera_rounded,
                        size: 16,
                        color: c.bg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (hasEmbeddedArtwork || draft.coverChanged)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                if (hasEmbeddedArtwork && !draft.removeArtwork)
                  TextButton(
                    onPressed: draft.clearCover,
                    child: Text(l.tagRemoveCover),
                  ),
                if (draft.coverChanged)
                  TextButton(
                    onPressed: draft.revertCover,
                    child: Text(l.tagRestoreCover),
                  ),
              ],
            ),
          const SizedBox(height: 18),
          Text(
            live(TagField.title, track.title),
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 21,
              height: 1.25,
              fontWeight: FontWeight.w700,
              letterSpacing: -.3,
              color: c.fg,
            ),
          ),
          if (byline.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              byline,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: c.fg2),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(9, 5, 11, 5),
            decoration: BoxDecoration(
              color: c.fg.withValues(alpha: .06),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  file ? Icons.save_outlined : Icons.info_outline_rounded,
                  size: 14,
                  color: c.fg2,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    file ? l.tagWritesFile(draft.format) : l.tagIndexOnly,
                    style: TextStyle(fontSize: 12, height: 1.3, color: c.fg2),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
