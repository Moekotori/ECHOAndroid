import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/localization.dart';
import '../../design/swap.dart';

class TrackLyricsSearch extends StatefulWidget {
  const TrackLyricsSearch({
    super.key,
    required this.title,
    required this.artist,
    required this.search,
  });

  final String title, artist;
  final Future<List<LocalLyricsCandidate>> Function(String title, String artist)
  search;

  @override
  State<TrackLyricsSearch> createState() => _TrackLyricsSearchState();
}

class _TrackLyricsSearchState extends State<TrackLyricsSearch> {
  late final _title = TextEditingController(text: widget.title);
  late final _artist = TextEditingController(text: widget.artist);
  final _form = GlobalKey<FormState>();
  List<LocalLyricsCandidate>? _results;
  bool _busy = false;
  bool _networkError = false;
  bool _error = false;

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _results = null;
      _networkError = false;
      _error = false;
    });
    try {
      final results = await widget.search(
        _title.text.trim(),
        _artist.text.trim(),
      );
      if (mounted) setState(() => _results = results);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _networkError = error.code == 'lyricsNetworkUnavailable';
          _error = !_networkError;
        });
      }
    } on Exception {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AlertDialog(
      title: Text(l.searchTrackLyrics),
      scrollable: true,
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              TextFormField(
                controller: _title,
                enabled: !_busy,
                decoration: InputDecoration(labelText: l.trackTitle),
                textInputAction: TextInputAction.next,
                inputFormatters: [LengthLimitingTextInputFormatter(512)],
                validator: (text) => text == null || text.trim().isEmpty
                    ? l.lyricsSearchTitleRequired
                    : null,
              ),
              TextFormField(
                controller: _artist,
                enabled: !_busy,
                decoration: InputDecoration(labelText: l.artist),
                textInputAction: TextInputAction.search,
                inputFormatters: [LengthLimitingTextInputFormatter(512)],
                onFieldSubmitted: (_) => _search(),
              ),
              BusyBar(busy: _busy),
              // 每次搜索的结果整块淡入，高度一并过渡。
              Swap(
                resize: true,
                alignment: Alignment.topCenter,
                child: Column(
                  key: ValueKey((_networkError, _error, _results)),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 12,
                  children: [
                    if (_networkError) Text(l.lyricsNetworkUnavailable),
                    if (_error) Text(l.searchSourceFailed),
                    if (_results case final results?)
                      if (results.isEmpty)
                        Text(l.noLyricsMatches)
                      else
                        for (final candidate in results)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              [
                                candidate.title,
                                if (candidate.artist.isNotEmpty)
                                  candidate.artist,
                              ].join(' · '),
                            ),
                            subtitle: Text(_details(context, candidate)),
                            onTap: () => Navigator.pop(context, candidate),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(onPressed: _busy ? null : _search, child: Text(l.search)),
      ],
    );
  }

  String _details(BuildContext context, LocalLyricsCandidate candidate) {
    final l = context.l10n;
    final preview = candidate.lyrics.preview;
    final seconds = candidate.durationMs ~/ 1000;
    return [
      if (candidate.source.isNotEmpty) candidate.source,
      if (candidate.album.isNotEmpty) candidate.album,
      if (seconds > 0)
        '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
      if (preview != null)
        if (preview.lines.any((line) => line.words.isNotEmpty))
          l.lyricsWordTiming
        else if (preview.synced)
          l.lyricsLineTiming
        else
          l.lyricsNoTiming,
    ].join(' · ');
  }
}
