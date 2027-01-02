import 'package:echo_link/echo_link.dart';
import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/toast.dart';
import '../../l10n/localization.dart';
import '../player/player_controller.dart';
import 'link_song_actions.dart';
import 'remote_controller.dart';

/// Both the player and Devices bind the action to the displayed occurrence.
/// Switching the remote control alone never calls this path.
final class PhoneHandoff {
  PhoneHandoff._(this._remote, this._session, this.device, this._player)
    : _state = _player.nativeState,
      _target = _remote.sessionKey;

  final Object _target;
  final RemoteController _remote;
  final CompanionSession _session;
  final LinkDevice device;
  final PlayerController _player;
  final LocalPlaybackSnapshot _state;

  static PhoneHandoff? capture(
    RemoteController? remote,
    PlayerController? player,
  ) {
    final session = remote?.companion;
    final device = remote?.connectedDevice;
    if (remote == null ||
        session == null ||
        device == null ||
        !device.canControlPlayback ||
        player == null ||
        !player.isNative ||
        !player.isLocalLibraryTrack ||
        player.nativeState.queueIndex == null ||
        player.nativeState.trackId != player.track?.id ||
        session.phoneLibrary == null) {
      return null;
    }
    return PhoneHandoff._(remote, session, device, player);
  }

  bool get canSendQueue =>
      device.capabilities['phoneQueuePosition'] == true &&
      (_state.hasNext || _state.hasPrevious);

  bool get _sameDevice =>
      _target == _remote.sessionKey &&
      identical(_remote.companion, _session) &&
      _remote.connectedDevice?.canControlPlayback == true &&
      _remote.connectedDevice?.id == device.id;

  bool _isCurrent() =>
      _sameDevice &&
      _player.isLocalLibraryTrack &&
      _player.track?.id == _state.trackId &&
      _player.nativeState.queueIndex == _state.queueIndex &&
      _player.nativeState.queueRevision == _state.queueRevision;

  Future<void> send(BuildContext context, {bool queue = false}) async {
    if (!context.mounted || !_sameDevice) return;
    final l10n = context.l10n;
    void report(String message) {
      if (context.mounted && _sameDevice) showEchoToast(context, message);
    }

    if (!_isCurrent() || (queue && !canSendQueue)) {
      report(l10n.queueChanged);
      return;
    }
    await _remote.sendHandoff(_session, () async {
      final id = _state.trackId!;
      List<String>? ids;
      var startIndex = 0;
      var accepted = false;
      try {
        if (queue) {
          final index = _state.queueIndex;
          if (index == null || index < 0) {
            report(l10n.queueChanged);
            return;
          }
          final start = index > 15 ? index - 15 : 0;
          final page = await const LocalPlaybackQueue().window(
            offset: start,
            limit: 50,
            revision: _state.queueRevision,
          );
          if (!_isCurrent() || page[index]?.id != id) {
            report(l10n.queueChanged);
            return;
          }
          startIndex = index - start;
          ids = page.tracks
              .skip(start - page.offset)
              .take(50)
              .map((row) => row.id)
              .toList();
        }
        if (!context.mounted) return;
        accepted = await castLocalTrack(
          context,
          _remote,
          id,
          currentPositionMs: () => _player.position.inMilliseconds,
          queue: ids,
          startIndex: startIndex,
          expectedSession: _session,
          isCurrent: () =>
              _isCurrent() && _player.nativeState.playing == _state.playing,
        );
        if (!accepted || !_isCurrent()) return;
        if (_player.playing || _player.buffering) {
          await const LocalPlaybackQueue().pauseHandoff(
            revision: _state.queueRevision,
            index: _state.queueIndex!,
            trackId: id,
          );
        }
        if (!_isCurrent()) return;
        _remote.setRemoteMode(true);
        report(l10n.castSentToPc(device.name));
      } on LinkException catch (error) {
        report(
          error.code == 'queueChanged' || error.code == 'stale_queue'
              ? l10n.queueChanged
              : error.code == 'mobileHandoffNotReady'
              ? l10n.linkQueueHandoffNotReady
              : l10n.linkFailure,
        );
      } on PlatformException catch (error) {
        report(
          error.code == 'queueChanged'
              ? l10n.queueChanged
              : accepted
              ? l10n.castCheckPhone(device.name)
              : l10n.linkFailure,
        );
      } on Exception {
        report(accepted ? l10n.castCheckPhone(device.name) : l10n.linkFailure);
      }
    });
  }
}
