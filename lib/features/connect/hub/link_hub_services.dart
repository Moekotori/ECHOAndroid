import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/toast.dart';
import '../../../l10n/localization.dart';
import '../../library/device_library_page.dart';
import '../../listening/listening_page.dart';
import '../wifi_receive_page.dart';
import '../offline_center_page.dart';
import '../../player/player_controller.dart';
import '../link_collection_sync_page.dart';
import '../ios_playlist_sync_page.dart';
import '../link_diagnostics_page.dart';
import '../link_personal_sync_page.dart';
import '../link_song_actions.dart';
import '../link_transfers_page.dart';
import '../pc_catalog_page.dart';
import '../pc_queue_page.dart';
import '../playback_continuation.dart';
import '../remote_controller.dart';
import 'cast_outputs.dart';
import 'hub_models.dart';
import 'link_directory.dart';

/// 互联中心用到的本机能力。样例模式全部为空，页面退回样例行为。
@immutable
class LinkHubServices {
  const LinkHubServices({
    this.phone,
    this.library,
    this.listening,
    this.cast,
    this.wifiTransfer,
    this.iosAudio,
  });

  /// 原生播放器：续播、PC 曲库在手机播放。
  final PlayerController? phone;

  /// 本机 Room 曲库：共享、投送、传歌落盘。
  final LocalMusicLibrary? library;
  final ListeningRooms? listening;
  final WifiTransfer? wifiTransfer;
  final IosAudioFiles? iosAudio;

  /// DLNA / Chromecast 输出。
  final CastOutputs? cast;
}

/// 设备行的副标题：连接状态 + 地址。
String peerSubtitle(BuildContext context, LinkPeer peer) {
  final l10n = context.l10n;
  final address = peer.address ?? '';
  return switch (peer.state) {
    PeerState.connected => address,
    PeerState.connecting || PeerState.pairing => l10n.connecting,
    PeerState.offline => '${l10n.offline} · $address',
    _ when peer.libraryOnly => l10n.linkPeerReadOnly(address),
    PeerState.discovered => l10n.linkPeerNew(address),
    _ when peer.paired => l10n.linkPeerPaired(address),
    _ => l10n.linkPeerDirect(address),
  };
}

String? linkAddLabel(BuildContext context, LinkAddResult result, String name) {
  final l10n = context.l10n;
  return switch (result) {
    LinkAddResult.connected || LinkAddResult.superseded => null,
    LinkAddResult.needsPairing => l10n.linkPairRequired,
    LinkAddResult.pairingRejected => l10n.linkPairExpired,
    LinkAddResult.accessDenied => l10n.linkTestAuthorizeAgain,
    LinkAddResult.localNetworkDenied => l10n.castLocalNetworkPermission,
    LinkAddResult.invalid => l10n.computerAddressHint,
    LinkAddResult.unreachable => l10n.deviceUnreachable(name),
  };
}

/// 已连接电脑的各项入口，复用正式页面。只在真实会话里可用。
class LinkDeviceActions {
  LinkDeviceActions(this.context, this.remote, this.services);
  final BuildContext context;
  final RemoteController remote;
  final LinkHubServices services;

  CompanionSession? get session => remote.companion;
  LinkDevice? get device => remote.connectedDevice;

  bool get canControl => device?.canControlPlayback == true;
  bool get canBrowse =>
      session != null && (remote.pcOutputOnly || services.phone != null);
  bool get canTransfer =>
      session?.transfers.hasStorage == true && device?.canTransferSongs == true;

  /// 收藏与歌单同步、听歌状态同步各按 PC 公告的能力显示。
  bool get canSync =>
      (services.library != null ||
          services.iosAudio != null &&
              device?.capabilities['collectionSync'] == 2) &&
      canControl &&
      device?.capabilities['librarySync'] == true;
  bool get canPersonalSync =>
      services.library != null &&
      canControl &&
      device?.capabilities['personalState'] == true;
  bool get syncNeedsPairing =>
      device?.authorization == LinkAuthorization.direct;
  bool get canPresence =>
      (services.library != null ||
          services.iosAudio != null && services.phone != null) &&
      canControl &&
      device?.capabilities['phonePresence'] == true;
  LinkPhoneLibrary? get sharing => canControl ? session?.phoneLibrary : null;

  void _push(Widget page) => Navigator.of(
    context,
  ).push(CupertinoPageRoute<void>(builder: (_) => page));

  void openDiagnostics() {
    if (session case final s?) {
      _push(LinkDiagnosticsPage(session: s, remote: remote));
    }
  }

  void openQueue() {
    if (session case final s?) _push(PcQueuePage(remote: remote, session: s));
  }

  void openCatalog() {
    if (session case final s?) {
      _push(
        PcCatalogPage(
          session: s,
          remote: remote,
          phone: services.phone,
          library: services.library,
        ),
      );
    }
  }

  void openTransfers() {
    if (session case final s? when s.transfers.hasStorage) {
      _push(
        LinkTransfersPage(
          remote: remote,
          session: s,
          library: services.library,
        ),
      );
    }
  }

  void openCollectionSync() {
    if (session case final s?) {
      final audio = services.iosAudio;
      _push(
        audio == null
            ? LinkCollectionSyncPage(remote: remote, session: s)
            : IosPlaylistSyncPage(remote: remote, session: s, audio: audio),
      );
    }
  }

  void openPersonalSync() {
    if (session case final s?) {
      _push(LinkPersonalSyncPage(remote: remote, session: s));
    }
  }

  void openListening() {
    if (services.listening case final rooms?) {
      _push(ListeningPage(service: rooms));
    }
  }

  void openOffline() => _push(const OfflineCenterPage());

  void openWifiTransfer() {
    if (services.wifiTransfer case final transfer?) {
      _push(WifiReceivePage(transfer: transfer));
    }
  }

  /// 从本机曲库挑一首投送到电脑播放。
  Future<void> castPhoneSongs() async {
    final target = session;
    if (target == null) return;
    final selection = remote.outputSelection;
    bool current() =>
        identical(target, session) && remote.outputSelection == selection;
    if (services.library case final library?) {
      _push(
        DeviceLibraryPage(
          library: library,
          onSelectTrack: (track) => castLocalTrack(
            context,
            remote,
            track.id,
            expectedSession: target,
            isCurrent: current,
          ),
        ),
      );
    } else if (services.iosAudio case final audio?) {
      try {
        final id = await pickIosLinkTrack(
          context,
          audio,
          context.l10n.linkCastTrack,
          current,
        );
        if (context.mounted && current() && id != null) {
          await castLocalTrack(
            context,
            remote,
            id,
            expectedSession: target,
            isCurrent: current,
          );
        }
      } on Exception {
        if (context.mounted && current()) {
          showEchoToast(context, context.l10n.linkFailure);
        }
      }
    }
  }

  Future<void> openWeb({required bool bigScreen}) async {
    final s = session;
    if (s == null) return;
    final opened = await const EchoLinkPlatform().openWebPage(
      s.target.origin,
      bigScreen: bigScreen,
    );
    if (!opened && context.mounted) {
      showEchoToast(context, context.l10n.linkFailure);
    }
  }

  /// 电脑正在播的歌能否转到手机接着播。
  bool get canResumeOnPhone {
    final now = remote.connectedPlayback;
    return services.phone != null &&
        canControl &&
        now != null &&
        canContinuePcTrack(now, session);
  }

  /// 手机正在播的是这台电脑的歌时，可以交回电脑接着播。
  bool get canResumeOnPc {
    final phone = services.phone;
    final s = session;
    final d = device;
    if (phone == null || s == null || d == null || !canControl) return false;
    return phone.nativeState.linkSourceKey == linkPlaybackSourceKey(s, d) &&
        phone.nativeState.linkTrackId != null;
  }

  bool get _queueHandoff =>
      services.library != null ||
      (services.iosAudio != null &&
          device?.capabilities['guardedQueueHandoff'] == true);

  void resumeOnPhone() {
    final phone = services.phone;
    if (phone == null) return;
    remote.continuePlayback(
      (session, isCurrent) => !_queueHandoff
          ? continueOnPhone(session, phone, isCurrent)
          : handoffQueueToPhone(session, phone, isCurrent),
      onPc: false,
    );
  }

  void resumeOnPc() {
    final phone = services.phone;
    if (phone == null) return;
    remote.continuePlayback(
      (session, isCurrent) => !_queueHandoff
          ? continueOnPc(session, phone, isCurrent)
          : handoffQueueToPc(
              session,
              phone,
              isCurrent,
              onPartial: () {
                if (context.mounted) {
                  showEchoToast(context, context.l10n.linkQueuePartial);
                }
              },
            ),
      onPc: true,
    );
  }
}
