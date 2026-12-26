import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/adaptive_layout.dart';
import '../../design/sheet_frame.dart';
import '../../design/sheet_pull.dart';
import '../../design/swap.dart';
import '../../l10n/localization.dart';

String cloudError(BuildContext context, Object? error) {
  final l10n = context.l10n;
  return switch (error is PlatformException ? error.code : '') {
    'invalidAddress' => l10n.cloudInvalidAddress,
    'navidromeBadResponse' ||
    'navidromeUnsupported' => l10n.navidromeBadResponse,
    'navidromePlaylistChanged' => l10n.navidromePlaylistChanged,
    'navidromeKeyNeedsUsername' => l10n.navidromeKeyNeedsUsername,
    'navidromeReportChanged' => l10n.parityReportChanged,
    'navidromeQueueMismatch' => l10n.parityQueueMismatch,
    'navidromeQueueChanged' => l10n.navidromeQueueChanged,
    'navidromeOfflineFull' => l10n.parityOfflineFull,
    'navidromeOfflineFolder' => l10n.navidromeOfflineDirectoryError,
    'navidromeOfflineWifiRequired' => l10n.navidromeOfflineWifiRequired,
    'zconnectLoginRequired' => l10n.navidromeZConnectRequired,
    'invalidInput' => l10n.cloudInvalidInput,
    'accessDenied' => l10n.cloudAccessDenied,
    'notWebDav' => l10n.cloudNotWebDav,
    'folderMissing' || 'sourceMissing' => l10n.cloudFolderMissing,
    'network' => l10n.cloudNetworkError,
    'rateLimited' => l10n.cloudRateLimited,
    'directoryTooLarge' => l10n.cloudDirectoryTooLarge,
    'oneDriveUnavailable' => l10n.cloudOneDriveSetup,
    'oneDriveAuthorization' => l10n.cloudOneDriveAuthorization,
    'googleUnavailable' => l10n.cloudGoogleUnavailable,
    'googleConfiguration' => l10n.cloudGoogleConfiguration,
    'removeExistingAccount' => l10n.cloudRemoveExistingAccount,
    'authorizationBusy' => l10n.cloudAuthorizationBusy,
    'saveFailed' => l10n.cloudSaveFailed,
    'cancelled' => l10n.cloudAuthorizationCancelled,
    _ => l10n.cloudUnavailable,
  };
}

bool navidromeZConnectAddress(String raw) {
  final uri = Uri.tryParse(raw.trim());
  return uri != null &&
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      RegExp(r'^remote-access-[0-9]{1,32}\.zconnect\.cn$').hasMatch(uri.host);
}

Future<void> openNavidromeZConnect(
  BuildContext context,
  NavidromeLibrary library,
  String address,
) => library.authorizeZConnect(
  address: address,
  title: context.l10n.navidromeZConnect,
  done: context.l10n.navidromeZConnectDone,
  cancel: context.l10n.cancel,
);

Future<bool?> showCloudConnectionSheet(
  BuildContext context,
  CloudLibrary library,
  CloudProvider provider, {
  CloudSource? source,
  NavidromeLibrary? navidrome,
}) => showModalBottomSheet<bool>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  constraints: echoSheetConstraints,
  showDragHandle: true,
  sheetAnimationStyle: sheetMotion(context),
  builder: (_) => SheetPullDown(
    child: _CloudConnectionSheet(
      library: library,
      provider: provider,
      source: source,
      navidrome: navidrome,
    ),
  ),
);

class _CloudConnectionSheet extends StatefulWidget {
  const _CloudConnectionSheet({
    required this.library,
    required this.provider,
    this.source,
    this.navidrome,
  });

  final CloudLibrary library;
  final CloudProvider provider;
  final CloudSource? source;
  final NavidromeLibrary? navidrome;

  @override
  State<_CloudConnectionSheet> createState() => _CloudConnectionSheetState();
}

class _CloudConnectionSheetState extends State<_CloudConnectionSheet> {
  late final _address = TextEditingController(text: widget.source?.endpoint);
  late final _user = TextEditingController(text: widget.source?.username);
  final _password = TextEditingController();
  late bool _apiKey = widget.source?.apiKey ?? false;
  bool _busy = false;
  bool _tested = false;
  Object? _error;

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  void _reset(String _) => setState(() {
    _error = null;
    _tested = false;
  });

  Future<void> _zconnect() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _tested = false;
    });
    try {
      await openNavidromeZConnect(context, widget.navidrome!, _address.text);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit({required bool save}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _tested = false;
    });
    try {
      if (widget.navidrome case final library?) {
        await library.login(
          address: _address.text,
          username: _user.text,
          password: _password.text,
          save: save,
          apiKey: _apiKey,
        );
      } else {
        await widget.library.loginWithPassword(
          widget.provider,
          address: _address.text,
          username: _user.text,
          password: _password.text,
          save: save,
        );
      }
      if (!mounted) return;
      if (save) {
        Navigator.of(context).pop(true);
      } else {
        setState(() => _tested = true);
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final server = widget.provider == CloudProvider.navidrome;
    final requiredUser =
        (server && !_apiKey) || widget.provider == CloudProvider.fnMusic;
    final requiredPassword = widget.provider.mediaServer;
    final valid =
        !_busy &&
        _address.text.trim().isNotEmpty &&
        (!requiredUser || _user.text.trim().isNotEmpty) &&
        (!requiredPassword ||
            (_apiKey ? _password.text.trim() : _password.text).isNotEmpty);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.addNamedItem(widget.provider.label),
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(switch (widget.provider) {
                CloudProvider.navidrome => l10n.navidromeConnectionHint,
                CloudProvider.alist => l10n.cloudAListDescription,
                _ => l10n.cloudWebDavDescription,
              }, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              TextField(
                controller: _address,
                readOnly: widget.source != null,
                enabled: !_busy,
                autocorrect: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: l10n.cloudAddress,
                  hintText: switch (widget.provider) {
                    CloudProvider.navidrome => 'https://music.example.com',
                    CloudProvider.alist => 'https://openlist.example.com',
                    CloudProvider.smb => 'smb://nas.local/Music',
                    _ => 'https://cloud.example.com/dav/',
                  },
                ),
                onChanged: _reset,
              ),
              const SizedBox(height: 12),
              if (widget.navidrome != null &&
                  navidromeZConnectAddress(_address.text))
                OutlinedButton.icon(
                  onPressed: _busy ? null : _zconnect,
                  icon: const Icon(Icons.key_outlined),
                  label: Text(l10n.navidromeZConnect),
                ),
              TextField(
                controller: _user,
                readOnly: widget.source != null,
                enabled: !_busy,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: _reset,
                decoration: InputDecoration(
                  labelText: l10n.cloudUsername,
                  helperText: server && _apiKey && widget.source == null
                      ? l10n.navidromeKeyUsernameHint
                      : null,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onChanged: _reset,
                decoration: InputDecoration(
                  labelText: _apiKey ? l10n.parityApiKey : l10n.cloudPassword,
                ),
              ),
              const SizedBox(height: 12),
              if (server)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.parityApiKey),
                  value: _apiKey,
                  onChanged: _busy
                      ? null
                      : (value) {
                          setState(() {
                            _apiKey = value;
                            _tested = false;
                            _error = null;
                          });
                        },
                ),
              BusyBar(busy: _busy),
              // 测试结果或错误出现时展开淡入，换文字时淡入替换，清空时收起。
              Swap(
                resize: true,
                alignment: AlignmentDirectional.topStart,
                child: _error != null || _tested
                    ? Text(
                        key: ValueKey((_tested, _error)),
                        _tested
                            ? (server
                                  ? l10n.navidromeConnected
                                  : l10n.cloudConnectionSucceeded)
                            : cloudError(context, _error),
                        style: _tested
                            ? null
                            : TextStyle(color: theme.colorScheme.error),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: valid ? () => _submit(save: false) : null,
                    child: Text(l10n.cloudTestConnection),
                  ),
                  FilledButton(
                    onPressed: valid ? () => _submit(save: true) : null,
                    child: Text(l10n.save),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
