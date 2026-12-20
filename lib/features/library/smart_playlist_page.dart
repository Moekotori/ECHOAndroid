import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/edit_scaffold.dart';
import '../../design/motion.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'device_playlist_actions.dart';

class SmartPlaylistPage extends StatefulWidget {
  const SmartPlaylistPage({super.key, this.initial});
  final Map<String, Object?>? initial;
  @override
  State<SmartPlaylistPage> createState() => _RuleState();
}

class _RuleState extends State<SmartPlaylistPage> {
  static const _bounds = {
    'rating': 5,
    'days': 36500,
    'yearMin': 9999,
    'yearMax': 9999,
    'secondsMin': 86400,
    'secondsMax': 86400,
  };

  final _form = GlobalKey<FormState>();
  final _fields = <String, GlobalKey<FormFieldState<String>>>{};
  final _focus = <String, FocusNode>{};
  final _changed = <String, String>{};
  late final _defaults = <String, Object>{
    'sort': widget.initial?['sort'] as String? ?? 'Title',
    'favorite': widget.initial?['favorite'] == true,
    'any': widget.initial?['any'] == true,
  };
  late final _options = Map.of(_defaults);
  bool _busy = false, _validated = false;

  String _initial(String key) => widget.initial?[key]?.toString() ?? '';
  String _text(String key) => (_changed[key] ?? _initial(key)).trim();

  bool get _dirty =>
      _changed.keys.any((k) => _text(k) != _initial(k).trim()) ||
      _options.keys.any((k) => _options[k] != _defaults[k]);

  @override
  void dispose() {
    for (final node in _focus.values) {
      node.dispose();
    }
    super.dispose();
  }

  String? _validate(AppLocalizations l, String key) {
    final s = _text(key);
    if (key == 'name' && s.isEmpty) return l.libraryValueRequired;
    final max = _bounds[key];
    if (max == null || s.isEmpty) return null;
    final n = int.tryParse(s);
    if (n == null || n < 0 || n > max) return '0–$max';
    // 与 Android 规则一致，0 和空白都表示这一端不限。
    if (n == 0) return null;
    if (key == 'yearMax' && (int.tryParse(_text('yearMin')) ?? 0) > n) {
      return l.smartYearOrder;
    }
    if (key == 'secondsMax' && (int.tryParse(_text('secondsMin')) ?? 0) > n) {
      return l.smartDurationOrder;
    }
    return null;
  }

  Future<void> _save() async {
    if (_busy) return;
    if (!_form.currentState!.validate()) {
      setState(() => _validated = true);
      final first = _fields.entries.firstWhere(
        (e) => e.value.currentState!.hasError,
      );
      _focus[first.key]!.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final field = first.value.currentContext;
        if (!mounted || field == null) return;
        Scrollable.ensureVisible(
          field,
          alignment: .28,
          duration: Motion.of(context, Motion.medium),
          curve: Motion.emphasized,
        );
      });
      return;
    }
    FocusScope.of(context).unfocus();
    final values = <String, Object?>{
      ...?widget.initial,
      ..._options,
      for (final k in _fields.keys)
        k: _bounds.containsKey(k) ? int.tryParse(_text(k)) ?? 0 : _text(k),
    };
    setState(() => _busy = true);
    try {
      await const LocalLibraryTools().createRule(values);
      localCollectionChanges.value++;
      if (mounted) {
        Navigator.pop(
          context,
          widget.initial == null ? null : values['name'] as String,
        );
      }
    } on Exception {
      if (mounted) showEchoToast(context, context.l10n.libraryActionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = {
      'name': l.libraryPlaylistName,
      'artist': l.libraryArtists,
      'album': l.albums,
      'genre': l.genre,
      'folder': l.folders,
      'format': l.format,
      'exclude': l.libraryExclude,
      'rating': l.libraryMinRating,
      'days': l.libraryUnplayedDays,
      'yearMin': l.libraryYearFrom,
      'yearMax': l.libraryYearTo,
      'secondsMin': l.libraryDurationFrom,
      'secondsMax': l.libraryDurationTo,
    };
    return EditScaffold(
      dirty: _dirty,
      saving: _busy,
      title: widget.initial == null ? l.librarySmartList : l.playlistEditRules,
      action: FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? l.tagSaving : l.save),
      ),
      body: Form(
        key: _form,
        autovalidateMode: _validated
            ? AutovalidateMode.always
            : AutovalidateMode.disabled,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(16),
          child: Column(
            spacing: 12,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final field in labels.entries)
                TextFormField(
                  key: _fields.putIfAbsent(
                    field.key,
                    () => GlobalKey<FormFieldState<String>>(),
                  ),
                  focusNode: _focus.putIfAbsent(field.key, FocusNode.new),
                  initialValue: _initial(field.key),
                  decoration: InputDecoration(
                    labelText: field.value,
                    counterText: '',
                    errorMaxLines: 3,
                  ),
                  maxLength: field.key == 'name' ? 100 : 120,
                  keyboardType: _bounds.containsKey(field.key)
                      ? TextInputType.number
                      : TextInputType.text,
                  validator: (_) => _validate(l, field.key),
                  onChanged: (value) {
                    final wasDirty = _dirty;
                    _changed[field.key] = value;
                    if (wasDirty != _dirty) setState(() {});
                  },
                ),
              for (final flag in {
                'favorite': l.libraryFavorites,
                'any': l.libraryAnyRule,
              }.entries)
                SwitchListTile(
                  title: Text(flag.value),
                  value: _options[flag.key] == true,
                  onChanged: (v) => setState(() => _options[flag.key] = v),
                ),
              DropdownButton<String>(
                isExpanded: true,
                value: _options['sort'] as String,
                items: [
                  for (final item in {
                    'Title': l.trackTitle,
                    'RecentlyAdded': l.recentlyAdded,
                    'MostPlayed': l.mostPlayedTracks,
                    'LeastPlayed': l.libraryLeastPlayed,
                  }.entries)
                    DropdownMenuItem(value: item.key, child: Text(item.value)),
                ],
                onChanged: (v) {
                  if (v != null) {
                    setState(() => _options['sort'] = v);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
