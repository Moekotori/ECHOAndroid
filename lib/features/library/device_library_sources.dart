import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/page_memory.dart';

import '../../app/tab_reselect.dart';

import '../../design/morph_tabs.dart';
import '../../l10n/localization.dart';
import '../connect/pc_catalog_page.dart';
import '../connect/remote_controller.dart';
import '../connect/remote_mode_toggle.dart';
import '../player/player_controller.dart';
import 'device_library_page.dart';

class DeviceLibrarySources extends StatefulWidget {
  const DeviceLibrarySources({
    super.key,
    required this.library,
    required this.remote,
  });

  final LocalMusicLibrary library;
  final RemoteController remote;

  @override
  State<DeviceLibrarySources> createState() => _DeviceLibrarySourcesState();
}

class _DeviceLibrarySourcesState extends State<DeviceLibrarySources> {
  CompanionSession? _openedSession;
  late final _memory = PageMemory.maybeOf(context);
  late String? _preferredPc = _memory?.read<String>('android-library/pc');
  bool _showPc = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.remote,
    child: DeviceLibraryPage(library: widget.library),
    builder: (context, local) {
      final device = widget.remote.connectedDevice;
      final session = widget.remote.companion;
      if (!identical(_openedSession, session) &&
          session != null &&
          device?.id != null &&
          device!.id == _preferredPc) {
        _openedSession = session;
        _showPc = true;
      }
      final opened = session != null && identical(_openedSession, session);
      final showPc = device != null && opened && _showPc;
      return Column(
        children: [
          if (device != null && session != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                MediaQuery.paddingOf(context).top + 4,
                20,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: MorphTabs(
                      labels: [context.l10n.local, device.name],
                      index: showPc ? 1 : 0,
                      onChanged: (index) => setState(() {
                        _showPc = index == 1;
                        if (_showPc) _openedSession = session;
                        _preferredPc = _showPc ? device.id : null;
                        _memory?.write('android-library/pc', _preferredPc);
                      }),
                    ),
                  ),
                  if (showPc && device.canControlPlayback)
                    const RemoteModeToggle(),
                ],
              ),
            ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: device != null,
              child: IndexedStack(
                index: showPc ? 1 : 0,
                sizing: StackFit.expand,
                children: [
                  TabReselectBoundary(active: !showPc, child: local!),
                  if (opened)
                    TabReselectBoundary(
                      active: showPc,
                      child: PcCatalogPage(
                        key: ObjectKey(session),
                        session: session,
                        remote: widget.remote,
                        phone: PlayerScope.read(context),
                        library: widget.library,
                        embedded: true,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}
