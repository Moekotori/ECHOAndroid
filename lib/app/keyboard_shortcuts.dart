import 'package:flutter/services.dart';

import '../features/connect/hub/cast_outputs.dart';
import '../features/connect/remote_controller.dart';
import '../features/player/player_controller.dart';

enum EchoKeyboardShortcut {
  home(tab: 0),
  library(tab: 1),
  link(tab: 2),
  settings(tab: 3),
  search,
  help,
  playPause(playback: true),
  previous(playback: true),
  next(playback: true),
  seekBackward(playback: true),
  seekForward(playback: true);

  const EchoKeyboardShortcut({this.tab, this.playback = false});

  final int? tab;
  final bool playback;

  static EchoKeyboardShortcut? match(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.synthesized ||
        !keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return null;
    }
    if (keyboard.isShiftPressed) {
      return switch (event.logicalKey) {
        LogicalKeyboardKey.arrowLeft => seekBackward,
        LogicalKeyboardKey.arrowRight => seekForward,
        _ => null,
      };
    }
    return switch (event.logicalKey) {
      LogicalKeyboardKey.digit1 => home,
      LogicalKeyboardKey.digit2 => library,
      LogicalKeyboardKey.digit3 => link,
      LogicalKeyboardKey.digit4 || LogicalKeyboardKey.comma => settings,
      LogicalKeyboardKey.keyF => search,
      LogicalKeyboardKey.slash => help,
      LogicalKeyboardKey.space => playPause,
      LogicalKeyboardKey.arrowLeft => previous,
      LogicalKeyboardKey.arrowRight => next,
      _ => null,
    };
  }

  void runPlayback({
    required PlayerController player,
    required RemoteController remote,
    required CastOutputs? cast,
  }) {
    final casting = cast?.active;
    final remoteMode =
        casting == null && remote.remoteMode && remote.canUseRemoteMode;
    final computer = remoteMode ? remote.connectedPlayback : null;
    if (casting == null &&
        (remoteMode ? computer == null : player.track == null)) {
      return;
    }

    switch (this) {
      case playPause:
        if (casting != null) {
          cast!.toggle();
        } else if (remoteMode) {
          remote.toggle();
        } else {
          player.toggle();
        }
      case previous || next:
        final forward = this == next;
        final delta = forward ? 1 : -1;
        if (casting != null) {
          if (forward ? casting.canNext : casting.canPrevious) {
            cast!.skip(delta);
          }
        } else if (remoteMode) {
          remote.skip(delta);
        } else if (forward) {
          player.next();
        } else {
          player.previous();
        }
      case seekBackward || seekForward:
        final delta = this == seekForward ? 10000 : -10000;
        if (casting != null) {
          if (casting.durationMs > 0) {
            cast!.seek(
              (casting.positionAt(DateTime.now()) + delta).clamp(
                0,
                casting.durationMs,
              ),
            );
          }
        } else if (computer != null) {
          if (computer.durationMs > 0) {
            final positionMs = (remote.progress() * computer.durationMs)
                .round();
            remote.seek(
              (positionMs + delta).clamp(0, computer.durationMs),
              playbackId: computer.playbackId,
            );
          }
        } else if (!player.isRadio && player.duration > Duration.zero) {
          player.seek(
            Duration(
              milliseconds: (player.position.inMilliseconds + delta).clamp(
                0,
                player.duration.inMilliseconds,
              ),
            ),
          );
        }
      default:
        break;
    }
  }
}
