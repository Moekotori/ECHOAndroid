import 'dart:async';
import 'dart:convert';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../home/home_section.dart';
import '../player/player_controller.dart';
import '../settings/settings_store.dart';
import 'plugin_appearance.dart';
import 'plugin_manifest.dart';

class InstalledPlugin {
  InstalledPlugin({
    required this.id,
    required this.name,
    required this.version,
    required this.summary,
    this.enabled = false,
    this.requested = const [],
    this.grants = const {},
    this.error,
    this.logs = const [],
    this.page,
    PluginManifest? mobile,
    this.uiError,
    this.mobileSource,
  }) : mobile = mobile ?? PluginManifest.empty;
  final String id, name, version, summary;
  final bool enabled;
  final List<String> requested;
  final Set<String> grants;
  final String? error, uiError, mobileSource;
  final List<String> logs;
  final Map<String, Object?>? page;
  final PluginManifest mobile;
  factory InstalledPlugin.parse(
    Map<String, Object?> j, {
    InstalledPlugin? previous,
  }) {
    final source = j['mobile'] as String?;
    PluginManifest? mobile;
    String? uiError;
    if (previous != null && previous.mobileSource == source) {
      mobile = previous.mobile;
      uiError = previous.uiError;
    } else {
      try {
        if (j['mobile'] case final String source) {
          mobile = PluginManifest.parse(source);
        }
      } on Object {
        uiError = 'invalidMobile';
      }
    }
    return InstalledPlugin(
      id: j['id'] as String,
      name: j['name'] as String,
      version: j['version'] as String,
      summary: j['summary'] as String,
      enabled: j['enabled'] == true,
      requested: List<String>.from(j['requested'] as List),
      grants: Set<String>.from(j['grants'] as List),
      error: j['error'] as String?,
      logs: List<String>.from(j['logs'] as List),
      mobile: mobile,
      uiError: uiError,
      mobileSource: source,
      page: j['page'] == null
          ? null
          : Map<String, Object?>.from(j['page'] as Map),
    );
  }
  InstalledPlugin previewCopy({bool? enabled, Set<String>? grants}) =>
      InstalledPlugin(
        id: id,
        name: name,
        version: version,
        summary: summary,
        enabled: enabled ?? this.enabled,
        requested: requested,
        grants: grants ?? this.grants,
        mobile: mobile,
        uiError: uiError,
      );
  bool allows(String permission) =>
      enabled && requested.contains(permission) && grants.contains(permission);
  bool get providesSource => allows('source.provider') && allows('network');
}

typedef AppearanceEntry = ({
  InstalledPlugin plugin,
  PluginAppearance appearance,
});

typedef SurfaceEntry = ({InstalledPlugin plugin, PluginSurface surface});

/// App-owned installation state and user customizations. No page owns a runtime.
class PluginController extends ChangeNotifier {
  PluginController({
    required this.player,
    this.runtime,
    this.deviceHome = false,
    SettingsStore? store,
  }) : _store = store ?? MemorySettingsStore();
  final PlayerController player;
  final PluginRuntime? runtime;
  final bool deviceHome;
  final SettingsStore _store;
  StreamSubscription<Map<String, Object?>>? _subscription;
  List<InstalledPlugin> _plugins = [];
  Map<String, Object> _saved = {};
  final Map<String, String> _sentPreferences = {};
  Future<void> _writes = Future.value();
  Timer? _saveTimer, _progress;
  bool _dirty = false;
  bool _disposed = false, _foreground = true;
  bool loaded = false;
  String? failure;
  List<InstalledPlugin> get plugins => List.unmodifiable(_plugins);
  bool get scriptsAvailable => runtime != null;
  Iterable<InstalledPlugin> get sources =>
      scriptsAvailable ? _plugins.where((p) => p.providesSource) : const [];

  Future<void> start() async {
    try {
      _saved = await _store.load();
      if (_disposed) return;
      final runtime = this.runtime;
      if (runtime != null) {
        runtime.onTransport(_transport);
        _subscription = runtime.snapshots.listen(
          _apply,
          onError: (_) {
            if (!_disposed) {
              failure = 'runtime';
              notifyListeners();
            }
          },
        );
        final initial = await runtime.start();
        // Loaded stream snapshots may arrive while the start reply is in flight.
        if (!_disposed && !loaded) _apply(initial);
      } else {
        loaded = true;
        notifyListeners();
      }
      if (_disposed) return;
      player.addListener(_playbackChanged);
      _updateProgressSubscription();
    } on Object {
      if (!_disposed) {
        loaded = true;
        failure = 'runtime';
        notifyListeners();
      }
    }
  }

  void _apply(Map<String, Object?> data) {
    if (_disposed) return;
    final previous = {for (final plugin in _plugins) plugin.id: plugin};
    _plugins = (data['plugins'] as List)
        .map(
          (p) => InstalledPlugin.parse(
            Map<String, Object?>.from(p as Map),
            previous: previous[p['id']],
          ),
        )
        .toList();
    loaded = data['loaded'] == true;
    failure = null;
    for (final plugin in _plugins) {
      _syncPreferences(plugin);
    }
    _updateProgressSubscription();
    notifyListeners();
  }

  InstalledPlugin? find(String id) =>
      _plugins.where((p) => p.id == id).firstOrNull;
  Future<void> _run(Future<void> Function() work) async {
    try {
      await work();
    } on Object {
      if (!_disposed) {
        failure = 'operation';
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> enable(String id, bool value) => _run(() async {
    final plugin = find(id);
    if (plugin == null) return;
    if (runtime case final runtime?) {
      await runtime.setPreferences(id, values(plugin));
      await runtime.setEnabled(id, value);
    } else {
      _replace(plugin.previewCopy(enabled: value));
    }
  });
  Future<void> grant(String id, String permission, bool value) =>
      _run(() async {
        final plugin = find(id);
        if (plugin == null || !plugin.requested.contains(permission)) return;
        if (runtime case final runtime?) {
          await runtime.setGrant(id, permission, value);
        } else {
          _replace(
            plugin.previewCopy(
              grants: value
                  ? {...plugin.grants, permission}
                  : ({...plugin.grants}..remove(permission)),
            ),
          );
        }
      });
  void _replace(InstalledPlugin plugin) {
    _plugins = [
      for (final p in _plugins)
        if (p.id == plugin.id) plugin else p,
    ];
    _updateProgressSubscription();
    notifyListeners();
  }

  Future<void> delete(String id) => _run(() async {
    if (runtime case final runtime?) {
      await runtime.delete(id);
    } else {
      _plugins.removeWhere((p) => p.id == id);
      notifyListeners();
    }
    _saved.remove('values:$id');
    _sentPreferences.remove(id);
    for (final key in _saved.keys.toList()) {
      if (key.startsWith('hidden:$id/')) _saved.remove(key);
    }
    _scheduleSave();
  });
  Future<void> installExample() => _run(() async {
    if (runtime case final runtime?) {
      await _installAsset(runtime, 'custom-dashboard');
    } else {
      final source = await rootBundle.loadString(
        'examples/plugins/custom-dashboard/echo-plugin.json',
      );
      final j = PluginManifest.object(jsonDecode(source));
      if (_disposed) return;
      final record = InstalledPlugin(
        id: j['id'] as String,
        name: j['name'] as String,
        version: j['version'] as String,
        summary: j['summary'] as String,
        requested: List<String>.from(j['permissions'] as List),
        mobile: PluginManifest.parse(jsonEncode(j['mobile'])),
      );
      _plugins = [..._plugins.where((p) => p.id != record.id), record];
      notifyListeners();
    }
  });
  Future<void> installSourceExample() => _run(() async {
    if (runtime case final runtime?) {
      await _installAsset(runtime, 'custom-source');
    }
  });

  Future<void> _installAsset(PluginRuntime runtime, String name) async {
    final bytes = await rootBundle.load('assets/plugins/$name.zip');
    await runtime.install(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  }

  Future<PluginSourcePage> searchSource(String id, String query, int page) {
    final runtime = this.runtime;
    if (runtime == null || find(id)?.providesSource != true) {
      throw StateError('Plugin source is unavailable');
    }
    return runtime.searchSource(id, query, page);
  }

  Future<PluginSourcePage> browseSource(
    String id,
    String? collection,
    int page,
  ) {
    final runtime = this.runtime;
    if (runtime == null || find(id)?.providesSource != true) {
      throw StateError('Plugin source is unavailable');
    }
    return runtime.browseSource(id, collection, page);
  }

  Future<void> playSource(
    String id,
    PluginSourceTrack track, {
    PluginSourcePage? page,
    int? next,
    String? query,
    String? collectionId,
  }) {
    final runtime = this.runtime;
    if (runtime == null || find(id)?.providesSource != true) {
      throw StateError('Plugin source is unavailable');
    }
    return runtime.playSource(
      id,
      track,
      page: page,
      next: next,
      query: query,
      collectionId: collectionId,
    );
  }

  Future<void> submitSourceQueue(
    String id,
    List<PluginSourceTrack> tracks,
    PluginSourceQueueMode mode,
  ) {
    final runtime = this.runtime;
    if (runtime == null || find(id)?.providesSource != true) {
      throw StateError('Plugin source is unavailable');
    }
    return runtime.submitSourceQueue(id, tracks, mode);
  }

  Future<void> importPackage() => _run(() async {
    await runtime?.importPackage();
  });
  Future<bool> exportPackage(String id) async =>
      await runtime?.exportPackage(id) ?? false;
  Future<void> openPage(String id) async {
    final p = find(id);
    if (p?.allows('ui.page') == true) await runtime?.openPage(id);
  }

  Future<void> scriptAction(String id, String action) async {
    if (find(id)?.allows('ui.page') == true) await runtime?.action(id, action);
  }

  Map<String, Object> values(InstalledPlugin plugin) {
    Map<String, Object?> saved = {};
    try {
      saved = PluginManifest.object(
        jsonDecode(_saved['values:${plugin.id}'] as String? ?? '{}'),
      );
    } on Object {
      /* A malformed local preference falls back to the schema. */
    }
    return {
      for (final field in plugin.mobile.settings)
        field.key: field.accepts(saved[field.key])
            ? saved[field.key]!
            : field.initial,
    };
  }

  void setValue(String id, String key, Object value) {
    final plugin = find(id);
    final field = plugin?.mobile.settings
        .where((f) => f.key == key)
        .firstOrNull;
    if (plugin == null || field == null || !field.accepts(value)) return;
    final next = values(plugin)..[key] = value;
    _saved['values:$id'] = jsonEncode(next);
    _scheduleSave();
    _syncPreferences(plugin);
    notifyListeners();
  }

  void resetValues(String id) {
    _saved.remove('values:$id');
    final plugin = find(id);
    if (plugin != null) _syncPreferences(plugin);
    _scheduleSave();
    notifyListeners();
  }

  void _syncPreferences(InstalledPlugin plugin) {
    final prefs = values(plugin);
    final encoded = jsonEncode(prefs);
    if (runtime == null || _sentPreferences[plugin.id] == encoded) return;
    _sentPreferences[plugin.id] = encoded;
    unawaited(
      runtime!.setPreferences(plugin.id, prefs).catchError((Object _) {
        _sentPreferences.remove(plugin.id);
      }),
    );
  }

  List<AppearanceEntry> appearanceOptions(AppearanceKind kind) => [
    for (final plugin in _plugins)
      for (final appearance
          in plugin.mobile.appearances[kind] ?? const <PluginAppearance>[])
        (plugin: plugin, appearance: appearance),
  ];

  String appearanceKey(AppearanceEntry entry) =>
      '${entry.plugin.id}/${entry.appearance.id}';

  String? selectedAppearance(AppearanceKind kind) =>
      _saved['appearance:${kind.name}'] as String?;

  AppearanceEntry? activeAppearance(AppearanceKind kind) {
    final key = selectedAppearance(kind);
    if (key == null) return null;
    return appearanceOptions(kind)
        .where(
          (entry) =>
              appearanceKey(entry) == key &&
              entry.plugin.allows(kind.permission),
        )
        .firstOrNull;
  }

  void selectAppearance(AppearanceKind kind, String? key) {
    if (key != null &&
        !appearanceOptions(kind).any(
          (entry) =>
              appearanceKey(entry) == key &&
              entry.plugin.allows(kind.permission),
        )) {
      return;
    }
    _saved.remove('appearance:${kind.name}');
    if (key != null) _saved['appearance:${kind.name}'] = key;
    _scheduleSave();
    notifyListeners();
  }

  List<HomeSection> get homeSections =>
      deviceHome ? HomeSection.device : HomeSection.sample;

  List<String> orderedComponents(String slot) {
    final defaults = [
      ...surfaces(slot, includeUnavailable: true).map(surfaceKey),
      if (slot == 'home') ...homeSections.map((section) => section.key),
    ];
    final available = defaults.toSet();
    return [
      ..._order(slot).where(available.remove),
      ...defaults.where(available.contains),
    ];
  }

  bool componentHidden(String key) => _saved['hidden:$key'] == true;

  void setComponentHidden(String key, bool hidden) {
    if (componentHidden(key) == hidden) return;
    _saved['hidden:$key'] = hidden;
    _scheduleSave();
    notifyListeners();
  }

  void moveComponent(String slot, String key, int direction) {
    final from = orderedComponents(slot).indexOf(key);
    reorderComponent(slot, from, from + direction);
  }

  /// Moves the component at [from] so it ends up at index [to].
  void reorderComponent(String slot, int from, int to) {
    final entries = orderedComponents(slot);
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= entries.length ||
        to >= entries.length) {
      return;
    }
    entries.insert(to, entries.removeAt(from));
    _saved['order:$slot'] = jsonEncode(entries);
    _scheduleSave();
    notifyListeners();
  }

  bool get hasHomeLayoutChanges =>
      _order('home').isNotEmpty ||
      orderedComponents('home').any(componentHidden);

  /// 只保存本次重置涉及的首页排序和显隐。撤销不碰插件授权、设置或其他页面。
  VoidCallback resetHomeLayout() {
    final keys = [
      'order:home',
      for (final key in orderedComponents('home')) 'hidden:$key',
    ];
    final before = <String, Object>{
      for (final key in keys)
        if (_saved.containsKey(key)) key: _saved[key]!,
    };
    for (final key in keys) {
      _saved.remove(key);
    }
    _scheduleSave();
    notifyListeners();
    return () {
      if (hasHomeLayoutChanges) return;
      _saved.addAll(before);
      _scheduleSave();
      notifyListeners();
    };
  }

  String surfaceKey(SurfaceEntry entry) =>
      '${entry.plugin.id}/${entry.surface.id}';
  bool hidden(SurfaceEntry entry) => componentHidden(surfaceKey(entry));
  void setHidden(SurfaceEntry entry, bool value) =>
      setComponentHidden(surfaceKey(entry), value);

  List<SurfaceEntry> surfaces(String slot, {bool includeUnavailable = false}) {
    final entries = <SurfaceEntry>[
      for (final p in _plugins)
        for (final s in p.mobile.surfaces)
          if (s.slot == slot && (includeUnavailable || p.allows(s.permission)))
            (plugin: p, surface: s),
    ];
    final order = _order(slot);
    int rank(SurfaceEntry e) {
      final i = order.indexOf(surfaceKey(e));
      return i < 0 ? 10000 : i;
    }

    entries.sort((a, b) {
      final comparison = rank(a).compareTo(rank(b));
      return comparison == 0
          ? surfaceKey(a).compareTo(surfaceKey(b))
          : comparison;
    });
    return includeUnavailable
        ? entries
        : entries.where((e) => !hidden(e)).toList();
  }

  List<String> _order(String slot) {
    try {
      return List<String>.from(
        jsonDecode(_saved['order:$slot'] as String? ?? '[]') as List,
      );
    } on Object {
      return [];
    }
  }

  /// Grants and enabled state never travel with a customization preset.
  String exportConfiguration() => const JsonEncoder.withIndent('  ').convert({
    'format': 'echo-mobile-customization',
    'version': 1,
    'plugins': {for (final p in _plugins) p.id: values(p)},
    'appearance': {
      for (final kind in AppearanceKind.values)
        kind.name: selectedAppearance(kind),
    },
    'layout': {
      for (final slot in ['home', 'player', 'page'])
        slot: {
          'order': orderedComponents(slot),
          'hidden': orderedComponents(slot).where(componentHidden).toList(),
        },
    },
  });
  void importConfiguration(String text) {
    if (text.length > 262144) throw const FormatException('配置过大');
    final j = PluginManifest.object(jsonDecode(text));
    if (j['format'] != 'echo-mobile-customization' || j['version'] != 1) {
      throw const FormatException('不支持的配置');
    }
    final plugins = PluginManifest.object(j['plugins']);
    final pending = <String, Object>{};
    for (final p in _plugins) {
      if (!plugins.containsKey(p.id)) continue;
      final v = PluginManifest.object(plugins[p.id]);
      if (v.keys.any((k) => !p.mobile.settings.any((s) => s.key == k))) {
        throw const FormatException('配置包含未知参数');
      }
      for (final s in p.mobile.settings) {
        if (v.containsKey(s.key) && !s.accepts(v[s.key])) {
          throw const FormatException('配置参数无效');
        }
      }
      pending['values:${p.id}'] = jsonEncode(v);
    }
    final layout = PluginManifest.object(j['layout']);
    for (final slot in ['home', 'player', 'page']) {
      if (!layout.containsKey(slot)) continue;
      final l = PluginManifest.object(layout[slot]);
      final order = PluginManifest.list(
        l['order'],
        512,
      ).map((v) => PluginManifest.label(v, 180)).toList();
      final hidden = PluginManifest.list(
        l['hidden'],
        512,
      ).map((v) => PluginManifest.label(v, 180)).toSet();
      if (order.toSet().length != order.length) {
        throw const FormatException('排序重复');
      }
      pending['order:$slot'] = jsonEncode(order);
      for (final key in orderedComponents(slot)) {
        // Older presets only list plugin cards.
        if (key.startsWith('builtin:') &&
            !order.contains(key) &&
            !hidden.contains(key)) {
          continue;
        }
        pending['hidden:$key'] = hidden.contains(key);
      }
    }
    final cleared = <String>[];
    if (j.containsKey('appearance')) {
      final appearance = PluginManifest.object(j['appearance']);
      for (final kind in AppearanceKind.values) {
        if (!appearance.containsKey(kind.name)) continue;
        final key = 'appearance:${kind.name}';
        final value = appearance[kind.name];
        if (value == null) {
          cleared.add(key);
        } else {
          final id = PluginManifest.label(value, 170).split('/');
          if (id.length != 2) {
            throw const FormatException('Invalid appearance reference');
          }
          for (final part in id) {
            PluginManifest.identifier(part);
          }
          pending[key] = value as String;
        }
      }
    }
    for (final key in cleared) {
      _saved.remove(key);
    }
    _saved.addAll(
      pending,
    ); // Commit only after the entire preset has validated.
    for (final p in _plugins) {
      _syncPreferences(p);
    }
    _scheduleSave();
    notifyListeners();
  }

  Map<String, Object> playbackValues() => {
    'title': player.track?.title ?? '',
    'artist': player.track?.artist ?? '',
    'album': player.track?.album ?? '',
    'playing': player.playing,
    'positionMs': player.position.inMilliseconds,
    'durationMs': player.track?.duration.inMilliseconds ?? 0,
  };
  void _transport(String command, int? positionMs) {
    switch (command) {
      case 'play':
        if (!player.playing) player.toggle();
      case 'pause':
        if (player.playing) player.toggle();
      case 'toggle':
        player.toggle();
      case 'next':
        player.next();
      case 'previous':
        player.previous();
      case 'seek':
        player.seek(
          Duration(
            milliseconds: (positionMs ?? 0).clamp(
              0,
              player.track?.duration.inMilliseconds ?? 0,
            ),
          ),
        );
    }
  }

  void transport(PluginAction action) => _transport(
    action.type == 'seekRelative' ? 'seek' : action.type,
    action.type == 'seekRelative'
        ? player.position.inMilliseconds + action.amount
        : action.amount,
  );

  void _playbackChanged() {
    if (runtime == null ||
        !_foreground ||
        !_plugins.any((p) => p.allows('playback.read'))) {
      return;
    }
    unawaited(
      runtime!.updatePlayback(playbackValues()).catchError((Object _) {}),
    );
  }

  void _updateProgressSubscription() {
    final wanted =
        _foreground &&
        runtime != null &&
        _plugins.any((p) => p.allows('playback.read'));
    if (wanted && _progress != null) return;
    _progress?.cancel();
    _progress = null;
    if (!wanted) return;
    _playbackChanged();
    _progress = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _playbackChanged(),
    );
  }

  void setForeground(bool value) {
    _foreground = value;
    _updateProgressSubscription();
  }

  void _scheduleSave() {
    _dirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(flush()),
    );
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (!_dirty) return _writes;
    _dirty = false;
    final values = Map<String, Object>.of(_saved);
    late final Future<void> write;
    write = _writes.then((_) async {
      try {
        await _store.save(values);
        if (!_disposed && failure == 'save' && identical(write, _writes)) {
          failure = null;
          notifyListeners();
        }
      } on Object {
        if (identical(write, _writes)) _dirty = true;
        if (!_disposed) {
          failure = 'save';
          notifyListeners();
        }
      }
    });
    return _writes = write;
  }

  @override
  void dispose() {
    _disposed = true;
    _progress?.cancel();
    _saveTimer?.cancel();
    player.removeListener(_playbackChanged);
    unawaited(_subscription?.cancel());
    unawaited(flush());
    unawaited(runtime?.close().catchError((Object _) {}));
    super.dispose();
  }
}

class PluginScope extends InheritedNotifier<PluginController> {
  const PluginScope({
    super.key,
    required PluginController controller,
    required super.child,
  }) : super(notifier: controller);
  static PluginController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PluginScope>()?.notifier;
  static PluginController read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PluginScope>()!.notifier!;
}
