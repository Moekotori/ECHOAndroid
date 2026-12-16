import 'dart:async';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/echo_switch.dart';
import '../../design/glass.dart';
import '../../design/presence.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';
import 'settings_rows.dart' show SettingRowBody, settingsAccent;
import 'settings_scaffold.dart';

class LastFmSettingsPage extends StatefulWidget {
  const LastFmSettingsPage({super.key});

  @override
  State<LastFmSettingsPage> createState() => _LastFmSettingsPageState();
}

class _LastFmSettingsPageState extends State<LastFmSettingsPage>
    with WidgetsBindingObserver {
  static const _accounts = ScrobbleAccounts();
  late final StreamSubscription<Map<Object?, Object?>> _subscription;
  Map<Object?, Object?>? _status;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscription = _accounts.status.listen(
      (event) {
        final next = event['lastfm'];
        if (!mounted || next is! Map<Object?, Object?>) return;
        final first = _status == null;
        setState(() => _status = next);
        if (first &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          _resumeAuthorization();
        }
      },
      onError: (Object _) {
        if (mounted) setState(() => _error = 'scrobbleAccountFailed');
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_subscription.cancel());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resumeAuthorization();
  }

  bool _flag(String key) => _status?[key] == true;
  String _text(String key) => _status?[key] as String? ?? '';
  int _count(String key) => _status?[key] as int? ?? 0;

  void _resumeAuthorization() {
    if (_flag('authorizing') && !_busy) {
      unawaited(_run(() => _accounts.finishLastFm(automatic: true)));
    }
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await operation();
    } on PlatformException catch (error) {
      if (mounted) setState(() => _error = error.code);
    } on Exception {
      if (mounted) setState(() => _error = 'scrobbleAccountFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final url = await _accounts.beginLastFm();
    if (url == null || !await const ExternalLinks().open(url)) {
      throw const FormatException();
    }
  }

  String _time(BuildContext context, String key) {
    final value = _status?[key] as int?;
    if (value == null || value <= 0) return context.l10n.lastFmNeverSent;
    final date = DateTime.fromMillisecondsSinceEpoch(value);
    final locale = MaterialLocalizations.of(context);
    return '${locale.formatShortDate(date)} ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(date))}';
  }

  Widget _group(List<Widget> rows) => GlassCard(
    radius: 20,
    margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    ),
  );

  Widget _toggle(
    String label,
    LastFmOption option, {
    String? detail,
    bool allowed = true,
  }) => SettingRowBody(
    label: label,
    sub: detail,
    trailing: EchoSwitch(
      value: _flag(option.name),
      activeColor: settingsAccent(context),
      onChanged: _busy || !allowed
          ? null
          : (value) {
              unawaited(_run(() => _accounts.setLastFmOption(option, value)));
            },
    ),
  );

  Widget _actions(List<Widget> buttons) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
    child: Wrap(spacing: 8, runSpacing: 4, children: buttons),
  );

  Widget _button(
    String label,
    Future<void> Function() action, {
    bool enabled = true,
  }) => TextButton(
    onPressed: !_busy && enabled ? () => _run(action) : null,
    child: Text(label),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final enabled = _flag('enabled');
    final connected = _flag('connected');
    final pending = _flag('authorizing');
    final available = enabled && connected;
    final phase = _text('importPhase');
    final running = phase == 'running';
    final username = _text('username');
    final account = !enabled
        ? l.lastFmDisabled
        : connected
        ? l.lastFmConnectedAs(username)
        : pending
        ? l.scrobbleFinishInBrowser
        : l.disconnected;
    final title = _text('trackTitle');
    final progress = title.isEmpty
        ? l.lastFmNoActiveTrack
        : [
            [
              _text('trackArtist'),
              title,
            ].where((text) => text.isNotEmpty).join(' · '),
            l.lastFmActiveProgress(
              _count('playedSeconds'),
              _count('thresholdSeconds'),
            ),
          ].join('\n');
    final importProgress = switch (phase) {
      'running' => l.lastFmImportProgress(
        _flag('importingPlayCounts') ? l.lastFmPlayCounts : l.lastFmFavorites,
        _count('processed'),
      ),
      'completed' || 'cancelled' || 'failed' => [
        switch (phase) {
          'cancelled' => l.lastFmImportCancelled,
          'failed' => l.lastFmImportFailed,
          _ => l.lastFmImportComplete,
        },
        l.lastFmImportCounts(
          _count('processed'),
          _count('matched'),
          _count('unmatched'),
          _count('ambiguous'),
          _count('favoritesAdded'),
          _count('countsUpdated'),
        ),
      ].join('\n'),
      _ => l.lastFmImportHelp,
    };
    final syncDetail = !_flag('loveSync')
        ? l.lastFmLoveHelp
        : [
            if (!available)
              l.lastFmLoveConnect
            else if (_flag('loveScanning'))
              l.lastFmLoveScanning
            else
              l.lastFmLoveCounts(_count('loveSynced'), _count('lovePending')),
            if (_status?['loveLastSynced'] != null)
              l.lastFmLoveLast(_time(context, 'loveLastSynced')),
            if (_flag('loveCapacityReached'))
              l.lastFmLoveFull
            else if (_flag('loveFailed'))
              l.lastFmLoveFailed,
          ].join('\n');
    final error = switch (_error) {
      'lastFmApprovalPending' => l.scrobbleFinishInBrowser,
      'lastFmAuthorizationExpired' ||
      'lastFmSessionExpired' => l.lastFmAuthExpired,
      'lastFmApplicationUnavailable' => l.lastFmAppUnavailable,
      final String _ => l.scrobbleAccountFailed,
      _ when _flag('reportFailed') => l.lastFmReportFailed,
      _ => null,
    };
    return LargeTitleScaffold(
      title: 'Last.fm',
      onBack: () => Navigator.of(context).maybePop(),
      slivers: [
        if (_status == null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Swap(
                child: error == null
                    ? const LinearProgressIndicator(key: ValueKey('loading'))
                    : Text(error, key: ValueKey(error)),
              ),
            ),
          )
        else
          SliverList.list(
            children: [
              _group([
                _toggle('Last.fm', LastFmOption.enabled, detail: account),
                _actions([
                  if (!connected) _button(l.connect, _connect),
                  if (pending) ...[
                    _button(
                      l.scrobbleFinishAuthorization,
                      _accounts.finishLastFm,
                    ),
                    _button(l.cancel, () => _accounts.disconnect('lastfm')),
                  ],
                  _button(l.lastFmRefresh, _accounts.refreshLastFm),
                  if (connected)
                    _button(l.disconnect, () => _accounts.disconnect('lastfm')),
                ]),
                // 出错说明展开淡入，换文字时淡入替换，恢复后收起。
                Swap(
                  resize: true,
                  alignment: AlignmentDirectional.topStart,
                  child: error == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          key: ValueKey(error),
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                          child: Text(
                            error,
                            style: TextStyle(color: EchoColors.of(context).fg2),
                          ),
                        ),
                ),
              ]),
              _group([
                SettingRowBody(label: l.lastFmImport, sub: importProgress),
                _actions([
                  if (running)
                    _button(l.cancel, _accounts.cancelLastFmImport)
                  else
                    _button(
                      l.lastFmStartImport,
                      _accounts.importLastFm,
                      enabled: available,
                    ),
                ]),
                _toggle(
                  l.lastFmLove,
                  LastFmOption.loveSync,
                  detail: syncDetail,
                  allowed: available || _flag('loveSync'),
                ),
              ]),
              // 打开 Last.fm 后才有的状态组，开关时展开、收起。
              Presence(
                visible: enabled,
                child: _group([
                  SettingRowBody(
                    label: l.lastFmLastNowPlaying,
                    sub: _time(context, 'lastNowPlaying'),
                  ),
                  SettingRowBody(
                    label: l.lastFmLastScrobble,
                    sub: _time(context, 'lastScrobble'),
                  ),
                  SettingRowBody(label: l.lastFmCurrentTrack, sub: progress),
                  if (_count('queued') > 0)
                    SettingRowBody(label: l.scrobbleQueued(_count('queued'))),
                ]),
              ),
              _group([
                _toggle(
                  l.lastFmNowPlaying,
                  LastFmOption.nowPlaying,
                  detail: l.lastFmNowPlayingHelp,
                ),
                _toggle(
                  l.lastFmScrobble,
                  LastFmOption.scrobble,
                  detail: l.lastFmScrobbleHelp,
                ),
              ]),
            ],
          ),
      ],
    );
  }
}
