import 'dart:convert';

import 'plugin_appearance.dart';

/// A versioned mobile UI contract shared by installed scripts and the preview.
/// Unknown types/permissions fail closed instead of silently gaining abilities.
class PluginManifest {
  PluginManifest._(
    this.settings,
    this.surfaces,
    this.actions,
    this.appearances,
  );
  final List<PluginSetting> settings;
  final List<PluginSurface> surfaces;
  final Map<String, PluginAction> actions;
  final Map<AppearanceKind, List<PluginAppearance>> appearances;
  static final empty = PluginManifest._([], [], {}, {});

  factory PluginManifest.parse(String source) {
    if (source.length > 262144) throw const FormatException('界面声明超过 256 KB');
    final json = object(jsonDecode(source));
    if (json['api'] != 1) throw const FormatException('不支持的 mobile.api');
    final settings = list(
      json['settings'],
      48,
    ).map(PluginSetting.parse).toList();
    _unique(settings.map((s) => s.key));
    final actions = <String, PluginAction>{};
    final rawActions = object(json['actions'] ?? {});
    if (rawActions.length > 64) throw const FormatException('操作过多');
    for (final entry in rawActions.entries) {
      identifier(entry.key);
      actions[entry.key] = PluginAction.parse(entry.value);
    }
    var nodes = 0;
    PluginNode parseNode(Object? value, int depth) {
      if (++nodes > 256 || depth > 10) {
        throw const FormatException('界面最多 256 个节点、10 层');
      }
      final j = object(value);
      final type = label(j['type'], 24);
      if (!const {
        'column',
        'row',
        'card',
        'text',
        'button',
        'cover',
        'progress',
        'spacer',
        'divider',
        'setting',
      }.contains(type)) {
        throw FormatException('不支持的控件：$type');
      }
      for (final key in ['text', 'label', 'color', 'background', 'align']) {
        if (j[key] != null) label(j[key], key == 'text' ? 2000 : 200);
      }
      for (final key in ['size', 'gap', 'padding', 'radius', 'height']) {
        if (j[key] != null &&
            !(j[key] is num && (j[key] as num).isFinite) &&
            !(j[key] is String && (j[key] as String).length <= 100)) {
          throw FormatException('无效的 $key');
        }
      }
      if (j['action'] case final String action) {
        if (!actions.containsKey(action)) {
          throw FormatException('找不到操作：$action');
        }
      } else if (j['action'] != null) {
        throw const FormatException('action 必须是操作 ID');
      }
      if (type == 'setting' && !settings.any((s) => s.key == j['key'])) {
        throw const FormatException('找不到参数');
      }
      if (j['when'] != null) {
        final when = object(j['when']);
        final field = settings.where((s) => s.key == when['key']).firstOrNull;
        if (field == null || !field.accepts(when['equals'])) {
          throw const FormatException('无效的显示条件');
        }
      }
      final children = list(
        j['children'],
        32,
      ).map((v) => parseNode(v, depth + 1)).toList();
      if (children.isNotEmpty &&
          !const {'row', 'column', 'card'}.contains(type)) {
        throw const FormatException('此控件不能包含子控件');
      }
      return PluginNode(type, j, children);
    }

    final surfaces = <PluginSurface>[];
    for (final value in list(json['surfaces'], 16)) {
      final j = object(value);
      final slot = label(j['slot'], 12);
      if (!const {'home', 'player', 'page'}.contains(slot)) {
        throw FormatException('不支持的插槽：$slot');
      }
      surfaces.add(
        PluginSurface(
          identifier(j['id']),
          label(j['title'], 80),
          slot,
          parseNode(j['root'], 0),
        ),
      );
    }
    _unique(surfaces.map((s) => s.id));
    for (final action in actions.values) {
      if (action.type == 'page' &&
          !surfaces.any((s) => s.slot == 'page' && s.id == action.target)) {
        throw const FormatException('页面操作的目标不存在');
      }
      if (action.steps.any((id) => !actions.containsKey(id))) {
        throw const FormatException('组合操作引用了不存在的操作');
      }
    }
    void checkAction(String id, Set<String> path, int depth) {
      if (depth > 4 || path.contains(id)) {
        throw const FormatException('组合操作存在循环或嵌套过深');
      }
      for (final child in actions[id]!.steps) {
        checkAction(child, {...path, id}, depth + 1);
      }
    }

    for (final id in actions.keys) {
      checkAction(id, {}, 0);
    }
    return PluginManifest._(
      List.unmodifiable(settings),
      List.unmodifiable(surfaces),
      Map.unmodifiable(actions),
      PluginAppearance.parse(json, settings),
    );
  }

  static Map<String, Object?> object(Object? value) {
    if (value is! Map || value.keys.any((k) => k is! String)) {
      throw const FormatException('需要 JSON 对象');
    }
    return Map<String, Object?>.from(value);
  }

  static List<Object?> list(Object? value, int max) {
    if (value == null) return [];
    if (value is! List || value.length > max) {
      throw FormatException('列表上限为 $max');
    }
    return value;
  }

  static String label(Object? value, int max) {
    if (value is! String || value.isEmpty || value.length > max) {
      throw const FormatException('文字为空或超出长度限制');
    }
    return value;
  }

  static String identifier(Object? value) {
    final id = label(value, 80);
    if (!RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(id)) {
      throw const FormatException('无效的 ID');
    }
    return id;
  }

  static void _unique(Iterable<String> ids) {
    if (ids.toSet().length != ids.length) throw const FormatException('ID 重复');
  }
}

class PluginSetting {
  PluginSetting(
    this.key,
    this.label,
    this.type,
    this.initial,
    this.min,
    this.max,
    this.options,
  );
  final String key, label, type;
  final Object initial;
  final double min, max;
  final List<String> options;
  factory PluginSetting.parse(Object? value) {
    final j = PluginManifest.object(value);
    final type = PluginManifest.label(j['type'], 12);
    if (!const {'toggle', 'slider', 'choice', 'text', 'color'}.contains(type)) {
      throw const FormatException('不支持的参数类型');
    }
    final min = (j['min'] as num?)?.toDouble() ?? 0;
    final max = (j['max'] as num?)?.toDouble() ?? 100;
    if (!min.isFinite ||
        !max.isFinite ||
        min >= max ||
        min < -100000 ||
        max > 100000) {
      throw const FormatException('参数范围无效');
    }
    final options = PluginManifest.list(
      j['options'],
      32,
    ).map((v) => PluginManifest.label(v, 100)).toList();
    if (type == 'choice' &&
        (options.isEmpty || options.toSet().length != options.length)) {
      throw const FormatException('选项为空或重复');
    }
    final field = PluginSetting(
      PluginManifest.identifier(j['key']),
      PluginManifest.label(j['label'], 80),
      type,
      j['default'] ?? (throw const FormatException('参数缺少默认值')),
      min,
      max,
      List.unmodifiable(options),
    );
    if (!field.accepts(field.initial)) throw const FormatException('参数默认值无效');
    return field;
  }
  bool accepts(Object? v) => switch (type) {
    'toggle' => v is bool,
    'slider' => v is num && v.isFinite && v >= min && v <= max,
    'choice' => options.contains(v),
    'color' =>
      v is String && RegExp(r'^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$').hasMatch(v),
    'text' => v is String && v.length <= 1000,
    _ => false,
  };
}

class PluginSurface {
  const PluginSurface(this.id, this.title, this.slot, this.root);
  final String id, title, slot;
  final PluginNode root;
  String get permission => 'ui.$slot';
}

class PluginNode {
  const PluginNode(this.type, this.props, this.children);
  final String type;
  final Map<String, Object?> props;
  final List<PluginNode> children;
}

class PluginAction {
  const PluginAction(this.type, this.target, this.amount, this.steps);
  final String type, target;
  final int amount;
  final List<String> steps;
  factory PluginAction.parse(Object? value) {
    final j = PluginManifest.object(value);
    final type = PluginManifest.label(j['type'], 20);
    if (!const {
      'play',
      'pause',
      'toggle',
      'next',
      'previous',
      'seek',
      'seekRelative',
      'page',
      'script',
      'toast',
      'sequence',
    }.contains(type)) {
      throw const FormatException('不支持的操作类型');
    }
    final target = j['target'] == null
        ? ''
        : PluginManifest.label(j['target'], 1000);
    if (const {'page', 'script'}.contains(type)) {
      PluginManifest.identifier(target);
    }
    final amount = j['amount'] ?? 0;
    if (amount is! int ||
        amount.abs() > 86400000 ||
        type == 'seek' && amount < 0) {
      throw const FormatException('定位时间无效');
    }
    final steps = PluginManifest.list(
      j['steps'],
      8,
    ).map(PluginManifest.identifier).toList();
    if (type != 'sequence' && steps.isNotEmpty) {
      throw const FormatException('操作类型不支持 steps');
    }
    return PluginAction(type, target, amount, List.unmodifiable(steps));
  }
  String? get permission => switch (type) {
    'play' ||
    'pause' ||
    'toggle' ||
    'next' ||
    'previous' ||
    'seek' ||
    'seekRelative' => 'playback.control',
    'script' || 'page' => 'ui.page',
    _ => null,
  };
}
