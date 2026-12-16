import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';
import '../../l10n/localization.dart';
import '../../design/toast.dart';
import 'device_playlist_actions.dart';

class SmartPlaylistPage extends StatefulWidget {
  const SmartPlaylistPage({super.key, this.initial});
  final Map<String, Object?>? initial;
  @override
  State<SmartPlaylistPage> createState() => _RuleState();
}

class _RuleState extends State<SmartPlaylistPage> {
  final form = GlobalKey<FormState>();
  late final values = <String, Object?>{'sort': 'Title', ...?widget.initial};
  bool busy = false;
  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    form.currentState!.save();
    setState(() => busy = true);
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
      if (mounted) setState(() => busy = false);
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
    const bounds = {
      'rating': 5,
      'days': 36500,
      'yearMin': 9999,
      'yearMax': 9999,
      'secondsMin': 86400,
      'secondsMax': 86400,
    };
    return Scaffold(
      appBar: AppBar(title: Text(l.librarySmartList)),
      body: AbsorbPointer(
        absorbing: busy,
        child: Form(
          key: form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final field in labels.entries)
                  TextFormField(
                    initialValue: values[field.key]?.toString(),
                    decoration: InputDecoration(
                      labelText: field.value,
                      counterText: '',
                    ),
                    maxLength: field.key == 'name' ? 100 : 120,
                    keyboardType: bounds.containsKey(field.key)
                        ? TextInputType.number
                        : TextInputType.text,
                    validator: (value) {
                      final s = (value ?? '').trim();
                      if (field.key == 'name' && s.isEmpty) {
                        return l.libraryValueRequired;
                      }
                      final max = bounds[field.key];
                      final n = int.tryParse(s);
                      if (max != null &&
                          s.isNotEmpty &&
                          (n == null || n < 0 || n > max)) {
                        return '0–$max';
                      }
                      return null;
                    },
                    onSaved: (value) {
                      final s = (value ?? '').trim();
                      values[field.key] = bounds.containsKey(field.key)
                          ? int.tryParse(s) ?? 0
                          : s;
                    },
                  ),
                for (final flag in {
                  'favorite': l.libraryFavorites,
                  'any': l.libraryAnyRule,
                }.entries)
                  SwitchListTile(
                    title: Text(flag.value),
                    value: values[flag.key] == true,
                    onChanged: (v) => setState(() => values[flag.key] = v),
                  ),
                DropdownButton<String>(
                  value: values['sort'] as String,
                  items: [
                    for (final item in {
                      'Title': l.trackTitle,
                      'RecentlyAdded': l.recentlyAdded,
                      'MostPlayed': l.mostPlayedTracks,
                      'LeastPlayed': l.libraryLeastPlayed,
                    }.entries)
                      DropdownMenuItem(
                        value: item.key,
                        child: Text(item.value),
                      ),
                  ],
                  onChanged: (v) => setState(() => values['sort'] = v),
                ),
                FilledButton(onPressed: save, child: Text(l.save)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
