import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/action_sheet.dart';
import '../../design/colors.dart';
import '../../design/empty_state.dart';
import '../../design/icon_button.dart';
import '../../design/pressable.dart';
import '../../design/search_field.dart';
import '../../design/swap.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';
import 'plugin_scaffold.dart';
import 'plugin_widgets.dart';

void openPluginSources(
  BuildContext context, {
  String? pluginId,
  PluginSourceCollection? collection,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => pluginId == null
          ? const PluginSourcesPage()
          : _SourcePage(pluginId: pluginId, collection: collection),
    ),
  );
}

Widget _spinner(BuildContext context) => Padding(
  padding: const EdgeInsets.only(top: 72),
  child: Center(
    child: SizedBox.square(
      dimension: 22,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: EchoColors.of(context).fg3,
      ),
    ),
  ),
);

/// 已启用并授权的音源插件列表。
class PluginSourcesPage extends StatelessWidget {
  const PluginSourcesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final controller = PluginScope.maybeOf(context);
    final sources = controller?.sources.toList() ?? [];
    return PluginScaffold(
      title: l.pluginSources,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        PluginBody(
          children: [
            // 读取中、无音源与音源列表之间淡入淡出。
            Swap(
              resize: true,
              alignment: Alignment.topCenter,
              child: controller?.loaded == false
                  ? KeyedSubtree(
                      key: const ValueKey('loading'),
                      child: _spinner(context),
                    )
                  : sources.isEmpty
                  ? PluginFootnote(
                      key: const ValueKey('empty'),
                      l.pluginSourcesEmpty,
                    )
                  : PluginCard(
                      key: const ValueKey('list'),
                      inset: PluginTile.inset,
                      children: [
                        for (final source in sources)
                          PluginRow(
                            leading: PluginTile.letter(source.name),
                            label: source.name,
                            sub: source.summary.isEmpty ? null : source.summary,
                            subLines: 1,
                            chevron: true,
                            onTap: () =>
                                openPluginSources(context, pluginId: source.id),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 一个音源或它的某个合集。插件停用或权限收回后只显示一行说明。
class _SourcePage extends StatelessWidget {
  const _SourcePage({required this.pluginId, this.collection});

  final String pluginId;
  final PluginSourceCollection? collection;

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context);
    final source = controller?.find(pluginId);
    final title =
        collection?.title ?? source?.name ?? context.l10n.pluginSources;
    if (controller == null || source == null || !source.providesSource) {
      return PluginScaffold(
        title: title,
        onBack: () => Navigator.of(context).maybePop(),
        slivers: [
          PluginBody(
            top: 12,
            children: [PluginFootnote(context.l10n.pluginUnavailable)],
          ),
        ],
      );
    }
    return ToastHost(
      bottom: 12,
      child: _SourceResults(
        key: ValueKey(source.version),
        title: title,
        pluginId: pluginId,
        controller: controller,
        collectionId: collection?.id,
      ),
    );
  }
}

class _SourceResults extends StatefulWidget {
  const _SourceResults({
    super.key,
    required this.title,
    required this.pluginId,
    required this.controller,
    this.collectionId,
  });

  final String title, pluginId;
  final PluginController controller;
  final String? collectionId;

  @override
  State<_SourceResults> createState() => _SourceResultsState();
}

class _SourceResultsState extends State<_SourceResults> {
  final input = TextEditingController();
  String query = '';
  int page = 1;
  late Future<PluginSourcePage> results = load();
  bool submitting = false;
  String? playingRequest;

  Future<PluginSourcePage> load() async => query.isEmpty
      ? widget.controller.browseSource(
          widget.pluginId,
          widget.collectionId,
          page,
        )
      : widget.controller.searchSource(widget.pluginId, query, page);

  void open(int number) {
    setState(() {
      page = number;
      results = load()..ignore();
    });
  }

  void search(String value) {
    FocusScope.of(context).unfocus();
    final term = value.trim();
    if (term == query && page == 1) return;
    query = term;
    open(1);
  }

  // 草稿只在本机显示，提交后再发给当前音源。清空已提交的搜索时恢复浏览。
  void changed(String value) {
    if (value.trim().isEmpty && query.isNotEmpty) {
      query = '';
      open(1);
    } else {
      setState(() {});
    }
  }

  void clearSearch() {
    input.clear();
    FocusScope.of(context).unfocus();
    changed('');
  }

  Future<void> submit(
    Future<void> Function() action, {
    String? trackId,
    String? confirmation,
    String? failure,
  }) async {
    if (submitting) return;
    setState(() {
      submitting = true;
      playingRequest = trackId;
    });
    try {
      await action();
      if (mounted && confirmation != null) {
        showEchoToast(context, confirmation);
      }
    } on Object {
      if (mounted) {
        showEchoToast(context, failure ?? context.l10n.pluginSourcePlayFailed);
      }
    } finally {
      if (mounted) {
        setState(() {
          submitting = false;
          playingRequest = null;
        });
      }
    }
  }

  Future<void> queue(
    List<PluginSourceTrack> tracks,
    PluginSourceQueueMode mode,
  ) {
    final l = context.l10n;
    return submit(
      () => widget.controller.submitSourceQueue(widget.pluginId, tracks, mode),
      failure: mode == PluginSourceQueueMode.replace
          ? null
          : l.pluginSourceQueueFailed,
      confirmation: switch (mode) {
        PluginSourceQueueMode.replace => null,
        PluginSourceQueueMode.next => l.willPlayNext,
        PluginSourceQueueMode.append => l.addedToQueue,
      },
    );
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PluginScaffold(
      title: widget.title,
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        if (widget.collectionId == null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: EchoSearchField(
                controller: input,
                hint: l.pluginSourceSearchHint,
                maxLength: 256,
                onSubmitted: search,
                onChanged: changed,
              ),
            ),
          ),
        FutureBuilder<PluginSourcePage>(
          future: results,
          // 读取中、失败与结果之间淡入淡出；换页或换搜索词时结果整块交替。
          builder: (context, snapshot) => SliverToBoxAdapter(
            child: input.text.trim() != query
                ? PluginBody(
                    sliver: false,
                    top: 12,
                    children: [
                      PluginCard(
                        children: [
                          PluginRow(
                            leading: const PluginTile.icon(
                              Icons.search_rounded,
                            ),
                            label: l.pluginSearchPrompt(widget.title),
                            chevron: true,
                            onTap: () => search(input.text),
                          ),
                        ],
                      ),
                    ],
                  )
                : Swap(
                    key: ValueKey((query, page)),
                    resize: true,
                    alignment: Alignment.topCenter,
                    child: _state(context, snapshot),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _state(
    BuildContext context,
    AsyncSnapshot<PluginSourcePage> snapshot,
  ) {
    final l = context.l10n;
    if (snapshot.connectionState != ConnectionState.done) {
      return KeyedSubtree(
        key: const ValueKey('loading'),
        child: _spinner(context),
      );
    }
    if (snapshot.hasError) {
      return PluginBody(
        key: const ValueKey('failed'),
        sliver: false,
        children: [
          PluginCard(
            children: [
              PluginRow(
                label: l.pluginSourceSearchFailed,
                value: l.retry,
                valueColor: EchoColors.of(context).fg,
                onTap: () => open(page),
              ),
            ],
          ),
        ],
      );
    }
    return _results(context, snapshot.requireData);
  }

  Widget _results(BuildContext context, PluginSourcePage data) {
    final l = context.l10n;
    final c = EchoColors.of(context);
    return PluginBody(
      key: ValueKey((query, page)),
      sliver: false,
      top: 8,
      children: [
        if (data.tracks.isEmpty && data.collections.isEmpty)
          EchoEmptyState(
            dense: true,
            title: query.isEmpty
                ? l.libraryNoEntries
                : l.searchNoResultsTitle(query),
            detail: query.isEmpty ? null : l.searchNoResultsDetail,
            action: page > 1
                ? l.previousPage
                : query.isEmpty
                ? l.retry
                : l.clearSearch,
            onAction: page > 1
                ? () => open(page - 1)
                : query.isEmpty
                ? () => open(1)
                : clearSearch,
          ),
        if (data.tracks.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                _PageAction(
                  icon: Icons.play_arrow_rounded,
                  label: l.pluginSourcePlayPage,
                  onTap: submitting
                      ? null
                      : () => queue(data.tracks, PluginSourceQueueMode.replace),
                ),
                _PageAction(
                  icon: Icons.playlist_add_rounded,
                  label: l.pluginSourceQueuePage,
                  onTap: submitting
                      ? null
                      : () => queue(data.tracks, PluginSourceQueueMode.append),
                ),
              ],
            ),
          ),
        if (data.collections.isNotEmpty) ...[
          const SizedBox(height: 12),
          PluginCard(
            inset: PluginTile.inset,
            children: [
              for (final group in data.collections)
                PluginRow(
                  leading: PluginTile.icon(switch (group.kind) {
                    'album' => Icons.album_outlined,
                    'playlist' => Icons.queue_music_rounded,
                    'artist' => Icons.person_outline_rounded,
                    _ => Icons.folder_outlined,
                  }),
                  label: group.title,
                  sub: group.subtitle.isEmpty ? null : group.subtitle,
                  subLines: 1,
                  chevron: true,
                  onTap: () => openPluginSources(
                    context,
                    pluginId: widget.pluginId,
                    collection: group,
                  ),
                ),
            ],
          ),
        ],
        if (data.tracks.isNotEmpty) ...[
          const SizedBox(height: 12),
          PluginCard(
            children: [for (final track in data.tracks) _row(track, data)],
          ),
        ],
        if (data.hasMore ||
            page > 1 && (data.tracks.isNotEmpty || data.collections.isNotEmpty))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Tooltip(
                  message: l.previousPage,
                  child: EchoIconButton(
                    icon: Icons.chevron_left_rounded,
                    label: l.previousPage,
                    color: page > 1 ? c.fg : c.fg3,
                    onTap: page > 1 ? () => open(page - 1) : null,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    '$page',
                    style: TextStyle(
                      fontSize: 14,
                      color: c.fg2,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Tooltip(
                  message: l.nextPage,
                  child: EchoIconButton(
                    icon: Icons.chevron_right_rounded,
                    label: l.nextPage,
                    color: data.hasMore ? c.fg : c.fg3,
                    onTap: data.hasMore ? () => open(page + 1) : null,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _more(PluginSourceTrack track) async {
    final l = context.l10n;
    final detail = [track.artist, track.album].where((s) => s.isNotEmpty);
    final mode = await showActionSheet<PluginSourceQueueMode>(
      context,
      title: track.title,
      note: detail.isEmpty ? null : detail.join(' · '),
      rows: [
        (PluginSourceQueueMode.next, Icons.playlist_play_rounded, l.playNext),
        (
          PluginSourceQueueMode.append,
          Icons.playlist_add_rounded,
          l.addToQueue,
        ),
      ],
    );
    if (mode != null && mounted) await queue([track], mode);
  }

  Widget _row(PluginSourceTrack track, PluginSourcePage data) {
    final c = EchoColors.of(context);
    final detail = [track.artist, track.album].where((s) => s.isNotEmpty);
    return PluginRow(
      label: track.title,
      sub: detail.isEmpty ? null : detail.join(' · '),
      subLines: 1,
      trailing: playingRequest == track.id
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.fg3),
              ),
            )
          : Tooltip(
              message: context.l10n.moreActions,
              child: EchoIconButton(
                icon: Icons.more_horiz_rounded,
                label: context.l10n.moreActions,
                size: 36,
                iconSize: 21,
                color: c.fg3,
                onTap: submitting ? null : () => _more(track),
              ),
            ),
      onTap: submitting
          ? () {}
          : () => submit(
              () => widget.controller.playSource(
                widget.pluginId,
                track,
                page: data,
                next: page + 1,
                query: query.isEmpty ? null : query,
                collectionId: widget.collectionId,
              ),
              trackId: track.id,
            ),
    );
  }
}

/// 结果上方的整页操作：图标加文字，不带底色。
class _PageAction extends StatelessWidget {
  const _PageAction({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      scale: .94,
      onTap: onTap,
      semanticLabel: label,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: c.fg),
            const SizedBox(width: 6),
            ExcludeSemantics(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: c.fg,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
