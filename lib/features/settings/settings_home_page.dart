import 'package:material_ui/material_ui.dart';

import '../../design/empty_state.dart';
import '../../design/page_memory.dart';

import '../../design/adaptive_layout.dart';
import '../../design/colors.dart';
import '../../design/motion.dart';
import '../../design/press_highlight.dart';
import '../../design/pressable.dart';
import '../../design/stagger.dart';
import '../../l10n/localization.dart';
import '../connect/connected_device.dart';
import 'output_info.dart';
import 'settings_catalog.dart';
import 'settings_controller.dart';
import 'settings_rows.dart';
import 'settings_scaffold.dart';
import 'settings_section.dart';
import '../../design/glass.dart';

typedef OpenSetting = void Function(String pageId, {String? rowId});

class SettingsHomePage extends StatefulWidget {
  const SettingsHomePage({
    super.key,
    required this.onOpen,
    this.libraryTrackCount,
  });
  final OpenSetting onOpen;
  final int? libraryTrackCount;

  @override
  State<SettingsHomePage> createState() => _SettingsHomePageState();
}

class _SettingsHomePageState extends State<SettingsHomePage> {
  final _query = TextEditingController();
  final _focus = FocusNode();

  String _term = '';
  late final _memory = PageMemory.maybeOf(context);

  @override
  void initState() {
    super.initState();
    _query.text = _term = _memory?.read<String>('settings/query') ?? '';
  }

  SettingsSearchIndex? _index;
  (AppLocalizations, String?)? _scope;
  List<SettingHit> _hits = const [];

  void _changed(String value) {
    if (_query.text.trim() == _term) return;
    setState(() {
      _term = value.trim();
      _memory?.write('settings/query', _term);
      _hits = _term.isEmpty
          ? const []
          : (_index ??= SettingsSearchIndex(
              _scope!.$1,
              deviceName: _scope!.$2,
            )).search(_term);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = (context.l10n, ConnectedDevice.of(context).name);
    if (scope != _scope) {
      _scope = scope;
      _index = null;
      if (_term.isNotEmpty) {
        _index = SettingsSearchIndex(scope.$1, deviceName: scope.$2);
        _hits = _index!.search(_term);
      }
    }
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _open(String id, {String? rowId}) {
    _focus.unfocus();
    widget.onOpen(id, rowId: rowId);
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.text.trim().isNotEmpty;
    return LargeTitleScaffold(
      readableWidth: false,
      title: context.l10n.settings,
      scrollMemoryKey: 'settings/root/${Uri.encodeComponent(_term)}',
      slivers: [
        SliverToBoxAdapter(
          child: _SearchField(
            controller: _query,
            focus: _focus,
            onChanged: _changed,
          ),
        ),
        if (searching)
          _Results(hits: _hits, query: _term, onOpen: _open)
        else
          SliverToBoxAdapter(
            child: _Overview(
              onOpen: _open,
              libraryTrackCount: widget.libraryTrackCount,
            ),
          ),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focus,
    required this.onChanged,
  });
  final ValueChanged<String> onChanged;
  final TextEditingController controller;
  final FocusNode focus;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final has = controller.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: c.fg.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(Icons.search_rounded, size: 19, color: c.fg3),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                focusNode: focus,
                textInputAction: TextInputAction.search,
                cursorColor: c.fg,
                cursorWidth: 1.6,
                style: TextStyle(fontSize: 16, color: c.fg),
                decoration: InputDecoration.collapsed(
                  hintText: context.l10n.searchSettings,
                  hintStyle: TextStyle(fontSize: 16, color: c.fg3),
                ),
              ),
            ),
            AnimatedScale(
              scale: has ? 1 : 0,
              duration: Motion.of(context, Motion.medium),
              curve: has ? Motion.springOf(context) : Motion.exit,
              child: Pressable(
                scale: .85,
                semanticLabel: context.l10n.clearSearch,
                onTap: has
                    ? () {
                        controller.clear();
                        onChanged('');
                      }
                    : null,
                child: Padding(
                  padding: const EdgeInsets.all(9),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: c.fg3,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(Icons.close_rounded, size: 13, color: c.bg),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.onOpen, this.libraryTrackCount});
  final OpenSetting onOpen;
  final int? libraryTrackCount;

  @override
  Widget build(BuildContext context) {
    final s = SettingsScope.of(context);
    final out = OutputInfo.of(context);
    final deviceName = ConnectedDevice.of(context).name;
    final pages = settingsCatalog(context.l10n, deviceName: deviceName);
    final groups = [
      for (final (i, ids) in settingGroups.indexed)
        StaggerIn(
          order: i + 1,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: SettingsCard(
              children: [
                for (final (j, id)
                    in ids
                        .where(
                          (id) =>
                              pages.containsKey(id) &&
                              (id != 'link' || deviceName != null),
                        )
                        .indexed)
                  Builder(
                    builder: (context) {
                      final page = pages[id]!;
                      final value = id == 'library'
                          ? (libraryTrackCount == null
                                ? ''
                                : context.l10n.trackCount(libraryTrackCount!))
                          : page.summary(s, out);
                      return SettingRowFrame(
                        first: j == 0,
                        inset: 62,
                        child: _CategoryRow(
                          page: page,
                          value: value,
                          onTap: () => onOpen(id),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
    ];
    return LandscapeColumns(
      start: [
        StaggerIn(
          order: 0,
          child: _OutputCard(info: out, onTap: () => onOpen('sound')),
        ),
        groups.first,
      ],
      end: groups.skip(1).toList(),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({super.key, required this.icon, this.size = 32});
  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.surfaceHigh,
        borderRadius: BorderRadius.circular(size * .29),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size * .56, color: c.fg),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.page,
    required this.value,
    required this.onTap,
  });
  final SettingPage page;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return PressHighlight(
      onTap: onTap,
      semanticLabel: page.title,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
          child: Row(
            children: [
              _IconTile(icon: page.icon),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  page.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: rowTitleStyle.copyWith(color: c.fg),
                ),
              ),
              if (value.isNotEmpty)
                // 与标题平分剩余宽度，在自己那半里靠右，紧挨箭头。
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: SettingValueText(value, color: c.fg3),
                  ),
                ),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
            ],
          ),
        ),
      ),
    );
  }
}

class _OutputCard extends StatelessWidget {
  const _OutputCard({required this.info, required this.onTap});
  final OutputInfo info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final swap = Motion.of(context, const Duration(milliseconds: 280));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Pressable(
        scale: .985,
        onTap: onTap,
        semanticLabel: context.l10n.currentOutputSemantics(
          info.device,
          info.mode,
          info.format,
        ),
        child: GlassCard(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
          radius: 20,
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: swap,
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: anim.drive(Tween(begin: .7, end: 1.0)),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: _IconTile(
                  key: ValueKey(info.usb),
                  icon: info.usb ? Icons.usb_rounded : Icons.speaker_rounded,
                  size: 40,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.outputting,
                      style: TextStyle(
                        fontSize: 12,
                        height: 16 / 12,
                        color: c.fg3,
                      ),
                    ),
                    const SizedBox(height: 1),
                    AnimatedSwitcher(
                      duration: swap,
                      layoutBuilder: (cur, prev) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...prev, ?cur],
                      ),
                      child: Text(
                        info.device,
                        key: ValueKey(info.device),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 24 / 17,
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1),
                    AnimatedSwitcher(
                      duration: swap,
                      layoutBuilder: (cur, prev) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...prev, ?cur],
                      ),
                      child: Row(
                        key: ValueKey('${info.mode}|${info.format}'),
                        children: [
                          Text(
                            info.mode,
                            style: TextStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              color: c.fg2,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              info.format,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 18 / 13,
                                color: c.fg3,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
            ],
          ),
        ),
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.onOpen,
    required this.hits,
  });
  final List<SettingHit> hits;
  final String query;
  final OpenSetting onOpen;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    if (hits.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.only(top: 24),
          child: EchoEmptyState(
            icon: Icons.search_rounded,
            title: context.l10n.settingsNoResults(query.trim()),
            detail: context.l10n.searchNoResultsDetail,
          ),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      sliver: SliverList.builder(
        itemCount: hits.length,
        itemBuilder: (context, i) {
          final hit = hits[i];
          return SettingRowFrame(
            first: i == 0,
            inset: 62,
            child: PressHighlight(
              onTap: () => onOpen(hit.page.id, rowId: hit.rowId),
              semanticLabel: '${hit.label}，${hit.path}',
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
                child: Row(
                  children: [
                    _IconTile(icon: hit.page.icon),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            _highlight(hit.label, query, c.fg, c.fg),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              height: 22 / 16,
                            ),
                          ),
                          Text(
                            hit.path,
                            style: TextStyle(
                              fontSize: 13,
                              height: 18 / 13,
                              color: c.fg2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, size: 20, color: c.fg3),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  TextSpan _highlight(String text, String query, Color base, Color strong) {
    final q = query.trim().toLowerCase();
    final i = text.toLowerCase().indexOf(q);
    if (q.isEmpty || i < 0) {
      return TextSpan(
        text: text,
        style: TextStyle(color: base),
      );
    }
    return TextSpan(
      style: TextStyle(color: base),
      children: [
        TextSpan(text: text.substring(0, i)),
        TextSpan(
          text: text.substring(i, i + q.length),
          style: TextStyle(
            color: strong,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: base.withValues(alpha: .35),
          ),
        ),
        TextSpan(text: text.substring(i + q.length)),
      ],
    );
  }
}
