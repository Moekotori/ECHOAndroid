import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/glass.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'plugin_controller.dart';
import 'plugin_manifest.dart';
import 'plugin_page.dart';
import 'plugin_parameter.dart';
import 'plugin_widgets.dart';

/// Real home/player extension points, also used by the sample entry.
class PluginSlot extends StatelessWidget {
  const PluginSlot({super.key, required this.slot});
  final String slot;
  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final entries = controller.surfaces(slot);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in entries)
          PluginSurfaceCard(
            key: ValueKey(controller.surfaceKey(entry)),
            entry: entry,
          ),
      ],
    );
  }
}

class PluginSurfaceCard extends StatelessWidget {
  const PluginSurfaceCard({super.key, required this.entry});
  final SurfaceEntry entry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: PluginSurfaceView(
      pluginId: entry.plugin.id,
      surfaceId: entry.surface.id,
    ),
  );
}

class PluginSurfaceView extends StatefulWidget {
  const PluginSurfaceView({
    super.key,
    required this.pluginId,
    required this.surfaceId,
  });
  final String pluginId, surfaceId;
  @override
  State<PluginSurfaceView> createState() => _PluginSurfaceViewState();
}

class _PluginSurfaceViewState extends State<PluginSurfaceView>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _foreground = true;
  bool _busy = false;
  PluginController? _controller;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = PluginScope.maybeOf(context)!;
    if (_controller != controller) {
      _controller?.player.removeListener(_onPlayback);
      _controller = controller;
      controller.player.addListener(_onPlayback);
    }
    _syncClock();
  }

  void _onPlayback() {
    if (!mounted) return;
    _syncClock();
    if (_controller?.find(widget.pluginId)?.allows('playback.read') == true) {
      setState(() {});
    }
  }

  void _syncClock() {
    final controller = _controller;
    final wanted =
        _foreground &&
        TickerMode.valuesOf(context).enabled &&
        controller?.find(widget.pluginId)?.allows('playback.read') == true &&
        controller!.player.playing;
    if (wanted && _timer != null) return;
    _timer?.cancel();
    _timer = null;
    if (wanted) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.player.removeListener(_onPlayback);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = PluginScope.maybeOf(context)!;
    final plugin = controller.find(widget.pluginId);
    final surface = plugin?.mobile.surfaces
        .where((s) => s.id == widget.surfaceId)
        .firstOrNull;
    if (plugin == null ||
        surface == null ||
        !plugin.allows(surface.permission)) {
      return const SizedBox.shrink();
    }
    final values = controller.values(plugin);
    final playback = plugin.allows('playback.read')
        ? controller.playbackValues()
        : <String, Object>{};
    final c = EchoColors.of(context);
    String resolve(Object? value) => (value?.toString() ?? '').replaceAllMapped(
      RegExp(r'\{\{(settings|playback)\.([a-zA-Z0-9_.-]+)\}\}'),
      (m) => ((m[1] == 'settings' ? values : playback)[m[2]] ?? '').toString(),
    );
    double number(Object? v, double fallback, double min, double max) =>
        (double.tryParse(resolve(v))?.takeFinite() ?? fallback).clamp(min, max);
    Color color(Object? v, Color fallback) {
      final source = resolve(v);
      if (source == 'fg') return c.fg;
      if (source == 'muted') return c.fg2;
      if (source == 'surface') return c.surface;
      if (source == 'background') return c.bg;
      if (RegExp(r'^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(source)) {
        // Eight-digit colors use #RRGGBBAA, consistently with the author schema.
        final raw = int.parse(source.substring(1), radix: 16);
        return Color(
          source.length == 7
              ? raw | 0xff000000
              : ((raw & 0xff) << 24) | (raw >> 8),
        );
      }
      return fallback;
    }

    // 条件不成立的节点返回 null，不占位也不留间距。
    Widget? render(PluginNode node, {bool inCard = false}) {
      final p = node.props;
      if (p['when'] case final Map condition) {
        if (values[condition['key']] != condition['equals']) return null;
      }
      final nested = inCard || node.type == 'card';
      // 连续的参数行并成一组：卡片里直接排开并画分隔线，页面上包成一张卡片。
      final children = <Widget>[];
      final settings = <Widget>[];
      void flush() {
        if (settings.isEmpty) return;
        children.add(
          nested
              ? PluginRowInset(
                  inset: 0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, row) in settings.indexed) ...[
                        if (i > 0) const PluginDivider(inset: 0),
                        row,
                      ],
                    ],
                  ),
                )
              : PluginCard(children: [...settings]),
        );
        settings.clear();
      }

      for (final child in node.children) {
        final widget = render(child, inCard: nested);
        if (widget == null) continue;
        if (child.type == 'setting' && node.type != 'row') {
          settings.add(widget);
        } else {
          flush();
          children.add(widget);
        }
      }
      flush();
      final gap = number(p['gap'], 10, 0, 64);
      final radius = number(p['radius'], 20, 0, 80);
      final padding = number(p['padding'], 16, 0, 64);
      final actionId = p['action'] as String?;
      final action = plugin.mobile.actions[actionId];
      final canAct = action != null && _allowed(controller, plugin, actionId!);
      Widget result;
      switch (node.type) {
        case 'column':
        case 'card':
          final column = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: switch (p['align']) {
              'center' => CrossAxisAlignment.center,
              'end' => CrossAxisAlignment.end,
              _ => CrossAxisAlignment.stretch,
            },
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: gap),
                children[i],
              ],
            ],
          );
          result = node.type == 'card'
              ? GlassCard(
                  radius: radius,
                  color: color(p['background'], c.surface),
                  padding: EdgeInsets.all(padding),
                  child: column,
                )
              : column;
        case 'row':
          result = LayoutBuilder(
            builder: (context, constraints) {
              if (children.isEmpty) return const SizedBox.shrink();
              final width = constraints.maxWidth;
              final columns = ((width + gap) / (80 + gap)).floor().clamp(
                1,
                children.length,
              );
              final itemWidth = ((width - gap * (columns - 1)) / columns).clamp(
                0.0,
                width,
              );
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final child in children)
                    SizedBox(width: itemWidth, child: child),
                ],
              );
            },
          );
        case 'text':
          // 没有内容（例如还没有曲目）时不留空行。
          final text = resolve(p['text']);
          if (text.trim().isEmpty) return null;
          result = Text(
            text,
            maxLines: 12,
            overflow: TextOverflow.ellipsis,
            textAlign: switch (p['align']) {
              'center' => TextAlign.center,
              'end' => TextAlign.end,
              _ => TextAlign.start,
            },
            style: TextStyle(
              color: color(p['color'], c.fg),
              height: 1.35,
              fontSize: number(p['size'], 16, 10, 64),
              fontWeight: p['bold'] == true ? FontWeight.w700 : FontWeight.w400,
            ),
          );
        case 'button':
          result = PluginButton(
            label: resolve(p['label']),
            color: color(p['color'], c.fg),
            radius: radius,
            onTap: canAct && !_busy
                ? () => _execute(controller, plugin.id, actionId)
                : null,
          );
        case 'cover':
          final art = plugin.allows('playback.read')
              ? controller.player.track?.cover
              : null;
          final side = number(p['size'], 120, 24, 280);
          result = Center(
            child: SizedBox.square(
              dimension: side,
              child: art == null
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.surfaceHigh,
                        borderRadius: BorderRadius.circular(radius),
                      ),
                      child: Icon(
                        Icons.music_note_rounded,
                        size: side * .3,
                        color: c.fg3,
                      ),
                    )
                  : CoverImage(art, radius: radius),
            ),
          );
        case 'progress':
          final duration = playback['durationMs'] as int? ?? 0;
          final position = playback['positionMs'] as int? ?? 0;
          result = Semantics(
            value: duration <= 0 ? null : '${position * 100 ~/ duration}%',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: SizedBox(
                height: number(p['height'], 4, 2, 24),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: c.hair),
                    FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: duration <= 0
                          ? 0
                          : (position / duration).clamp(0.0, 1.0),
                      child: ColoredBox(color: color(p['color'], c.fg)),
                    ),
                  ],
                ),
              ),
            ),
          );
        case 'spacer':
          result = SizedBox(height: number(p['height'], 16, 0, 160));
        case 'divider':
          result = Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: SizedBox(
              height: .5,
              child: ColoredBox(color: color(p['color'], c.hair)),
            ),
          );
        case 'setting':
          result = PluginParameter(
            plugin: plugin,
            field: plugin.mobile.settings.firstWhere((f) => f.key == p['key']),
          );
        default:
          result = const SizedBox.shrink();
      }
      return result;
    }

    return RepaintBoundary(
      child: render(surface.root) ?? const SizedBox.shrink(),
    );
  }

  List<PluginAction>? _flatten(
    InstalledPlugin plugin,
    String id, [
    int depth = 0,
  ]) {
    final action = plugin.mobile.actions[id];
    if (action == null || depth > 4) return null;
    if (action.type != 'sequence') return [action];
    final result = <PluginAction>[];
    for (final child in action.steps) {
      final actions = _flatten(plugin, child, depth + 1);
      if (actions == null) return null;
      result.addAll(actions);
      if (result.length > 24) return null;
    }
    return result;
  }

  bool _allowed(
    PluginController controller,
    InstalledPlugin plugin,
    String id,
  ) {
    final actions = _flatten(plugin, id);
    return plugin.enabled &&
        actions != null &&
        actions.every(
          (a) =>
              (a.permission == null || plugin.allows(a.permission!)) &&
              (a.type != 'script' || controller.scriptsAvailable),
        );
  }

  Future<void> _execute(
    PluginController controller,
    String pluginId,
    String actionId,
  ) async {
    final plugin = controller.find(pluginId);
    if (plugin == null || !_allowed(controller, plugin, actionId)) return;
    setState(() => _busy = true);
    try {
      for (final action in _flatten(plugin, actionId)!) {
        final current = controller.find(pluginId);
        if (!mounted ||
            current == null ||
            !_allowed(controller, current, actionId)) {
          break;
        }
        switch (action.type) {
          case 'script':
            await controller.scriptAction(pluginId, action.target);
          case 'page':
            openPluginPage(context, pluginId, surfaceId: action.target);
          case 'toast':
            showEchoToast(context, action.target);
          default:
            controller.transport(action);
        }
      }
    } on Object {
      if (mounted) showEchoToast(context, context.l10n.pluginError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

extension on double {
  double? takeFinite() => isFinite ? this : null;
}
