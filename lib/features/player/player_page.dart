import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import '../../design/echo_haptics.dart';
import '../../design/page_memory.dart';

import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show Drag;
import 'package:material_ui/material_ui.dart';

import '../../design/spring_chime/art.dart';
import '../../design/spring_chime/companion.dart';
import '../../design/spring_chime/jacket.dart';

import '../../design/adaptive_layout.dart';
import '../../design/toast.dart';
import '../connect/connected_device.dart';
import '../connect/phone_handoff.dart';
import '../library/device_playlist_actions.dart';
import '../../design/colors.dart';
import '../../design/cover_art.dart';
import '../../design/cover_crossfade.dart';
import '../../design/cover_tint.dart';
import '../../design/motion.dart';
import '../../design/pressable.dart';
import '../../design/sheet_pull.dart';
import '../../design/single_pointer_guard.dart';
import '../duo/duo_display.dart';
import '../library/track.dart';
import '../lyrics/backdrops/ambient_backdrop.dart';
import '../lyrics/backdrops/spring_chime_backdrop.dart';
import '../lyrics/backdrops/poster_palette.dart';
import '../lyrics/backdrops/retro_player_backdrop.dart';
import '../lyrics/lyric_line.dart';
import '../lyrics/lyrics_management.dart';
import '../lyrics/lyrics_appearance.dart';
import '../lyrics/plugin_lyrics_appearance.dart';
import '../lyrics/lyrics_backdrop.dart';
import '../lyrics/lyrics_backdrop_layer.dart';
import '../lyrics/lyrics_clock.dart';
import '../lyrics/word_effect.dart';
import '../lyrics/lyrics_view.dart';
import '../lyrics/lyrics_style.dart';
import '../lyrics/lyrics_surface.dart';
import '../lyrics/styles/aurora_style.dart';
import '../lyrics/styles/catbot_style.dart';
import '../lyrics/styles/chat_style.dart';
import '../lyrics/styles/groove_record.dart';
import '../lyrics/styles/hyperlane_style.dart';
import '../lyrics/styles/jizura_style.dart';
import '../lyrics/styles/legacy_lyrics_look.dart';
import '../lyrics/styles/legacy_player_lyrics.dart';
import '../lyrics/styles/retro_player_lyrics.dart';
import '../settings/settings_controller.dart';
import 'cast_sheet.dart';
import 'lan_cast_controls.dart';
import 'lan_cast_lyrics.dart';
import 'legacy_player_artwork.dart';
import 'legacy_transport.dart';
import 'poster_controls.dart';
import 'scrapbook_artwork.dart';
import 'scrapbook_controls.dart';
import 'scrapbook_cover_lyrics.dart';
import 'cover_lyric_caption.dart';
import 'play_mode_sheet.dart';
import 'lyrics_source.dart';
import 'player_controller.dart';
import '../plugins/plugin_controller.dart';
import '../plugins/plugin_surface.dart';
import 'player_sheet.dart';
import 'player_glyphs.dart';
import 'player_landscape.dart';
import 'player_options.dart';
import 'player_settings_sheet.dart';
import 'player_gestures.dart';
import 'queue_sheet.dart';
import 'record_sleeve.dart';
import 'seek_line.dart';
import 'signal_path_sheet.dart';
import 'sleep_timer_sheet.dart';
import 'chat_player.dart';
import 'jizura_player.dart';
import 'hold_scrub.dart';
import 'metro_player.dart';
import 'phosphor_player.dart';
import '../radio_player/live_radio_deck.dart';
import '../radio_player/radio_player.dart';
import 'terminal_player.dart';
import 'full_cover_chrome.dart';
import 'hyperlane_player.dart';
import 'catbot_player.dart';
import '../../l10n/localization.dart';

void _openCast(
  BuildContext context,
  PlayerOptions options,
  PlayerController player,
  VoidCallback openLink,
) {
  final remote = ConnectedDevice.of(context).controller;
  final handoff = options.lanCast?.active == null
      ? PhoneHandoff.capture(remote, player)
      : null;
  showCastSheet(
    context,
    options,
    onOpenLink: openLink,
    canLanCast: options.lanCast?.canCastPhoneTrack ?? false,
    computerName: handoff?.device.name,
    onCastComputer: handoff == null ? null : () => handoff.send(context),
    onCastQueue: handoff != null && handoff.canSendQueue
        ? () => handoff.send(context, queue: true)
        : null,
  );
}

/// 从迷你栏打开全屏播放页：从底部升起，下拉关闭。
Future<void> openPlayerPage(BuildContext context, PlayerPageConfig config) {
  final hue = CoverTint.of(context);
  late final PlayerPageRoute route;
  route = PlayerPageRoute(
    transitionDuration: Motion.of(context, const Duration(milliseconds: 520)),
    reverseTransitionDuration: Motion.of(
      context,
      const Duration(milliseconds: 320),
    ),
    // 播放页推在根导航上，够不到外壳里的提示层，和其他全屏页一样自带一层。
    pageBuilder: (context, _, _) => ToastHost(
      bottom: MediaQuery.paddingOf(context).bottom + 24,
      child: SizedBox.expand(
        child: AnimatedCoverTint(
          hue: hue,
          child: _TintFollower(config: config, route: route),
        ),
      ),
    ),
    transitionsBuilder: (context, anim, _, child) => SlideTransition(
      position: route.slide.drive(
        Tween(begin: const Offset(0, 1), end: Offset.zero),
      ),
      child: child,
    ),
  );
  return Navigator.of(context, rootNavigator: true).push(route);
}

/// 播放页的路由。升起、收起和下拉途中透出背后的外壳；停稳后不透明，
/// 外壳不再绘制，底栏的两块毛玻璃、唱片和进度环随之停下，歌词与背景独占每一帧。
class PlayerPageRoute extends PageRouteBuilder<void> {
  static const _maxRadius = 28.0;

  PlayerPageRoute({
    required super.pageBuilder,
    required super.transitionsBuilder,
    required super.transitionDuration,
    required super.reverseTransitionDuration,
  });

  bool _peeking = false;

  // 只让露在播放页上方的部分参与绘制，尤其避免绘制仍被挡住的底部毛玻璃。
  final _pullOffset = ValueNotifier(0.0);

  @override
  DelegatedTransitionBuilder get delegatedTransition => _paintShell;

  Widget? _paintShell(
    BuildContext _,
    Animation<double> _,
    Animation<double> _,
    bool _,
    Widget? child,
  ) => ClipRect(clipper: _ExposedShell(slide, _pullOffset), child: child);

  /// 升起与收起的位置曲线。播放页按它算出离顶部多远，圆角跟着距离变化。
  late final CurvedAnimation slide = CurvedAnimation(
    parent: animation!,
    curve: Motion.emphasized,
    reverseCurve: Motion.exit,
  );

  @override
  void dispose() {
    _pullOffset.dispose();
    slide.dispose();
    super.dispose();
  }

  @override
  bool get opaque => !_peeking;

  /// 下拉时露出背后的外壳，弹回原位后再盖住。进出场途中由路由自己保持透明。
  set peeking(bool value) {
    if (_peeking == value) return;
    _peeking = value;
    if (overlayEntries.isNotEmpty && (animation?.isCompleted ?? false)) {
      overlayEntries.first.opaque = !value;
    }
  }
}

class _ExposedShell extends CustomClipper<Rect> {
  _ExposedShell(this.slide, this.pull)
    : super(reclip: Listenable.merge([slide, pull]));

  final Animation<double> slide;
  final ValueNotifier<double> pull;

  @override
  Rect getClip(Size size) {
    final top = (1 - slide.value) * size.height + math.max(0, pull.value);
    // 包含两个圆角后方露出的区域，保留一个逻辑像素给抗锯齿边缘。
    return Offset.zero &
        Size(
          size.width,
          math.min(size.height, top + PlayerPageRoute._maxRadius + 1),
        );
  }

  @override
  bool shouldReclip(_ExposedShell old) =>
      old.slide != slide || old.pull != pull;
}

/// 播放页自己跟随封面色，换歌时背景与标题一起过渡。
class _TintFollower extends StatelessWidget {
  const _TintFollower({required this.config, required this.route});
  final PlayerPageConfig config;
  final PlayerPageRoute route;

  @override
  Widget build(BuildContext context) => AnimatedCoverTint(
    hue: PlayerScope.of(context).track?.cover.hue ?? 232,
    child: switch (config.options.lanCast) {
      final cast? => ListenableBuilder(
        listenable: cast,
        builder: (context, _) {
          final session = cast.active;
          if (session == null) return PlayerPage(config: config, route: route);
          final l10n = context.l10n;
          return Scaffold(
            backgroundColor: EchoColors.of(context).bg,
            appBar: AppBar(
              backgroundColor: EchoColors.of(context).bg,
              leading: IconButton(
                tooltip: l10n.closePlayer,
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: TextButton.icon(
                onPressed: () => showCastSheet(
                  context,
                  config.options,
                  onOpenLink: config.onOpenLink,
                ),
                icon: const Icon(Icons.cast_connected_rounded),
                label: Text(l10n.playTo),
              ),
              actions: [
                IconButton(
                  tooltip: l10n.lyrics,
                  icon: const Icon(Icons.lyrics_outlined),
                  onPressed: cast.nowPlaying == null
                      ? null
                      : () => showLanCastLyrics(context, cast, config.lyrics),
                ),
              ],
            ),
            body: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: LanCastControls(
                      key: ValueKey(session.renderer.id),
                      cast: cast,
                      session: session,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
      null => PlayerPage(config: config, route: route),
    },
  );
}

/// 播放页由外壳装配：页面状态、歌词来源和跳到其他标签页的入口。
@immutable
class PlayerPageConfig {
  const PlayerPageConfig({
    required this.options,
    required this.lyrics,
    required this.onOpenLink,
    this.onLyricsChanged,
    this.broadcasts,
    this.addToPlaylist,
  });

  final PlayerOptions options;

  /// 标题行右侧「加入歌单」：选歌单（或新建）并加入当前曲目。
  /// 本机曲库写 Room，样例模式写样例曲库；为空时不显示按钮。
  final Future<void> Function(BuildContext context, Track track)? addToPlaylist;

  /// 电台播放页换台和收藏用；网页和样例模式为空，电台页只显示正在收听的台。
  final BroadcastLibrary? broadcasts;

  /// 读取当前曲目的歌词；没有时给空列表。打开播放页和换曲时各调用一次，
  /// 读到之前歌词页显示「没有歌词」。
  final Future<List<LyricLine>> Function(Track track) lyrics;
  final ValueChanged<String>? onLyricsChanged;
  final VoidCallback onOpenLink;
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.config,
    this.route,
    this.displayOnly = false,
  });
  final PlayerPageConfig config;
  final bool displayOnly;

  /// 承载这一页的路由；下拉时通知它露出背后的外壳。不经路由直接放置时为空。
  final PlayerPageRoute? route;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage>
    with SingleTickerProviderStateMixin
    implements PullTarget {
  late final _drag = AnimationController.unbounded(vsync: this);

  /// 收起播放页：拉过 [_closeDistance] 或往下甩够快；拉远后明显往上甩就撤回。
  static const _closeDistance = 140.0,
      _closeVelocity = 900.0,
      _withdrawVelocity = 500.0;
  bool _closing = false;

  /// 这次拖动是被系统打断的（指针取消），不是松手。
  bool _pointerCancelled = false;
  bool _barHidden = false;
  double _queuePull = 0;
  bool _pulledDown = false;

  void _setBarHidden(bool hide) {
    if (_barHidden == hide) return;
    _barHidden = hide;
    unawaited(
      const AndroidAudioSettings()
          .setPlayerStatusBar(hide: hide)
          .onError<Exception>((_, _) {}),
    );
  }

  /// 歌词页的列表滚到顶后继续下拉交给整页。父级规则不变时沿用同一个实例，
  /// 换实例会让列表重建滚动位置、打断正在进行的拖动。
  PullHandoffPhysics? _pullPhysics;
  PullHandoffPhysics _pullPhysicsOn(ScrollPhysics parent) {
    final cached = _pullPhysics;
    if (cached != null && identical(cached.parent, parent)) return cached;
    return _pullPhysics = PullHandoffPhysics(this, parent: parent);
  }

  /// 整页的位移和圆角跟随下拉与路由进出场。
  late final _frame = Listenable.merge([_drag, widget.route?.animation]);
  late final _memory = PageMemory.maybeOf(context);
  late final _pages = PageController(
    initialPage: _memory?.index('player/page', 2) ?? 0,
  );

  /// 0 为封面页，1 为歌词页，翻页过程中连续变化。
  double _lastLyricsT = 0;
  double get _lyricsT => _pages.hasClients && _pages.position.haveDimensions
      ? _pages.page?.clamp(0.0, 1.0) ?? _lastLyricsT
      : _lastLyricsT;

  /// 进场停稳后把隔壁那一页预先建好并一直留着：第一次翻页不必在滑动的首帧现建
  /// 歌词列表，翻回来也不必重建封面。进场途中不建，免得拖慢升起。
  bool _warm = false;
  Animation<double>? _entrance;
  String? _hint;
  Timer? _hintTimer;

  /// 标题行；双击封面收藏时借它的收藏状态与写库逻辑。换歌沿用同一行，文字交替过渡。
  final _titleKey = GlobalKey<_TitleRowState>();

  /// 当前曲目的歌词与行号时钟。文字和背景共用，换曲目时重建。
  List<LyricLine> _lines = const [];
  LyricsClock? _clock;
  LyricsSource? _lyricsKey;
  int _lyricsRequest = 0;

  @override
  void initState() {
    super.initState();
    if (widget.route != null) _drag.addListener(_syncPullOffset);
    _pages.addListener(_syncPage);
    PosterPalette.changes.addListener(_onPosterHue);
    final entrance = widget.route?.animation;
    if (entrance == null) {
      _warm = true;
    } else {
      _entrance = entrance..addStatusListener(_onEntrance);
      // 关闭动画时路由一推入就已停稳，不会再有状态变化。
      WidgetsBinding.instance.addPostFrameCallback((_) => _onEntrance());
    }
  }

  /// 路由推入后的第一帧在台下排版，那时进场动画读起来也是「已完成」，要等真正上台。
  void _onEntrance([AnimationStatus? _]) {
    final route = widget.route;
    final entrance = _entrance;
    if (!mounted || route == null || entrance == null) return;
    if (route.offstage || !entrance.isCompleted) return;
    entrance.removeStatusListener(_onEntrance);
    _entrance = null;
    setState(() => _warm = true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.of(context);
    final settings = SettingsScope.of(context);
    final track = player.track;
    final visible = TickerMode.valuesOf(context).enabled;
    _setBarHidden(settings.flag('hidePlayerStatusBar') && visible);
    _canTick = visible && player.playing;
    if (track == null) {
      _lyricsRequest++;
      _lyricsKey = null;
      _clock?.dispose();
      _clock = null;
      _lines = const [];
      _lyricsLoading = false;
      return;
    }
    // 蓝牙延迟是墙上时间，倍速播放时折算成更长的曲内时间。
    _lyricsDelay = Duration(
      milliseconds: player.onBluetoothOutput
          ? (settings.bluetoothLyricsDelayMs * player.speed).round()
          : 0,
    );
    final key = lyricsSource(track, player, settings);
    if (key == _lyricsKey) {
      _clock?.delay = _lyricsDelay;
      _syncClock();
      // 暂停时没有定时器，定位和输出延迟变化仍需按播放位置校准。
      if (visible && !_canTick) _clock?.sync();
      return;
    }
    _lyricsKey = key;
    _loadLyrics(track);
  }

  void _loadLyrics(Track track) {
    final request = ++_lyricsRequest;
    _useLines(const []);
    _lyricsLoading = true;
    widget.config
        .lyrics(track)
        .then(
          (lines) {
            // 读完时已换到别的曲目或已关闭，丢掉旧结果。
            if (!mounted || request != _lyricsRequest) return;
            setState(() {
              _lyricsLoading = false;
              if (lines.isNotEmpty) _useLines(lines);
            });
          },
          onError: (Object e) {
            debugPrint('lyrics load failed: ${e.runtimeType}');
            if (mounted && request == _lyricsRequest) {
              setState(() => _lyricsLoading = false);
            }
          },
        );
  }

  VoidCallback? _manageLyrics(PlayerController player, Track track) {
    final invalidate = widget.config.onLyricsChanged;
    if (invalidate == null || !player.isLocalLibraryTrack) return null;
    return () async {
      if (player.track?.id != track.id || !player.isLocalLibraryTrack) return;
      final changed = await manageTrackLyrics(
        context,
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        current: _lines,
        displayDelay: _lyricsDelay,
        trackChanges: player,
        position: () => player.track?.id == track.id ? player.position : null,
      );
      if (!changed) return;
      final revision = player.lyricsRevision;
      invalidate(track.id);
      if (mounted &&
          player.track?.id == track.id &&
          revision == player.lyricsRevision) {
        setState(() => _loadLyrics(track));
      }
    };
  }

  /// 换一份歌词：时钟随歌词重建，歌词页与背景跟着换。
  void _useLines(List<LyricLine> lines) {
    final player = PlayerScope.of(context);
    _clock?.dispose();
    _lines = lines;
    _clock = LyricsClock(
      lines: lines,
      position: () => player.position,
      delay: _lyricsDelay,
    );
    _syncClock();
  }

  /// 封面上叠着当前句时，封面页也要走表。
  bool _coverLine = false;

  /// 样式接管整页（Terminal Code、消息）时没有翻页，歌词一直可见。
  bool _ownsPage = false;
  bool _splitLyrics = false;

  /// 当前曲目的歌词还在读取。
  bool _lyricsLoading = false;

  bool _canTick = false;
  Duration _lyricsDelay = Duration.zero;

  /// 播放中且歌词页、封面上的当前句或整页样式可见时才走表。
  void _syncClock() {
    if (!mounted) return;
    _clock?.active =
        _canTick &&
        (widget.displayOnly ||
            _coverLine ||
            _ownsPage ||
            _splitLyrics ||
            _lyricsT > 0);
  }

  void _syncPage() {
    // Scrollable can reattach its position while the header and footer rebuild.
    _lastLyricsT = _lyricsT;
    _syncClock();
  }

  /// 翻页位置重新挂上（换了滚动物理、横竖屏切回）时不发滚动通知，页头、控件和歌词页的
  /// 动画时钟还按旧进度画着；排版后核对一次，对不上就重建。
  bool _onPageMetrics(ScrollMetricsNotification n) {
    if (n.depth == 0 && mounted && _lyricsT != _lastLyricsT) {
      setState(_syncPage);
    }
    return false;
  }

  /// 收听电台时的电台页状态；第一次遇到电台时创建，随播放页释放。
  LiveRadioDeck? _radioDeck;

  LiveRadioDeck _radio(PlayerController player) => _radioDeck ??= LiveRadioDeck(
    player: player,
    options: widget.config.options,
    library: widget.config.broadcasts,
    onFailed: () {
      if (mounted) {
        showEchoToast(context, context.l10n.stationPlaybackFailed);
      }
    },
  );

  @override
  void dispose() {
    _setBarHidden(false);
    _radioDeck?.dispose();
    _entrance?.removeStatusListener(_onEntrance);
    _pages.removeListener(_syncPage);
    PosterPalette.changes.removeListener(_onPosterHue);
    _pageDrag?.cancel();
    _clock?.dispose();
    _hintTimer?.cancel();
    _drag.dispose();
    _pages.dispose();
    super.dispose();
  }

  /// 先收起播放页，再跳到目标标签页。
  VoidCallback _leaveFor(VoidCallback go) => () {
    if (mounted) Navigator.of(context).pop();
    go();
  };

  void _showHint(String text) {
    _hintTimer?.cancel();
    setState(() => _hint = text);
    _hintTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _hint = null);
    });
  }

  /// 下拉跟手。往上推过原位时停在原位，再往下拉立刻跟上，不留死区。
  void _dragBy(DragUpdateDetails d) {
    if (_pointerCancelled) return;
    final delta = d.primaryDelta!;
    if (!_pulledDown && _drag.value == 0 && (delta < 0 || _queuePull > 0)) {
      _queuePull = math.max(0.0, _queuePull - delta);
      return;
    }
    _pulledDown = true;
    pullBy(delta);
  }

  void _dragEnd(DragEndDetails d) {
    final velocity = d.primaryVelocity ?? 0;
    final open =
        !_closing &&
        !_pointerCancelled &&
        !_pulledDown &&
        _drag.value == 0 &&
        (_queuePull > 82 && velocity < 300 ||
            _queuePull > 12 && velocity < -750);
    _queuePull = 0;
    if (open && (widget.route ?? ModalRoute.of(context))?.isCurrent == true) {
      showQueue(context, PlayerScope.read(context));
      return;
    }
    releasePull(velocity);
  }

  /// 识别器被取消（被别的手势抢走、组件离开）：不收起，弹回原位。
  void _dragCancel() {
    _queuePull = 0;
    _finishPull(0, cancelled: true);
  }

  /// 标题行和歌词页顶部标题条在翻页区外，横向拖动转交给翻页，和在封面上滑一样跟手、吸附。
  Drag? _pageDrag;

  void _pageDragStart(DragStartDetails d) {
    if (!_pages.hasClients) return;
    _pageDrag = _pages.position.drag(d, () => _pageDrag = null);
  }

  void _pageDragUpdate(DragUpdateDetails d) => _pageDrag?.update(d);

  void _pageDragEnd(DragEndDetails d) => _pageDrag?.end(d);

  void _pageDragCancel() => _pageDrag?.cancel();

  Widget _pageSwipe(Widget child) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragStart: _pageDragStart,
    onHorizontalDragUpdate: _pageDragUpdate,
    onHorizontalDragEnd: _pageDragEnd,
    onHorizontalDragCancel: _pageDragCancel,
    child: child,
  );

  @override
  bool get pulling => _drag.value > 0 && !_closing;

  void _syncPullOffset() => widget.route?._pullOffset.value = _drag.value;

  Widget _lyricsPane(BuildContext context, Widget? child) {
    final t = _lyricsT;
    return TickerMode(
      enabled: t > 0,
      child: AuroraPageMotion(turning: t < 1, child: child!),
    );
  }

  @override
  double pullBy(double offset) {
    if (_closing || _pointerCancelled) return 0;
    final next = _drag.value + offset;
    if (next > 0) widget.route?.peeking = true;
    _drag.value = math.max(0.0, next);
    return math.min(0.0, next);
  }

  /// [velocity] 为手指向下的速度。
  @override
  void releasePull(double velocity) =>
      _finishPull(velocity, cancelled: _pointerCancelled);

  void _finishPull(double velocity, {required bool cancelled}) {
    if (_closing || !mounted) return;
    if (cancelled) velocity = 0;
    final far =
        _drag.value > _closeDistance &&
        velocity > -_withdrawVelocity &&
        !cancelled;
    if (far || velocity > _closeVelocity) {
      _closing = true;
      Navigator.of(context).pop();
      return;
    }
    _drag
        .animateTo(
          0,
          duration: Motion.of(context, const Duration(milliseconds: 420)),
          curve: Motion.springOf(context),
        )
        .whenCompleteOrCancel(() {
          // 被新的下拉打断时还停在半路，继续露着外壳。
          if (mounted && _drag.value <= 0) widget.route?.peeking = false;
        });
  }

  Future<void> _openPage(int page) async {
    if (!_pages.hasClients) return;
    final duration = Motion.of(context, const Duration(milliseconds: 520));
    if (duration == Duration.zero) {
      _pages.jumpToPage(page);
    } else {
      await _pages.animateToPage(
        page,
        duration: duration,
        curve: Motion.emphasized,
      );
    }
    if (mounted && _pages.hasClients) setState(_syncPage);
  }

  /// 「字排海报」读出真实封面主色后换色。
  void _onPosterHue() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final player = PlayerScope.of(context);
    final track = player.track;
    final c = EchoColors.of(context);
    final config = widget.config;
    final options = config.options;
    final settings = SettingsScope.of(context);
    final plugins = PluginScope.maybeOf(context);
    final look = LyricsAppearance.of(
      settings,
      pluginStyle: selectedPluginLyricsStyle(plugins),
    );
    final retro = switch (look.style) {
      RetroPlayerLyrics(:final look) => look,
      _ => null,
    };
    final legacy = switch (look.style) {
      LegacyPlayerLyrics(:final look) => look,
      _ => null,
    };
    final sleeve = retro == RetroPlayerLook.sleeve;
    final fullCover = legacy == LegacyLyricsLook.fullCover;
    final ownsPage = !player.isRadio && look.style.ownsPlayer;
    final split = !ownsPage && useLandscapeLayout(context, minWidth: 520);
    final clock = _clock;

    if (widget.displayOnly) {
      return DuoDisplay(
        track: track,
        clock: clock,
        lines: _lines,
        loading: _lyricsLoading,
        style: look.style.ownsPlayer
            ? LyricsAppearance.styles.first
            : look.style,
      );
    }
    if (track == null || clock == null) return const SizedBox.shrink();
    // 换歌时封面色过渡九百毫秒，逐帧变化的只有强调色和少数背景。整页和歌词用目标
    // 色相直接取色（歌词在同一刻换成新歌的，不必跟着渐变）；背景和旧版样式的
    // 强调色控件各自订阅 [CoverTint]，过渡期间整页和歌词行不跟着逐帧重建。
    final poster = legacy == LegacyLyricsLook.typePoster;
    final scrapbook = legacy == LegacyLyricsLook.scrapbook;
    // 字排海报的纸、墨、专色按真实封面的主色相取；其余样式沿用封面种子色相。
    final coverHue = poster
        ? PosterPalette.hueOf(track.cover)
        : track.cover.hue;
    final spring = c.springChime && look.style is AuroraLyrics;
    final backdrop = spring ? const SpringChimeBackdrop() : look.backdrop;
    final surface = backdrop.surface(c, coverHue);
    Color accentOf(BuildContext context) =>
        backdrop.surface(c, CoverTint.of(context)).accent;
    final titleKey = _titleKey;
    final title = track.title.isEmpty ? context.l10n.unknownTrack : track.title;
    final canFavorite =
        !player.isRadio &&
        !player.isPodcast &&
        !track.id.startsWith('incoming:') &&
        player.nativeState.linkTrackId == null;
    final heroIdentity =
        !useLandscapeLayout(context, minWidth: 520) &&
        MediaQuery.sizeOf(context).height >= 720 &&
        MediaQuery.textScalerOf(context).scale(16) <= 20;
    final posterHero = heroIdentity && poster;
    final addToPlaylist = switch (widget.config.addToPlaylist) {
      final add? when canFavorite => () => add(context, track),
      _ => null,
    };
    final titleRow = _TitleRow(
      key: titleKey,
      title: title,
      subtitle: track.artist,
      album: (retro == null && legacy == null) || sleeve || fullCover
          ? ''
          : track.album,
      legacy: legacy,
      sleeve: sleeve,
      compactSleeve: split,
      titleInArtwork: posterHero,
      favorite: track.favorite,
      localId: player.isNative && canFavorite ? track.id : null,
      showFavorite: canFavorite,
      onPlaylist: fullCover || sleeve || posterHero ? null : addToPlaylist,
      onLyrics: fullCover ? () => _openPage(1) : null,
    );
    Future<void> openPage(int page) => _openPage(page);

    void seek(Duration at) {
      player.seek(at);
      clock.sync();
    }

    // 换歌读歌词期间沿用上一首是否占着歌词行，封面不先跳开再跳回。
    final coverLine =
        look.style.lineOnCover &&
        (_lines.isNotEmpty || (_lyricsLoading && _coverLine));
    if (coverLine != _coverLine ||
        ownsPage != _ownsPage ||
        split != _splitLyrics) {
      _coverLine = coverLine;
      _ownsPage = ownsPage;
      _splitLyrics = split;
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncClock());
    }
    final Widget? coverLyrics = !coverLine
        ? null
        : fullCover && !split
        ? FullCoverLyricsPreview(
            lines: _lines,
            clock: clock,
            onTap: () => openPage(1),
          )
        : retro == null && legacy == null
        ? _CoverLine(lines: _lines, clock: clock, onTap: () => openPage(1))
        : poster && !split
        ? PosterCoverLyrics(
            lines: _lines,
            clock: clock,
            onTap: () => openPage(1),
          )
        : scrapbook
        ? ScrapbookCoverLyrics(
            lines: _lines,
            clock: clock,
            onTap: () => openPage(1),
          )
        : _RetroCoverLyrics(
            lines: _lines,
            clock: clock,
            onTap: () => openPage(1),
          );
    LyricsBackdropScene sceneAt(double hue) => LyricsBackdropScene(
      cover: track.cover,
      hue: hue,
      colors: c,
      line: clock,
      playing: player.playing,
      reveal: split ? () => 1 : () => _lyricsT,
      revealChanges: split ? null : _pages,
      animateArtwork: true,
      split: split,
    );
    LyricsBackdropScene tintedScene(BuildContext context) =>
        sceneAt(CoverTint.of(context));

    void close() => Navigator.of(context).pop();
    void cast() =>
        _openCast(context, options, player, _leaveFor(config.onOpenLink));
    final translationLanguage = settings.text('lyricsTranslationLanguage');
    final displayLines =
        !ownsPage ||
            look.style is HyperlaneLyrics ||
            translationLanguage.isEmpty
        ? _lines
        : [
            for (final line in _lines)
              line.copyWith(
                translation: line.translationFor(translationLanguage),
              ),
          ];
    void openSettings() => showPlayerSettings(
      context,
      options,
      gestures: !ownsPage && !split && canFavorite,
      readLyrics: (id) => _lyricsKey?.id == id
          ? (lines: _lines, loading: _lyricsLoading)
          : (lines: const [], loading: false),
      onManageLyrics: _manageLyrics(player, track),
      translationLanguages: {
        for (final line in _lines)
          for (final alternate in line.alternates)
            if (alternate.role == 'translation')
              if (alternate.language case final language?
                  when language.isNotEmpty)
                language,
      }.toList()..sort(),
      hasPronunciation: _lines.any((line) => line.displayReading != null),
    );

    Widget lyrics([LyricsSurface? stageSurface]) {
      final wordHighlight = settings.flag('wordHighlight');
      final list = LyricsView(
        key: ObjectKey(clock),
        lines: _lines,
        clock: clock,
        showTranslation: settings.flag('translation'),
        translationLanguage: translationLanguage,
        showPronunciation: settings.flag('lyricsPronunciation'),
        style: look.style,
        surface: stageSurface ?? surface,
        fontSize: settings.number('lyricsSize'),
        centered: settings.flag('centerLyrics'),
        wordHighlight: wordHighlight,
        estimateWordTiming: settings.flag('estimateWordTiming'),
        highlightRomanization: settings.flag('highlightRomanization'),
        wordEffect: WordEffect.parse(settings.text(WordEffect.key)),
        onSeek: seek,
      );
      return legacy == LegacyLyricsLook.grooveSpiral
          ? GrooveLyricsStage(
              cover: track.cover,
              clock: clock,
              wordHighlight: wordHighlight,
              duration: player.duration,
              showTranslation: settings.flag('translation'),
              showPronunciation: settings.flag('lyricsPronunciation'),
              translationLanguage: translationLanguage,
              onSeek: seek,
              playing: player.playing,
              loading: _lyricsLoading,
              child: list,
            )
          : list;
    }

    Widget? legacyArtwork({required bool split}) {
      if (legacy == null || legacy.isFullBleed) return null;
      final artwork = LegacyPlayerArtwork(
        look: legacy,
        track: track,
        title: title,
        playing: player.playing,
      );
      if (split || legacy != LegacyLyricsLook.grooveSpiral) return artwork;
      return AnimatedBuilder(
        animation: _pages,
        child: artwork,
        builder: (context, child) =>
            TickerMode(enabled: _lyricsT < 1, child: child!),
      );
    }

    Widget? lyricsHeader() {
      if (spring) {
        final screen = MediaQuery.sizeOf(context);
        final height = split
            ? (screen.height * .16).clamp(62.0, 112.0)
            : (screen.height * .135).clamp(76.0, 122.0);
        return Row(
          children: [
            Expanded(
              child: _MiniHeader(
                cover: track.cover,
                title: title,
                artist: track.artist,
                spring: true,
              ),
            ),
            SpringCompanion(
              child: SpringArt(
                'solo',
                width: height * .60,
                height: height,
                decodeWidth: 288,
              ),
            ),
            const SizedBox(width: 18),
          ],
        );
      }
      if (legacy == LegacyLyricsLook.scrapbook) {
        return ScrapbookLyricHeading(
          title: title,
          artist: track.artist,
          cover: track.cover,
        );
      }
      if (legacy?.paperLyrics == true) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(26, 8, 26, 10),
          child: Column(
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 23, color: surface.ink),
              ),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: surface.dim, fontSize: 13),
              ),
              const SizedBox(height: 8),
              Divider(height: 1, color: surface.chrome?.line),
            ],
          ),
        );
      }
      if (sleeve) {
        return RecordSleeveLyricsHeading(title: title, artist: track.artist);
      }
      return null;
    }

    // 进度条和音质标签与翻页进度无关：在翻页的逐帧重建之外建一次，自己跟随输出设置。
    Widget progress({bool sleeveCover = false, LinearGradient? gradient}) =>
        ListenableBuilder(
          listenable: options,
          builder: (context, _) => player.isRadio
              ? Text(
                  player.errorLabel(context.l10n) ??
                      (player.buffering
                          ? context.l10n.connectingToStation
                          : player.playing
                          ? context.l10n.live
                          : context.l10n.livePaused),
                  style: Theme.of(context).textTheme.labelLarge,
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (sleeveCover) ...[
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: SignalTag(
                          options: options,
                          track: track,
                          sleeve: true,
                          onTap: () => showSignalPath(context, options),
                        ),
                      ),
                      const SizedBox(height: 6),
                    ],
                    SeekLine(
                      player: player,
                      legacy: legacy,
                      gradient: gradient,
                      sleeve: sleeveCover,
                      sleeveLyrics: sleeve && !sleeveCover,
                      color: legacy == LegacyLyricsLook.grooveSpiral
                          ? surface.accent
                          : retro == null
                          ? EchoColors.of(context).fg
                          : accentOf(context),
                      center: sleeve
                          ? null
                          : fullCover
                          // 只在封面页显示，翻到歌词页淡出。
                          ? AnimatedBuilder(
                              animation: _pages,
                              child: Builder(
                                builder: (context) => Text(
                                  fullCoverFormat(
                                        signalInputsOf(context, options, track),
                                      ) ??
                                      '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  // 压在封面上，和时间、标题一样用白字加阴影。
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xD1FFFFFF),
                                    shadows: fullCoverShadow,
                                  ),
                                ),
                              ),
                              builder: (context, child) => Opacity(
                                opacity: split ? 1 : 1 - _lyricsT,
                                child: child,
                              ),
                            )
                          : SignalTag(
                              options: options,
                              track: track,
                              ticket: scrapbook,
                              onTap: () => showSignalPath(context, options),
                            ),
                    ),
                    if (player.canRetryCloud)
                      Row(
                        children: [
                          Expanded(
                            child: Text(player.errorLabel(context.l10n) ?? ''),
                          ),
                          TextButton(
                            onPressed: player.retryCloudPlayback,
                            child: Text(context.l10n.retry),
                          ),
                        ],
                      ),
                  ],
                ),
        );
    // 翻到歌词页时顶部展开的标题条，同样只建一次。
    final Widget pageHeader =
        lyricsHeader() ??
        _MiniHeader(cover: track.cover, title: title, artist: track.artist);

    // 屏幕越高，控件组之间留得越宽：多出的高度分给控件，不全堆在封面上下。
    final roomy = ((MediaQuery.sizeOf(context).height - 760) / 160).clamp(
      0.0,
      1.0,
    );
    void cycleMode() {
      EchoHaptics.selectionClick(context);
      cyclePlayMode(context, player);
      _showHint(player.playMode.localizedLabel(context.l10n));
    }

    final sharedProgress = progress();
    final sleeveLyricsControls = sleeve && !split
        ? Column(
            children: [
              _MiniHeader(
                cover: track.cover,
                title: title,
                artist: track.artist,
                sleeve: true,
              ),
              sharedProgress,
              const SizedBox(height: 4),
              _Transport(
                player: player,
                onScrub: clock.sync,
                t: 1,
                retro: retro,
                accent: surface.accent,
                mode: player.playMode,
                onMode: null,
                onQueue: () => showQueue(context, player),
                onMore: openSettings,
              ),
              const SizedBox(height: 10),
            ],
          )
        : null;
    List<Widget> controls(BuildContext context, double t) => [
      sharedProgress,
      SizedBox(height: (fullCover && !split ? 0 : 8 + 10 * roomy) * (1 - t)),
      _Transport(
        player: player,
        onScrub: clock.sync,
        t: t,
        split: split,
        retro: retro,
        legacy: legacy,
        // 只有旧版样式的按键用强调色，其余样式不必订阅封面色。
        accent: retro == null ? surface.accent : accentOf(context),
        mode: player.playMode,
        onQueue: () => showQueue(context, player),
        onMore: fullCover ? openSettings : null,
        onCover: fullCover ? () => openPage(0) : null,
        onMode: player.isRadio || player.isPodcast ? null : cycleMode,
      ),
      if (fullCover && !split)
        SizedBox(height: 4 + 4 * roomy * (1 - t))
      else ...[
        SizedBox(height: (2 + 8 * roomy) * (1 - t)),
        if (poster && !split)
          PosterToolRow(
            casting: !options.target.isLocal,
            onCast: cast,
            mode: player.playMode,
            onMode: player.isRadio || player.isPodcast ? null : cycleMode,
            onModes: () => showPlayModeSheet(context, player),
            onQueue: () => showQueue(context, player),
            onPlaylist: addToPlaylist,
            onLyrics: () => openPage(t > .5 ? 0 : 1),
            lyricsOpen: t > .5,
            extra:
                PluginScope.maybeOf(context)?.surfaces('player').isNotEmpty ==
                    true
                ? _PlayerPluginsButton(color: c.fg2)
                : null,
          )
        else if (scrapbook && !split)
          ScrapbookToolRow(
            casting: !options.target.isLocal,
            onCast: cast,
            mode: player.playMode,
            onMode: player.isRadio || player.isPodcast ? null : cycleMode,
            onModes: () => showPlayModeSheet(context, player),
            onQueue: () => showQueue(context, player),
            onLyrics: () => openPage(t > .5 ? 0 : 1),
            lyricsOpen: t > .5,
            extra:
                PluginScope.maybeOf(context)?.surfaces('player').isNotEmpty ==
                    true
                ? _PlayerPluginsButton(color: c.fg2)
                : null,
          )
        else
          _ActionRow(
            casting: !options.target.isLocal,
            showGestureTip: _warm && !split && canFavorite && t == 0,
            onLyrics: split ? null : () => openPage(t > .5 ? 0 : 1),
            lyricsOpen: t > .5,
            onCast: cast,
          ),
        if (!split) SizedBox(height: 4 + (8 + 8 * roomy) * (1 - t)),
      ],
    ];

    Widget sleeveCover(BuildContext context) {
      final ink = surface.accent;
      final album = track.album;
      final artwork = _DoubleTapLike(
        onLike: () => titleKey.currentState?.like() ?? false,
        onTap: split ? null : () => openPage(1),
        child: _Artwork(
          cover: track.cover,
          playing: player.playing,
          sleeve: true,
        ),
      );
      return RecordSleeveCover(
        album: album,
        artwork: split
            ? artwork
            : Tooltip(message: context.l10n.lyrics, child: artwork),
        preview: split ? null : coverLyrics,
        identity: titleRow,
        split: split,
        controls: [
          progress(sleeveCover: true),
          const SizedBox(height: 8),
          _Transport(
            player: player,
            onScrub: clock.sync,
            t: 0,
            retro: retro,
            sleeveCover: true,
            accent: ink,
            mode: player.playMode,
            onMode: player.isPodcast ? null : cycleMode,
            onQueue: () => showQueue(context, player),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 56,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _GlyphButton(
                  kind: PlayerGlyphKind.queue,
                  label: context.l10n.playQueue,
                  box: 48,
                  glyph: 20,
                  color: ink,
                  onTap: () => showQueue(context, player),
                ),
                _GlyphButton(
                  kind: PlayerGlyphKind.more,
                  label: context.l10n.playbackSettings,
                  box: 48,
                  glyph: 22,
                  color: ink,
                  onTap: openSettings,
                ),
                if (widget.config.addToPlaylist case final add?
                    when canFavorite)
                  _GlyphButton(
                    kind: PlayerGlyphKind.playlistAdd,
                    label: context.l10n.addToPlaylist,
                    box: 48,
                    glyph: 22,
                    color: ink,
                    onTap: () => add(context, track),
                  ),
                if (PluginScope.maybeOf(
                      context,
                    )?.surfaces('player').isNotEmpty ==
                    true)
                  _PlayerPluginsButton(color: ink),
              ],
            ),
          ),
        ],
      );
    }

    Widget ownedPlayer() {
      if (look.style case HyperlaneLyrics(look: final scene)) {
        return HyperlanePlayer(
          look: scene,
          clock: clock,
          loading: _lyricsLoading,
          options: options,
          onClose: close,
          onCast: cast,
          onSettings: openSettings,
          onAddToPlaylist: addToPlaylist,
          lyrics: lyrics,
          progress: (ink) => progress(gradient: ink.rail),
          transport: (ink) => _Transport(
            player: player,
            t: 1,
            split: true,
            mode: player.playMode,
            onMode: player.isPodcast ? null : cycleMode,
            onQueue: () => showQueue(context, player),
            onScrub: clock.sync,
            retro: null,
            accent: ink.surface.accent,
            litPlayButton: true,
          ),
        );
      }
      return _ownedPlayer(
        look.style,
        lines: displayLines,
        clock: clock,
        lyricsLoading: _lyricsLoading,
        options: options,
        onClose: close,
        onCast: cast,
        onSettings: openSettings,
        onAddToPlaylist: addToPlaylist,
      );
    }

    final route = widget.route;
    return SinglePointerGuard(
      // 系统收走触摸时拖动识别器照样回调「结束」并带着速度；先记下，结算时只弹回。
      onBegin: () {
        _queuePull = 0;
        _pulledDown = _drag.value > 0;
        _pointerCancelled = false;
      },
      onAbort: () {
        _pointerCancelled = true;
        _queuePull = 0;
        if (pulling) releasePull(0);
      },
      child: AnimatedBuilder(
        animation: _frame,
        builder: (context, child) {
          final pulled = math.max(0.0, _drag.value);
          // 圆角随离顶部的距离变化，离顶 84 以内从 28 渐变到直角：
          // 升起到最后一段才收成直角，收起和下拉离开顶部时逐渐长出来，
          // 不会在停稳或起步那一帧突变。
          final travel = route == null
              ? double.infinity
              : (1 - route.slide.value) * MediaQuery.sizeOf(context).height;
          final radius = math.min(
            PlayerPageRoute._maxRadius,
            (travel + pulled) / 3,
          );
          return Transform.translate(
            offset: Offset(0, pulled),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: child,
            ),
          );
        },
        // 在播放设置里换样式时，两种播放页交叉淡入。
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: player.isRadio
              ? GestureDetector(
                  key: const ValueKey('radio'),
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: _dragBy,
                  onVerticalDragEnd: _dragEnd,
                  onVerticalDragCancel: _dragCancel,
                  child: RadioPlayer(
                    deck: _radio(player),
                    onClose: close,
                    onCast: cast,
                    onSleep: () => pickSleepTimer(
                      context,
                      options,
                      includeTrackEnd: false,
                    ),
                    onMore: openSettings,
                  ),
                )
              : ownsPage
              ? GestureDetector(
                  // Hyperlane 内部只切换画面，保留同一份 PCM 读数和暂停帧。
                  key: look.style is HyperlaneLyrics
                      ? const ValueKey(HyperlaneLyrics)
                      : ValueKey(look.style.name),
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: _dragBy,
                  onVerticalDragEnd: _dragEnd,
                  onVerticalDragCancel: _dragCancel,
                  child: ownedPlayer(),
                )
              : AnnotatedRegion<SystemUiOverlayStyle>(
                  key: const ValueKey('pages'),
                  value:
                      (retro == null && legacy == null ? c : surface.chrome!)
                          .isDark
                      ? SystemUiOverlayStyle.light
                      : SystemUiOverlayStyle.dark,
                  child: Material(
                    color: c.bg,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 铺满整页的背景（流光）封面页和歌词页共用；其余背景只属于歌词页，
                        // 翻页时盖在封面氛围上淡入，和封面氛围相同时不重复画。
                        if (backdrop.coversPlayer)
                          Builder(
                            builder: (context) => backdrop.build(
                              context,
                              legacy == null
                                  ? tintedScene(context)
                                  : sceneAt(coverHue),
                            ),
                          )
                        else
                          // 封面氛围只用封面图，不随色相变。
                          const AmbientBackdrop().build(
                            context,
                            sceneAt(track.cover.hue),
                          ),
                        if (!backdrop.coversPlayer &&
                            backdrop is! AmbientBackdrop)
                          AnimatedBuilder(
                            animation: _pages,
                            builder: (context, _) => LyricsBackdropLayer(
                              backdrop: backdrop,
                              scene: tintedScene(context),
                              reveal: split ? 1 : _lyricsT,
                            ),
                          ),
                        _ChromeFollow(
                          pages: _pages,
                          reveal: split || backdrop.coversPlayer
                              ? () => 1
                              : () => _lyricsT,
                          chrome: surface.chrome,
                          child: SafeArea(
                            child: ListenableBuilder(
                              listenable: options,
                              builder: (context, _) => Column(
                                children: [
                                  GestureDetector(
                                    behavior: HitTestBehavior.translucent,
                                    onVerticalDragUpdate: _dragBy,
                                    onVerticalDragEnd: _dragEnd,
                                    onVerticalDragCancel: _dragCancel,
                                    child: _TopBar(
                                      spring: spring,
                                      source:
                                          _hint ??
                                          (player.isRadio
                                              ? context.l10n.internetRadio
                                              : player.isPodcast
                                              ? context.l10n.podcasts
                                              : options.target.isLocal
                                              ? context.l10n.localAllTracks
                                              : context.l10n.playingOnDevice(
                                                  options.target.displayName(
                                                    context.l10n,
                                                  ),
                                                )),
                                      onClose: close,
                                      onSettings: openSettings,
                                      sleeve: sleeve,
                                      onSleeveCover: sleeve && !split
                                          ? () => openPage(0)
                                          : null,
                                      wordmark:
                                          (fullCover || sleeve) &&
                                          !split &&
                                          _hint == null,
                                      pages: _pages,
                                      wordmarkFade: () => 1 - _lyricsT,
                                      trailing: fullCover && !split
                                          ? [
                                              FullCoverSignalButton(
                                                options: options,
                                                track: track,
                                              ),
                                              _GlyphButton(
                                                kind: options.target.isLocal
                                                    ? PlayerGlyphKind.cast
                                                    : PlayerGlyphKind.casting,
                                                label: context
                                                    .l10n
                                                    .castToOtherDevices,
                                                color: Colors.white,
                                                box: 48,
                                                glyph: 26,
                                                onTap: cast,
                                              ),
                                            ]
                                          : sleeve
                                          ? [
                                              _GlyphButton(
                                                kind: options.target.isLocal
                                                    ? PlayerGlyphKind.cast
                                                    : PlayerGlyphKind.casting,
                                                label: context
                                                    .l10n
                                                    .castToOtherDevices,
                                                color: surface.accent,
                                                box: 44,
                                                glyph: 26,
                                                onTap: cast,
                                              ),
                                            ]
                                          : null,
                                    ),
                                  ),
                                  if (split)
                                    Expanded(
                                      child: PlayerLandscape(
                                        coverPane: sleeve
                                            ? sleeveCover(context)
                                            : null,
                                        artwork: _DoubleTapLike(
                                          onLike: () =>
                                              titleKey.currentState?.like() ??
                                              false,
                                          child:
                                              legacyArtwork(split: true) ??
                                              _Artwork(
                                                cover: track.cover,
                                                playing: player.playing,
                                              ),
                                        ),
                                        trackInfo: titleRow,
                                        controls: controls(context, 1),
                                        lyrics: lyrics(),
                                        lyricsHeader: lyricsHeader(),
                                      ),
                                    )
                                  else ...[
                                    AnimatedBuilder(
                                      animation: _pages,
                                      builder: (context, _) => _Collapse(
                                        open: _lyricsT,
                                        child: _pageSwipe(pageHeader),
                                      ),
                                    ),
                                    Expanded(
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.translucent,
                                        onVerticalDragUpdate: _dragBy,
                                        onVerticalDragEnd: _dragEnd,
                                        onVerticalDragCancel: _dragCancel,
                                        // 预览在桌面浏览器里也能用鼠标拖动翻页；
                                        // 歌词滚到顶后继续下拉收起播放页。
                                        child: ScrollConfiguration(
                                          behavior:
                                              ScrollConfiguration.of(
                                                context,
                                              ).copyWith(
                                                dragDevices: PointerDeviceKind
                                                    .values
                                                    .toSet(),
                                                physics: _pullPhysicsOn(
                                                  ScrollConfiguration.of(
                                                    context,
                                                  ).getScrollPhysics(context),
                                                ),
                                              ),
                                          child:
                                              NotificationListener<
                                                ScrollMetricsNotification
                                              >(
                                                onNotification: _onPageMetrics,
                                                child: PageView(
                                                  key: const PageStorageKey(
                                                    'player-pages',
                                                  ),
                                                  controller: _pages,
                                                  allowImplicitScrolling: _warm,
                                                  onPageChanged: (page) =>
                                                      _memory?.write(
                                                        'player/page',
                                                        page,
                                                      ),
                                                  // 不裁剪：封面阴影和背景要连成一片，不能在页边切出一道横线。
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    AnimatedBuilder(
                                                      animation: _pages,
                                                      builder:
                                                          (context, child) =>
                                                              TickerMode(
                                                                enabled:
                                                                    _lyricsT <
                                                                    1,
                                                                child: child!,
                                                              ),
                                                      child: sleeve
                                                          ? sleeveCover(context)
                                                          : _CoverPage(
                                                              cover:
                                                                  track.cover,
                                                              playing: player
                                                                  .playing,
                                                              artwork:
                                                                  legacyArtwork(
                                                                    split:
                                                                        false,
                                                                  ),
                                                              onOpenLyrics:
                                                                  legacy != null
                                                                  ? () =>
                                                                        openPage(
                                                                          1,
                                                                        )
                                                                  : null,
                                                              immersiveArtwork:
                                                                  legacy?.isFullBleed ==
                                                                  true,
                                                              onLike: () =>
                                                                  titleKey
                                                                      .currentState
                                                                      ?.like() ??
                                                                  false,
                                                              line: coverLyrics,
                                                              lineHeight:
                                                                  retro == null &&
                                                                      legacy ==
                                                                          null
                                                                  ? _CoverLine
                                                                        .height
                                                                  : poster
                                                                  ? PosterCoverLyrics
                                                                        .height
                                                                  : scrapbook
                                                                  ? ScrapbookCoverLyrics
                                                                        .height
                                                                  : _RetroCoverLyrics
                                                                        .height,
                                                              tallArtwork:
                                                                  poster,
                                                            ),
                                                    ),
                                                    // 预先建好的歌词页离屏时停下滚动和逐字动画，
                                                    // 露出一点就接着走。
                                                    AnimatedBuilder(
                                                      animation: _pages,
                                                      builder: _lyricsPane,
                                                      child: lyrics(),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                        ),
                                      ),
                                    ),
                                    if (!sleeve) const SizedBox(height: 4),
                                    AnimatedBuilder(
                                      animation: _pages,
                                      builder: (context, _) {
                                        final t = _lyricsT;
                                        // 标题和控件这一块也能下拉收起；进度条只认横向拖动，不冲突。
                                        return GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onVerticalDragUpdate: _dragBy,
                                          onVerticalDragEnd: _dragEnd,
                                          onVerticalDragCancel: _dragCancel,
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: _gutter,
                                            ),
                                            child: Column(
                                              children: [
                                                // 翻到歌词页时大标题收起，移到顶部的小标题条。
                                                if (!sleeve)
                                                  _Collapse(
                                                    open: 1 - t,
                                                    child: Padding(
                                                      padding: EdgeInsets.only(
                                                        bottom: fullCover
                                                            ? 6
                                                            : posterHero
                                                            ? 0
                                                            : 18 + 6 * roomy,
                                                      ),
                                                      child: _pageSwipe(
                                                        titleRow,
                                                      ),
                                                    ),
                                                  ),
                                                if (sleeveLyricsControls
                                                    case final dock?)
                                                  _Collapse(
                                                    open: t,
                                                    child: dock,
                                                  )
                                                else
                                                  ...controls(context, t),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 歌词背景自带色板时（例如流光或插件背景），控件随翻页从应用色板过渡到背景色板。
/// 没有自带色板就原样返回，不随翻页重建。
/// 整页样式（`LyricsStyle.ownsPlayer`）对应的播放器：消息、地铁线路、终端、Afterglow、CatBot:3 或 Terminal Code。
Widget _ownedPlayer(
  LyricsStyle style, {
  required List<LyricLine> lines,
  required LyricsClock clock,
  required bool lyricsLoading,
  required PlayerOptions options,
  required VoidCallback onClose,
  required VoidCallback onCast,
  required VoidCallback onSettings,
  VoidCallback? onAddToPlaylist,
}) => style is RetroPlayerLyrics && style.look == RetroPlayerLook.terminal
    ? PhosphorPlayer(
        lines: lines,
        clock: clock,
        lyricsLoading: lyricsLoading,
        options: options,
        onClose: onClose,
        onCast: onCast,
        onSettings: onSettings,
        onAddToPlaylist: onAddToPlaylist,
      )
    : style is RetroPlayerLyrics
    ? MetroPlayer(
        lines: lines,
        clock: clock,
        options: options,
        onClose: onClose,
        onCast: onCast,
        onSettings: onSettings,
      )
    : style is ChatLyrics
    ? ChatPlayer(
        lines: lines,
        clock: clock,
        lyricsLoading: lyricsLoading,
        options: options,
        onClose: onClose,
        onCast: onCast,
        onSettings: onSettings,
      )
    : style is JizuraLyrics
    ? JizuraPlayer(
        lines: lines,
        clock: clock,
        lyricsLoading: lyricsLoading,
        options: options,
        onClose: onClose,
        onCast: onCast,
        onSettings: onSettings,
      )
    : style is CatbotLyrics
    ? CatbotPlayer(
        lines: lines,
        clock: clock,
        lyricsLoading: lyricsLoading,
        options: options,
        onClose: onClose,
        onSettings: onSettings,
      )
    : TerminalPlayer(
        lines: lines,
        clock: clock,
        lyricsLoading: lyricsLoading,
        options: options,
        onClose: onClose,
        onCast: onCast,
        onSettings: onSettings,
      );

class _ChromeFollow extends StatefulWidget {
  const _ChromeFollow({
    required this.pages,
    required this.reveal,
    required this.chrome,
    required this.child,
  });
  final Listenable pages;
  final double Function() reveal;
  final EchoColors? chrome;
  final Widget child;

  @override
  State<_ChromeFollow> createState() => _ChromeFollowState();
}

/// 色板没变就沿用同一份主题：铺满整页的背景（流光）翻页时过渡量恒为 1，
/// 每个滚动帧都派生新主题会让整页控件跟着重建。
class _ChromeFollowState extends State<_ChromeFollow> {
  ThemeData? _from, _themed;
  EchoColors? _base, _target;
  double _t = 0;

  @override
  void initState() {
    super.initState();
    widget.pages.addListener(_onPage);
  }

  @override
  void didUpdateWidget(_ChromeFollow old) {
    super.didUpdateWidget(old);
    if (old.pages != widget.pages) {
      old.pages.removeListener(_onPage);
      widget.pages.addListener(_onPage);
    }
  }

  void _onPage() {
    if (widget.chrome != null && widget.reveal() != _t) setState(() {});
  }

  @override
  void dispose() {
    widget.pages.removeListener(_onPage);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.chrome;
    if (target == null) return widget.child;
    final theme = Theme.of(context);
    final base = EchoColors.of(context);
    final t = widget.reveal();
    if (_themed == null ||
        !identical(theme, _from) ||
        !identical(base, _base) ||
        !identical(target, _target) ||
        t != _t) {
      _from = theme;
      _base = base;
      _target = target;
      _t = t;
      _themed = theme.copyWith(
        extensions: [...theme.extensions.values, base.lerp(target, t)],
      );
    }
    return Theme(data: _themed!, child: widget.child);
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.source,
    required this.onClose,
    required this.onSettings,
    this.spring = false,
    this.wordmark = false,
    this.trailing,
    this.pages,
    this.wordmarkFade,
    this.sleeve = false,
    this.onSleeveCover,
  });
  final String source;
  final VoidCallback onClose, onSettings;

  /// 「全屏封面」和「唱片内页」用字距拉开的 ECHO。
  final bool wordmark, sleeve, spring;

  /// 翻页时 ECHO 跟着淡出：歌词页只留两侧按钮。
  final Listenable? pages;
  final double Function()? wordmarkFade;
  final VoidCallback? onSleeveCover;

  /// 换掉右侧的更多按钮，例如「全屏封面」的信号路径和投送。
  final List<Widget>? trailing;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final ink = sleeve ? c.accent ?? c.fg : c.fg;
    final headingStyle = TextStyle(
      fontSize: 14,
      letterSpacing: 3.5,
      color: ink,
    );
    // 两侧按钮的笔画落在 24 的页边上。
    final edge = sleeve
        ? 30.0
        : _gutter - PlayerGlyphSize.inset(44, PlayerGlyphSize.secondary);
    Widget backed(Widget button) {
      if (!spring) return button;
      return Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: c.surface.withValues(alpha: .83),
              shape: BoxShape.circle,
              border: Border.all(color: c.hair),
            ),
          ),
          button,
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(edge, sleeve ? 0 : 6, edge, 0),
      child: SizedBox(
        height: sleeve ? 48 : 52,
        child: Row(
          children: [
            backed(
              _GlyphButton(
                kind: PlayerGlyphKind.close,
                label: context.l10n.closePlayer,
                color: ink,
                onTap: onClose,
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                reverseDuration: Motion.of(context, Motion.fast),
                switchInCurve: Motion.emphasized,
                switchOutCurve: Motion.exit,
                // 新文字从下方升入，旧文字继续往上淡出，像一行字滚过去。
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween(
                      begin: child.key == ValueKey(source)
                          ? const Offset(0, .4)
                          : const Offset(0, -.4),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: wordmark
                    ? Padding(
                        key: const ValueKey('ECHO'),
                        // 右侧两个按钮比左侧多占一格，标题仍落在整行正中。
                        padding: EdgeInsets.only(
                          left: (trailing?.length ?? 0) > 1 ? 52 : 0,
                        ),
                        child: AnimatedBuilder(
                          animation: pages ?? const AlwaysStoppedAnimation(0),
                          child: Text(
                            'ECHO',
                            maxLines: 1,
                            textAlign: TextAlign.center,
                            style: headingStyle,
                          ),
                          builder: (context, child) {
                            final fade = (wordmarkFade?.call() ?? 1).clamp(
                              0.0,
                              1.0,
                            );
                            if (onSleeveCover case final back? when fade < .5) {
                              return Opacity(
                                opacity: 1 - 2 * fade,
                                child: Tooltip(
                                  message: context.l10n.retroShowCover,
                                  child: Pressable(
                                    onTap: back,
                                    semanticLabel: context.l10n.retroShowCover,
                                    child: SizedBox(
                                      height: 48,
                                      child: Center(
                                        child: Text(
                                          context.l10n.lyrics,
                                          maxLines: 1,
                                          style: headingStyle,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            }
                            return Opacity(
                              opacity: sleeve ? 2 * fade - 1 : fade,
                              child: child,
                            );
                          },
                        ),
                      )
                    : Text(
                        source,
                        key: ValueKey(source),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: .2,
                          color: c.fg2,
                        ),
                      ),
              ),
            ),
            ...?trailing,
            if (trailing == null)
              backed(
                _GlyphButton(
                  kind: PlayerGlyphKind.more,
                  label: context.l10n.playbackSettings,
                  color: c.fg,
                  onTap: onSettings,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 播放页左右页边。
const _gutter = 24.0;

/// 贴着页边放的 44 点按区：向外移，让 24 图标的笔画落在页边上。
Widget _edge(Widget child, {bool end = false}) {
  final d = PlayerGlyphSize.inset(44, PlayerGlyphSize.secondary);
  return Transform.translate(offset: Offset(end ? d : -d, 0), child: child);
}

/// 封面页：封面贴齐左右页边，当前歌词在封面下方左对齐。
/// 多出的高度按 5:4 分在封面上方和歌词下方，封面块整体略偏上。
class _CoverPage extends StatelessWidget {
  const _CoverPage({
    required this.cover,
    required this.playing,
    required this.onLike,
    this.line,
    this.lineHeight = _CoverLine.height,
    this.artwork,
    this.onOpenLyrics,
    this.immersiveArtwork = false,
    this.tallArtwork = false,
  });
  final CoverArt cover;
  final bool playing;

  /// 双击封面收藏；返回 false 表示这首不能收藏（电台、播客、PC 曲目）。
  final bool Function() onLike;
  final Widget? line;
  final double lineHeight;
  final Widget? artwork;
  final VoidCallback? onOpenLyrics;
  final bool immersiveArtwork;

  /// 「字排海报」的版面不是方的：占满整页宽高，歌词带贴在下面。
  final bool tallArtwork;

  static const _lineGap = 18.0;

  @override
  Widget build(BuildContext context) {
    if (immersiveArtwork && onOpenLyrics != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Semantics(
            label: context.l10n.lyrics,
            button: true,
            child: _DoubleTapLike(
              onLike: onLike,
              onTap: onOpenLyrics,
              child: const SizedBox.expand(),
            ),
          ),
          if (line case final lyric?)
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: _gutter),
                child: lyric,
              ),
            ),
        ],
      );
    }
    final full = line == null ? 0.0 : _lineGap + lineHeight;
    // 歌词行出现或撤掉时（换到有词或无词的歌），封面平滑挪位，不跳一下。
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: _gutter),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: full),
        duration: Motion.of(context, Motion.slow),
        curve: Motion.emphasized,
        builder: (context, animated, _) => LayoutBuilder(
          builder: (context, box) => _layout(context, box, animated, full),
        ),
      ),
    );
  }

  Widget _layout(
    BuildContext context,
    BoxConstraints box,
    double animated,
    double full,
  ) {
    final room = box.maxHeight >= math.max(full, animated);
    final below = room ? animated : 0.0;
    if (tallArtwork) {
      return Column(
        children: [
          const SizedBox(height: 4),
          Expanded(
            child: _DoubleTapLike(
              onLike: onLike,
              onTap: onOpenLyrics,
              child: artwork ?? _Artwork(cover: cover, playing: playing),
            ),
          ),
          if (below > 0)
            SizedBox(
              height: below,
              width: double.infinity,
              child: line == null || !room
                  ? null
                  : OverflowBox(
                      alignment: Alignment.topLeft,
                      minHeight: full,
                      maxHeight: full,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: line,
                      ),
                    ),
            ),
        ],
      );
    }
    final side = math.max(
      0.0,
      math.min(box.maxWidth, box.maxHeight - below - 16),
    );
    return Center(
      child: SizedBox(
        width: side,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Spacer(flex: 5),
            SizedBox.square(
              dimension: side,
              child: _DoubleTapLike(
                onLike: onLike,
                onTap: onOpenLyrics,
                child: artwork ?? _Artwork(cover: cover, playing: playing),
              ),
            ),
            if (below > 0)
              SizedBox(
                height: below,
                width: double.infinity,
                child: line == null || !room
                    ? null
                    : OverflowBox(
                        alignment: Alignment.topLeft,
                        minHeight: full,
                        maxHeight: full,
                        child: Padding(
                          padding: const EdgeInsets.only(top: _lineGap),
                          child: line,
                        ),
                      ),
              ),
            const Spacer(flex: 4),
          ],
        ),
      ),
    );
  }
}

/// 封面：播放时满尺寸、底下一片柔和的影子把它托离背景；暂停时缩回一点，影子跟着收拢变淡。
/// 唱片套样式贴平，不加影子。
class _Artwork extends StatelessWidget {
  const _Artwork({
    required this.cover,
    required this.playing,
    this.sleeve = false,
  });
  final CoverArt cover;
  final bool playing;
  final bool sleeve;

  @override
  Widget build(BuildContext context) {
    final up = playing || sleeve;
    final c = EchoColors.of(context);
    final dark = c.isDark;
    final framed = !sleeve && c.springChime;
    final duration = Motion.of(context, const Duration(milliseconds: 620));
    final radius = sleeve ? 0.0 : 12.0;
    final image = CoverCrossfade(
      cover: cover,
      duration: const Duration(milliseconds: 420),
      builder: (context, cover) => CoverImage(
        cover,
        radius: framed ? 8 : radius,
        border: !sleeve && !framed,
      ),
    );
    return AspectRatio(
      aspectRatio: 1,
      child: AnimatedScale(
        scale: up ? 1 : .9,
        duration: duration,
        curve: Motion.springOf(context),
        child: framed
            ? SpringJacket(child: image)
            : AnimatedContainer(
                duration: duration,
                curve: Motion.emphasized,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: sleeve
                      ? null
                      : [
                          BoxShadow(
                            color: Color.fromRGBO(
                              0,
                              0,
                              0,
                              (dark ? .42 : .16) * (up ? 1 : .55),
                            ),
                            blurRadius: up ? 44 : 22,
                            spreadRadius: -8,
                            offset: Offset(0, up ? 22 : 10),
                          ),
                        ],
                ),
                child: image,
              ),
      ),
    );
  }
}

class _RetroCoverLyrics extends StatelessWidget {
  const _RetroCoverLyrics({
    required this.lines,
    required this.clock,
    required this.onTap,
  });

  static const height = 60.0;
  final List<LyricLine> lines;
  final LyricsClock clock;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Pressable(
      semanticLabel: context.l10n.lyrics,
      onTap: onTap,
      child: SizedBox(
        height: height,
        child: ValueListenableBuilder<int>(
          valueListenable: clock,
          builder: (context, current, _) {
            final preview = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = current - 1; i <= current + 1; i++)
                  Expanded(
                    child: i < 0 || i >= lines.length
                        ? const SizedBox.shrink()
                        : Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              lines[i].text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: i == current ? 14 : 12,
                                color: i == current ? c.fg : c.fg3,
                                fontWeight: i == current
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                  ),
              ],
            );
            final line = current < 0 ? null : lines.elementAtOrNull(current);
            return line == null
                ? preview
                : CoverLyricCaption(
                    line: line,
                    clock: clock,
                    compact: preview,
                    style: TextStyle(
                      fontSize: 14,
                      color: c.fg,
                      fontWeight: FontWeight.w700,
                    ),
                  );
          },
        ),
      ),
    );
  }
}

/// 双击封面收藏：只收藏不取消，已收藏时也冒一下心形作确认。
class _DoubleTapLike extends StatefulWidget {
  const _DoubleTapLike({required this.onLike, required this.child, this.onTap});
  final bool Function() onLike;
  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_DoubleTapLike> createState() => _DoubleTapLikeState();
}

class _DoubleTapLikeState extends State<_DoubleTapLike>
    with SingleTickerProviderStateMixin {
  late final _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 720),
  );

  void _like() {
    if (!widget.onLike()) return;
    if (Motion.reduced(context)) return;
    _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: widget.onTap,
    onDoubleTap: _like,
    child: Stack(
      alignment: Alignment.center,
      children: [
        widget.child,
        IgnorePointer(
          child: AnimatedBuilder(
            animation: _pop,
            builder: (context, _) {
              final t = _pop.value;
              if (t == 0 || t == 1) return const SizedBox.shrink();
              // 前三成弹大，中段停住，后段淡出。
              final grow = Motion.spring.transform(math.min(t / .3, 1));
              final fade = t < .6 ? 1.0 : 1 - (t - .6) / .4;
              return Opacity(
                opacity: fade,
                child: Transform.scale(
                  scale: .4 + .6 * grow,
                  child: const Icon(
                    Icons.favorite_rounded,
                    size: 84,
                    color: Color(0xF2FFFFFF),
                    shadows: [Shadow(color: Color(0x40000000), blurRadius: 18)],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );
}

/// 封面下方的当前歌词，换句时上浮淡入，点它翻到歌词页。
class _CoverLine extends StatelessWidget {
  const _CoverLine({
    required this.lines,
    required this.clock,
    required this.onTap,
  });
  final List<LyricLine> lines;
  final LyricsClock clock;
  final VoidCallback onTap;

  static const height = 68.0;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final duration = Motion.of(context, const Duration(milliseconds: 520));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: ValueListenableBuilder<int>(
          valueListenable: clock,
          builder: (context, i, _) {
            final line = i < 0 ? null : lines.elementAtOrNull(i);
            return AnimatedSwitcher(
              duration: duration,
              switchInCurve: Motion.emphasized,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, .5),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              ),
              child: line == null
                  ? null
                  : CoverLyricCaption(
                      line: line,
                      clock: clock,
                      // 换歌后新歌词从第 0 行开始，行号相同也要换一次。
                      key: ValueKey((lines, i)),
                      style: TextStyle(
                        fontSize: 18,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: c.fg,
                      ),
                    ),
            );
          },
        ),
      ),
    );
  }
}

class _TitleRow extends StatefulWidget {
  const _TitleRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.album,
    required this.favorite,
    required this.localId,
    required this.showFavorite,
    required this.onPlaylist,
    this.onLyrics,
    this.legacy,
    this.titleInArtwork = false,
    this.sleeve = false,
    this.compactSleeve = false,
  });
  final String title, subtitle, album;

  /// 「全屏封面」右侧的歌词按钮，代替加入歌单。
  final VoidCallback? onLyrics;
  final bool favorite, showFavorite;
  final String? localId;
  final LegacyLyricsLook? legacy;
  final bool titleInArtwork;
  final bool sleeve, compactSleeve;

  /// 右侧按钮：加入歌单。收藏改由双击封面完成。
  final Future<void> Function()? onPlaylist;

  @override
  State<_TitleRow> createState() => _TitleRowState();
}

class _TitleRowState extends State<_TitleRow> {
  late bool _fav = widget.favorite;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.localId != null) {
      localCollectionChanges.addListener(_readFavorite);
      _readFavorite();
    }
  }

  /// 换歌时沿用同一行：收藏状态改读新曲目，文字交替过渡。
  @override
  void didUpdateWidget(_TitleRow old) {
    super.didUpdateWidget(old);
    if (old.localId == widget.localId &&
        old.favorite == widget.favorite &&
        old.title == widget.title &&
        old.subtitle == widget.subtitle) {
      return;
    }
    _fav = widget.favorite;
    _saving = false;
    if (old.localId == null && widget.localId != null) {
      localCollectionChanges.addListener(_readFavorite);
    } else if (old.localId != null && widget.localId == null) {
      localCollectionChanges.removeListener(_readFavorite);
    }
    if (widget.localId != null) _readFavorite();
  }

  Future<void> _readFavorite() async {
    final id = widget.localId;
    if (id == null) return;
    try {
      final value = await const LocalCollections().isFavorite(id);
      // 读完时已换到别的曲目，丢掉旧结果。
      if (mounted && !_saving && widget.localId == id) {
        setState(() => _fav = value);
      }
    } on Exception {
      // The existing track value remains visible if Room is temporarily unavailable.
    }
  }

  Future<void> _toggleFavorite() async {
    if (_saving) return;
    EchoHaptics.lightImpact(context);
    final id = widget.localId;
    if (id == null) {
      setState(() => _fav = !_fav);
      return;
    }
    _saving = true;
    final saved = await toggleDeviceFavorite(context, id);
    if (widget.localId != id) return;
    _saving = false;
    if (mounted && saved != null) setState(() => _fav = saved);
  }

  /// 双击封面：未收藏时收藏，已收藏不动。不能收藏的曲目返回 false。
  bool like() {
    if (!widget.showFavorite) return false;
    if (!_fav) {
      unawaited(_toggleFavorite());
    } else {
      EchoHaptics.lightImpact(context);
    }
    return true;
  }

  @override
  void dispose() {
    localCollectionChanges.removeListener(_readFavorite);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final poster = widget.legacy == LegacyLyricsLook.typePoster;
    final scrapbook = widget.legacy == LegacyLyricsLook.scrapbook;
    if (widget.sleeve) {
      return AnimatedSwitcher(
        duration: Motion.of(context, const Duration(milliseconds: 420)),
        reverseDuration: Motion.of(context, Motion.fast),
        switchInCurve: Motion.emphasized,
        switchOutCurve: Curves.easeIn,
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.topStart,
          children: [
            for (final child in previous)
              IgnorePointer(child: ExcludeSemantics(child: child)),
            ?current,
          ],
        ),
        transitionBuilder: _rise,
        child: RecordSleeveTrackText(
          key: ValueKey((widget.localId, widget.title, widget.subtitle)),
          title: widget.title,
          artist: widget.subtitle.isEmpty
              ? context.l10n.unknownArtist
              : widget.subtitle,
          compact: widget.compactSleeve,
          favorite: widget.showFavorite ? _fav : null,
          onFavorite: _toggleFavorite,
        ),
      );
    }
    if (widget.legacy == LegacyLyricsLook.fullCover) return _fullCover(c);
    // 海报版面里已排了标题、艺人和专辑，这一行只留着收藏状态，不占位置。
    if (poster && widget.titleInArtwork) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.of(context, const Duration(milliseconds: 420)),
            reverseDuration: Motion.of(context, Motion.fast),
            switchInCurve: Motion.emphasized,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [...previous, ?current],
            ),
            transitionBuilder: _rise,
            child: Column(
              key: ValueKey((widget.title, widget.subtitle, widget.album)),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.legacy == LegacyLyricsLook.scrapbook)
                  ScrapbookTitle(text: widget.title, size: 31)
                else if (!widget.titleInArtwork)
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: switch (widget.legacy) {
                        LegacyLyricsLook.fullCover => 24,
                        LegacyLyricsLook.grooveSpiral => 30,
                        final look? when look.isFullBleed => 37,
                        _ => 23,
                      },
                      height: widget.legacy == null ? 30 / 23 : 1.14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                      color: c.fg,
                    ),
                  ),
                ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: poster ? 24 : (scrapbook ? 15 : 16),
                      height: 22 / 16,
                      color: scrapbook ? c.fg : c.fg2,
                      fontWeight: scrapbook ? FontWeight.w500 : null,
                    ),
                  ),
                ],
                if (widget.album.isNotEmpty &&
                    !(poster && widget.titleInArtwork))
                  Text(
                    widget.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: scrapbook ? 13 : 12,
                      color: scrapbook ? c.fg2 : c.fg3,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (widget.legacy != null && !poster && widget.showFavorite)
          Pressable(
            semanticLabel: _fav
                ? context.l10n.unfavorite
                : context.l10n.favorite,
            onTap: _toggleFavorite,
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: scrapbook
                    ? Icon(
                        _fav
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: _fav ? (c.accent ?? c.fg) : c.fg,
                        size: 22,
                      )
                    : Icon(
                        _fav ? Icons.star : Icons.star_border,
                        color: c.fg,
                        size: 22,
                      ),
              ),
            ),
          ),
        if (widget.onPlaylist case final onPlaylist?)
          _edge(
            end: true,
            Pressable(
              scale: .8,
              semanticLabel: context.l10n.addToPlaylist,
              onTap: () {
                EchoHaptics.selectionClick(context);
                onPlaylist();
              },
              child: SizedBox.square(
                dimension: 44,
                child: Center(
                  child: PlayerGlyph(
                    PlayerGlyphKind.playlistAdd,
                    color: c.fg2,
                    size: PlayerGlyphSize.secondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 「全屏封面」照旧版：标题两行内、歌手淡一些，字带阴影；右边收藏星和歌词。
  Widget _fullCover(EchoColors c) {
    final muted = c.fg.withValues(alpha: .82);
    Widget button(String label, VoidCallback onTap, Widget icon) => Tooltip(
      message: label,
      child: Pressable(
        scale: .84,
        semanticLabel: label,
        onTap: onTap,
        child: SizedBox.square(dimension: 48, child: Center(child: icon)),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 420)),
              reverseDuration: Motion.of(context, Motion.fast),
              switchInCurve: Motion.emphasized,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (current, previous) => Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [...previous, ?current],
              ),
              transitionBuilder: _rise,
              child: Column(
                key: ValueKey((widget.title, widget.subtitle)),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 24,
                      height: 28 / 24,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.35,
                      color: c.fg,
                      shadows: fullCoverShadow,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 20 / 14,
                      color: muted,
                      shadows: fullCoverShadow,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (widget.showFavorite)
          button(
            _fav ? context.l10n.unfavorite : context.l10n.favorite,
            _toggleFavorite,
            Icon(
              _fav ? Icons.star_rounded : Icons.star_border_rounded,
              color: _fav ? c.fg : muted,
              size: 22,
            ),
          ),
        if (widget.onLyrics case final open?)
          button(
            context.l10n.lyrics,
            open,
            PlayerGlyph(PlayerGlyphKind.lyrics, color: muted, size: 22),
          ),
      ],
    );
  }
}

/// 换歌时的标题文字：新的从下方浮上来淡入，旧的向上淡出，同一方向走。
Widget _rise(Widget child, Animation<double> a) => AnimatedBuilder(
  animation: a,
  child: child,
  builder: (context, child) {
    final out = a.status == AnimationStatus.reverse;
    final v = a.value;
    return Opacity(
      opacity: v.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, (out ? -8 : 12) * (1 - v)),
        child: child,
      ),
    );
  },
);

/// 一行五个：播放方式、上一首、播放/暂停、下一首、队列。
/// 两端图标的笔画贴齐页边，五个中心等距分布。
class _Transport extends StatelessWidget {
  const _Transport({
    required this.player,
    required this.t,
    required this.mode,
    required this.onMode,
    required this.onQueue,
    required this.retro,
    this.legacy,
    required this.accent,
    this.split = false,
    this.onScrub,
    this.onMore,
    this.onCover,
    this.sleeveCover = false,
    this.litPlayButton = false,
  });
  final PlayerController player;

  /// 「全屏封面」的更多（封面页）和返回封面（歌词页）。
  final VoidCallback? onMore, onCover;

  /// 按住上一首、下一首快退快进后，让歌词跟着校准。
  final VoidCallback? onScrub;
  final PlayMode mode;
  final VoidCallback? onMode;
  final VoidCallback onQueue;
  final RetroPlayerLook? retro;
  final LegacyLyricsLook? legacy;
  final Color accent;
  final bool split, sleeveCover;
  final bool litPlayButton;

  /// 歌词页进度，越接近 1 越紧凑。
  final double t;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final playing = player.playing || player.buffering;
    final sleeveLyrics = retro == RetroPlayerLook.sleeve && !sleeveCover;
    void openModes() {
      EchoHaptics.selectionClick(context);
      showPlayModeSheet(context, player);
    }

    final modeButton = onMode == null
        ? const SizedBox.square(dimension: 44)
        : _GlyphButton(
            kind: switch (mode) {
              PlayMode.sequential => PlayerGlyphKind.sequential,
              PlayMode.loopAll => PlayerGlyphKind.repeat,
              PlayMode.loopOne => PlayerGlyphKind.repeatOne,
              PlayMode.shuffle => PlayerGlyphKind.shuffle,
              PlayMode.smartRadio => PlayerGlyphKind.smartRadio,
            },
            label: context.l10n.playModeSemantics(
              mode.localizedLabel(context.l10n),
            ),
            color: sleeveCover ? accent : c.fg2,
            box: sleeveCover ? 48 : 44,
            glyph: sleeveCover ? 20 : 24,
            selected: sleeveCover ? mode != PlayMode.sequential : null,
            onTap: onMode!,
            onLongPress: openModes,
          );
    final queueButton = _GlyphButton(
      kind: PlayerGlyphKind.queue,
      label: context.l10n.playQueue,
      color: c.fg2,
      box: sleeveLyrics ? 48 : 44,
      glyph: sleeveLyrics ? 20 : 24,
      onTap: onQueue,
    );
    if (legacy case final look?) {
      return LegacyTransport(
        look: look,
        player: player,
        compact: split || t > .66,
        split: split,
        modeButton: modeButton,
        queueButton: queueButton,
        onScrub: onScrub,
        moreButton: switch (onMore) {
          final more? => _GlyphButton(
            kind: PlayerGlyphKind.more,
            label: context.l10n.playbackSettings,
            color: c.fg2,
            onTap: more,
          ),
          null => null,
        },
        coverButton: switch (onCover) {
          final back? => Tooltip(
            message: context.l10n.retroShowCover,
            child: _GlyphButton(
              kind: PlayerGlyphKind.lyricsOn,
              label: context.l10n.retroShowCover,
              color: c.fg2,
              onTap: back,
            ),
          ),
          null => null,
        },
      );
    }

    double l(double a, double b) => a + (b - a) * t;
    final playBox = sleeveCover ? 64.0 : l(72, 60);
    final skipBox = sleeveCover || sleeveLyrics ? 48.0 : 56.0;
    final skipGlyph = sleeveCover
        ? 28.0
        : sleeveLyrics
        ? 26.0
        : l(PlayerGlyphSize.skip, 30);
    final transportColor = sleeveCover ? accent : c.fg;
    final buttons = <(double, Widget)>[
      if (sleeveLyrics)
        (48, queueButton)
      else
        (sleeveCover ? 48 : 44, modeButton),
      (
        skipBox,
        HoldScrub(
          player: player,
          forward: false,
          onSeek: onScrub,
          child: _GlyphButton(
            kind: PlayerGlyphKind.previous,
            label: context.l10n.previousTrack,
            box: skipBox,
            glyph: skipGlyph,
            color: transportColor,
            onTap: player.previous,
          ),
        ),
      ),
      (
        playBox,
        Pressable(
          scale: .88,
          semanticLabel: playing ? context.l10n.pause : context.l10n.play,
          onTap: () {
            EchoHaptics.lightImpact(context);
            player.toggle();
          },
          child: SizedBox.square(
            dimension: playBox,
            child: Center(
              child: c.springChime && retro == null && !litPlayButton
                  ? Container(
                      width: playBox - 6,
                      height: playBox - 6,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: c.accent,
                        border: Border.all(color: c.bg, width: 3),
                        boxShadow: [
                          BoxShadow(color: c.decor!.mark, spreadRadius: 1),
                        ],
                      ),
                      child: PlayPauseGlyph(
                        playing: playing,
                        color: c.bg,
                        size: 32,
                      ),
                    )
                  : litPlayButton
                  ? Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white,
                            Color.lerp(Colors.white, accent, .33)!,
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: accent.withValues(alpha: .23),
                            blurRadius: 20,
                          ),
                        ],
                      ),
                      child: PlayPauseGlyph(
                        playing: playing,
                        color: c.bg,
                        size: 32,
                      ),
                    )
                  : PlayPauseGlyph(
                      playing: playing,
                      color: transportColor,
                      size: sleeveCover
                          ? 48
                          : sleeveLyrics
                          ? 38
                          : l(PlayerGlyphSize.primary, 46),
                    ),
            ),
          ),
        ),
      ),
      (
        skipBox,
        HoldScrub(
          player: player,
          forward: true,
          onSeek: onScrub,
          child: _GlyphButton(
            kind: PlayerGlyphKind.next,
            label: context.l10n.nextTrack,
            box: skipBox,
            glyph: skipGlyph,
            color: transportColor,
            onTap: player.next,
          ),
        ),
      ),
      if (sleeveCover)
        (48, const SizedBox.square(dimension: 48))
      else if (onMore case final more? when sleeveLyrics)
        (
          48,
          _GlyphButton(
            kind: PlayerGlyphKind.more,
            label: context.l10n.playbackSettings,
            color: c.fg2,
            box: 48,
            glyph: 22,
            onTap: more,
          ),
        )
      else
        (44, queueButton),
    ];
    return SizedBox(
      height: sleeveCover ? 78 : playBox,
      child: sleeveCover || sleeveLyrics || split
          ? Row(
              children: [
                for (final (_, button) in buttons)
                  Expanded(child: Center(child: button)),
              ],
            )
          : LayoutBuilder(
              builder: (context, box) {
                // 两端 24 图标的笔画宽 16，中心离页边 8。
                const end = PlayerGlyphSize.secondary / 3;
                final step = (box.maxWidth - end * 2) / (buttons.length - 1);
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var i = 0; i < buttons.length; i++)
                      Positioned(
                        left: end + step * i - buttons[i].$1 / 2,
                        top: (playBox - buttons[i].$1) / 2,
                        child: buttons[i].$2,
                      ),
                  ],
                );
              },
            ),
    );
  }
}

/// 按比例收起或展开子项的高度，同时淡出。
class _Collapse extends StatelessWidget {
  const _Collapse({required this.open, required this.child});
  final double open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (open <= 0) return const SizedBox.shrink();
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: Motion.emphasized.transform(open),
        child: Opacity(opacity: Curves.easeIn.transform(open), child: child),
      ),
    );
  }
}

/// 歌词页顶部的小标题条：小封面、歌名、歌手。
class _MiniHeader extends StatelessWidget {
  const _MiniHeader({
    required this.cover,
    required this.title,
    required this.artist,
    this.sleeve = false,
    this.spring = false,
  });
  final CoverArt cover;
  final String title, artist;
  final bool sleeve, spring;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Padding(
      padding: spring
          ? const EdgeInsets.fromLTRB(16, 0, 4, 0)
          : sleeve
          ? const EdgeInsets.only(top: 4, bottom: 5)
          : const EdgeInsets.fromLTRB(24, 6, 24, 6),
      child: Row(
        children: [
          SizedBox.square(
            dimension: spring
                ? 68
                : sleeve
                ? 36
                : 48,
            child: spring
                ? SpringJacket(
                    child: CoverImage(cover, radius: 3, border: false),
                  )
                : CoverImage(cover, radius: 8),
          ),
          SizedBox(width: spring ? 6 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: sleeve ? 15 : 16,
                    fontWeight: sleeve ? FontWeight.w500 : FontWeight.w700,
                    color: c.fg,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: c.fg2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GlyphButton extends StatelessWidget {
  const _GlyphButton({
    required this.kind,
    required this.label,
    required this.color,
    required this.onTap,
    this.onLongPress,
    this.box = 44,
    this.glyph = 24,
    this.selected,
  });
  final PlayerGlyphKind kind;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final double box, glyph;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final spring = Motion.springOf(context);
    final button = Pressable(
      scale: .84,
      semanticLabel: label,
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox.square(
        dimension: box,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 新图标带一点回弹放大转入，旧图标收小淡出；两者叠在同一格里交接。
              // 回弹曲线会越过 1，只用在缩放和转角上，透明度另用不越界的曲线。
              AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                reverseDuration: Motion.of(context, Motion.fast),
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.center,
                  children: [...previous, ?current],
                ),
                transitionBuilder: (child, animation) {
                  final motion = CurvedAnimation(
                    parent: animation,
                    curve: spring,
                    reverseCurve: Motion.exit.flipped,
                  );
                  return FadeTransition(
                    opacity: CurvedAnimation(
                      parent: animation,
                      curve: const Interval(0, .55, curve: Curves.easeOut),
                      reverseCurve: Curves.easeIn.flipped,
                    ),
                    child: RotationTransition(
                      turns: Tween(begin: -.08, end: 0.0).animate(motion),
                      child: ScaleTransition(
                        scale: Tween(begin: .55, end: 1.0).animate(motion),
                        child: child,
                      ),
                    ),
                  );
                },
                child: PlayerGlyph(
                  kind,
                  key: ValueKey(kind),
                  color: color,
                  size: glyph,
                ),
              ),
              if (selected != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: selected! ? color : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 3),
                ),
            ],
          ),
        ),
      ),
    );
    return selected == null
        ? button
        : Semantics(selected: selected, child: button);
  }
}

/// 最下面一行：左边投送，右边歌词开关（翻到歌词页时填实），有插件时排在歌词左边。
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.showGestureTip,
    required this.casting,
    required this.onCast,
    this.onLyrics,
    this.lyricsOpen = false,
  });
  final bool casting;
  final bool showGestureTip;
  final VoidCallback onCast;
  final VoidCallback? onLyrics;
  final bool lyricsOpen;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Row(
      children: [
        _edge(
          _GlyphButton(
            kind: casting ? PlayerGlyphKind.casting : PlayerGlyphKind.cast,
            label: context.l10n.castToOtherDevices,
            color: c.fg2,
            onTap: onCast,
          ),
        ),
        Expanded(
          child: showGestureTip
              ? const PlayerGestureTip()
              : const SizedBox.shrink(),
        ),
        if (PluginScope.maybeOf(context)?.surfaces('player').isNotEmpty == true)
          Transform.translate(
            offset: Offset(onLyrics == null ? 10 : 0, 0),
            child: _PlayerPluginsButton(color: c.fg2),
          ),
        if (onLyrics case final open?)
          _edge(
            end: true,
            Tooltip(
              message: lyricsOpen
                  ? context.l10n.retroShowCover
                  : context.l10n.lyrics,
              child: _GlyphButton(
                kind: lyricsOpen
                    ? PlayerGlyphKind.lyricsOn
                    : PlayerGlyphKind.lyrics,
                label: lyricsOpen
                    ? context.l10n.retroShowCover
                    : context.l10n.lyrics,
                color: c.fg2,
                onTap: open,
              ),
            ),
          ),
      ],
    );
  }
}

class _PlayerPluginsButton extends StatelessWidget {
  const _PlayerPluginsButton({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: context.l10n.plugins,
    icon: Icon(
      Icons.extension_outlined,
      color: color,
      size: PlayerGlyphSize.secondary - 2,
    ),
    onPressed: () => showPlayerSheet<void>(
      context,
      title: context.l10n.plugins,
      builder: (_) => const Padding(
        padding: EdgeInsets.only(bottom: 20),
        child: PluginSlot(slot: 'player'),
      ),
    ),
  );
}
