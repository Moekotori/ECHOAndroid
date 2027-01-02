import 'dart:async';

import 'package:echo_link/echo_link.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/echo_switch.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'remote_controller.dart';

class PcPluginsPage extends StatefulWidget {
  const PcPluginsPage({super.key, required this.remote, required this.session});
  final RemoteController remote;
  final CompanionSession session;

  @override
  State<PcPluginsPage> createState() => _PcPluginsPageState();
}

class _PcPluginsPageState extends State<PcPluginsPage>
    with WidgetsBindingObserver {
  late final _target = widget.remote.sessionKey;
  List<LinkPlugin>? _plugins;
  Completer<void>? _request;
  Timer? _poll;
  String? _error;
  bool _foreground = true;
  bool get _online =>
      identical(widget.remote.companion, widget.session) &&
      widget.remote.sessionKey == _target &&
      widget.remote.connectedDevice?.canControlPlugins == true;
  late bool _connected;

  @override
  void initState() {
    super.initState();
    _connected = _online;
    WidgetsBinding.instance.addObserver(this);
    widget.remote.addListener(_sync);
    _load();
  }

  void _stop() {
    _poll?.cancel();
    _request?.complete();
    _request = null;
    _plugins = null;
    _error = null;
  }

  void _sync() {
    if (_connected == _online) return;
    _connected = _online;
    setState(_stop);
    if (_connected) _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (_foreground == resumed) return;
    _foreground = resumed;
    if (resumed) {
      _load();
    } else {
      setState(_stop);
    }
  }

  @override
  void dispose() {
    widget.remote.removeListener(_sync);
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  Future<void> _load({
    LinkPlugin? change,
    (String, bool)? expected,
    int remaining = 8,
  }) async {
    if (!_online || !_foreground || _request != null) return;
    _poll?.cancel();
    final request = Completer<void>();
    setState(() {
      _request = request;
      _error = null;
    });
    final api = widget.session.plugins;
    try {
      if (change != null) {
        expected = (change.id, !change.enabled);
        await api.setEnabled(change, !change.enabled, abort: request.future);
        if (request.isCompleted) return;
      }
      final plugins = await api.read(abort: request.future);
      if (!mounted || request.isCompleted || !_online) return;
      _plugins = plugins;
      final target = plugins.where((p) => p.id == expected?.$1).firstOrNull;
      final busy = expected == null
          ? plugins.any((p) => p.busy)
          : target?.busy == true;
      if (busy && remaining > 0) {
        _poll = Timer(const Duration(milliseconds: 650), () {
          _load(expected: expected, remaining: remaining - 1);
        });
      } else if (!busy && expected != null && target?.enabled != expected.$2) {
        showEchoToast(context, context.l10n.pluginError);
      }
    } on Object catch (error) {
      if (request.isCompleted) return;
      _plugins = null;
      _error = error is LinkException ? error.code ?? 'failed' : 'failed';
    } finally {
      if (!request.isCompleted) setState(() => _request = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final rows = _plugins;
    final refresh = _connected && _request == null ? () => _load() : null;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.pcPlugins),
        actions: [
          IconButton(
            onPressed: refresh,
            icon: const Icon(Icons.refresh),
            tooltip: l10n.reload,
          ),
        ],
      ),
      body: !_connected
          ? Center(child: Text(l10n.remoteConnectionInterrupted))
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(switch (_error) {
                    'plugin_host_unavailable' => l10n.pcPluginUnavailable,
                    'plugin_not_approved' => l10n.pcPluginApproval,
                    'plugin_busy' => l10n.pcPluginBusy,
                    _ => l10n.pluginError,
                  }),
                  TextButton(onPressed: refresh, child: Text(l10n.retry)),
                ],
              ),
            )
          : rows == null
          ? const Center(child: CircularProgressIndicator())
          : rows.isEmpty
          ? Center(child: Text(l10n.pcPluginEmpty))
          : ListView.builder(
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final plugin = rows[index];
                final detail = [
                  if (plugin.version.isNotEmpty) plugin.version,
                  if (!plugin.approved)
                    l10n.pcPluginApproval
                  else if (plugin.busy)
                    l10n.pcPluginBusy,
                ].join(' · ');
                final allowed = plugin.canChange && _request == null;
                return ListTile(
                  key: ValueKey(plugin.id),
                  enabled: allowed,
                  title: Text(plugin.title.isEmpty ? plugin.id : plugin.title),
                  subtitle: detail.isEmpty ? null : Text(detail),
                  onTap: allowed ? () => _load(change: plugin) : null,
                  trailing: EchoSwitch(
                    value: plugin.enabled,
                    activeColor: Theme.of(context).colorScheme.primary,
                    onChanged: allowed ? (_) => _load(change: plugin) : null,
                  ),
                );
              },
            ),
    );
  }
}
