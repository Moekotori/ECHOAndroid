import 'package:echo_platform/echo_platform.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/colors.dart';
import '../../design/pressable.dart';
import '../../design/toast.dart';
import '../../l10n/localization.dart';
import 'artist_info.dart';
import 'artist_info_client.dart';

/// 艺人页首下方的简介：一段可展开的 Wikipedia 简介、基本资料和社交账号。
/// 查不到或离线时不占位置。
class ArtistAbout extends StatefulWidget {
  const ArtistAbout({
    super.key,
    required this.name,
    this.albums = const [],
    this.client,
    this.heading,
  });

  final String name;

  /// 同名艺人靠本地专辑名佐证。
  final List<String> albums;
  final ArtistInfoClient? client;
  final Widget Function(BuildContext, ArtistPortraitSource?)? heading;

  @override
  State<ArtistAbout> createState() => _ArtistAboutState();
}

class _ArtistAboutState extends State<ArtistAbout> {
  static const _collapsedLines = 3;
  static const _retryDelay = Duration(seconds: 4);

  ArtistInfo? _info;
  bool _expanded = false;
  Object? _request;
  String? _language;

  ArtistInfoClient get _client => widget.client ?? ArtistInfoClient.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = _locale();
    if (_language == locale) return;
    _language = locale;
    _load(locale);
  }

  @override
  void didUpdateWidget(ArtistAbout old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name ||
        !listEquals(old.albums, widget.albums) ||
        old.client != widget.client) {
      _load(_language!);
    }
  }

  String _locale() {
    final l = Localizations.localeOf(context);
    if (l.languageCode != 'zh') return l.languageCode;
    return l.scriptCode == 'Hant' ||
            const {'TW', 'HK', 'MO'}.contains(l.countryCode)
        ? 'zh_Hant'
        : 'zh';
  }

  void _load(String locale) {
    final request = _request = Object();
    _expanded = false;
    _info = null;
    if (widget.name.trim().isEmpty) return;
    final hit = _client.cached(widget.name, locale, albums: widget.albums);
    if (hit.hit) {
      if (_settled) {
        _info = hit.info;
      } else {
        _afterEntrance(request, hit.info);
      }
      return;
    }
    _fetch(request, locale, retries: 2);
  }

  /// 网络失败不会写进缓存；停留在页面上时稍后再查，最多 [retries] 次。
  void _fetch(Object request, String locale, {required int retries}) {
    _client
        .lookup(widget.name, locale: locale, albums: widget.albums)
        .then((info) {
          if (mounted && identical(_request, request)) {
            _afterEntrance(request, info);
          }
        })
        .catchError((Object e) {
          debugPrint('artist info lookup failed: $e');
          if (retries == 0) return;
          Future<void>.delayed(_retryDelay, () {
            if (mounted && identical(_request, request)) {
              _fetch(request, locale, retries: retries - 1);
            }
          });
        });
  }

  /// 页面还在推入时不改布局：简介和照片等转场结束后再进来，避免滑入途中内容跳动。
  bool get _settled => _entered(ModalRoute.of(context));

  // 推入的首帧是测量 Hero 用的离屏帧，那时动画固定为已完成，所以要排除离屏。
  static bool _entered(ModalRoute<Object?>? route) {
    final animation = route?.animation;
    return route == null ||
        animation == null ||
        (!route.offstage &&
            animation.status == AnimationStatus.completed &&
            animation.value >= 1);
  }

  void _afterEntrance(Object request, ArtistInfo? info) {
    void show() {
      if (mounted && identical(_request, request)) {
        setState(() => _info = info);
      }
    }

    final route = ModalRoute.of(context);
    final animation = route?.animation;
    if (animation == null || _entered(route)) {
      show();
      return;
    }
    var waiting = true;
    late final AnimationStatusListener listener;
    void check() {
      if (!waiting || !_entered(route)) return;
      waiting = false;
      animation.removeStatusListener(listener);
      show();
    }

    listener = (status) {
      if (status != AnimationStatus.dismissed) return check();
      waiting = false;
      animation.removeStatusListener(listener);
    };
    animation.addStatusListener(listener);
    // 没有转场的推入（如页面记忆恢复）不会再报状态，离屏帧之后补查一次。
    WidgetsBinding.instance.addPostFrameCallback((_) => check());
  }

  Future<void> _open(String url) async {
    if (await const ExternalLinks().open(url)) return;
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } on PlatformException {
      copied = false;
    }
    if (!mounted) return;
    showEchoToast(context, copied ? context.l10n.linkOpenFailed : url);
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    final details = AnimatedSize(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        child: info == null || _empty(info)
            ? const SizedBox(width: double.infinity)
            : Center(
                key: ValueKey((
                  info.musicBrainzId,
                  info.name,
                  info.wikipediaLanguage,
                )),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
                    child: _body(context, info),
                  ),
                ),
              ),
      ),
    );
    final heading = widget.heading;
    return heading == null
        ? details
        : Column(children: [heading(context, info?.portrait), details]);
  }

  bool _empty(ArtistInfo info) =>
      info.biography == null &&
      info.portrait == null &&
      info.social.isEmpty &&
      _facts(context, info).isEmpty;

  Widget _body(BuildContext context, ArtistInfo info) {
    final facts = _facts(context, info);
    final bio = info.biography;
    final references = [
      ...info.references,
      if (info.portrait case final portrait?)
        ArtistReference(
          context.l10n.artistPortraitSource,
          portrait.credit.toString(),
        ),
    ];
    // 没有简介时资料直接列出，不需要展开。
    final showFacts = facts.isNotEmpty && (bio == null || _expanded);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bio != null)
          _Biography(
            text: bio,
            expanded: _expanded,
            collapsedLines: _collapsedLines,
            canExpand: facts.isNotEmpty || references.isNotEmpty,
            onToggle: () => setState(() => _expanded = !_expanded),
          ),
        if (showFacts) ...[
          SizedBox(height: bio == null ? 0 : 16),
          _Facts(facts),
        ],
        if (bio != null && _expanded) ...[
          const SizedBox(height: 14),
          _Sources(
            notice: context.l10n.artistBioSource(
              'Wikipedia${info.wikipediaLanguage == null ? '' : ' (${info.wikipediaLanguage})'}',
            ),
            references: references,
            onOpen: _open,
          ),
        ],
        if (info.social.isNotEmpty) ...[
          const SizedBox(height: 14),
          _SocialRow(links: info.social, onOpen: _open),
        ],
        if (bio == null && references.isNotEmpty) ...[
          const SizedBox(height: 10),
          _Sources(references: references, onOpen: _open),
        ],
      ],
    );
  }

  List<(String, String)> _facts(BuildContext context, ArtistInfo info) {
    final l10n = context.l10n;
    final group = info.isGroup;
    return [
      if (info.area != null) (l10n.artistArea, info.area!),
      if (info.begin != null)
        (group ? l10n.artistFormed : l10n.artistBorn, info.begin!),
      if (info.end != null)
        (group ? l10n.artistDisbanded : l10n.artistDied, info.end!),
      if (info.genres.isNotEmpty) (l10n.genre, info.genres.join(' · ')),
      if (info.members.isNotEmpty)
        (
          l10n.artistMembers,
          info.members.join(l10n.localeName.startsWith('zh') ? '、' : ', '),
        ),
    ];
  }
}

class _Biography extends StatelessWidget {
  const _Biography({
    required this.text,
    required this.expanded,
    required this.collapsedLines,
    required this.canExpand,
    required this.onToggle,
  });

  final String text;
  final bool expanded, canExpand;
  final int collapsedLines;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final style = TextStyle(
      fontSize: 14,
      height: 1.62,
      letterSpacing: -.05,
      color: c.fg2,
    );
    // 简介只取首段导言；按空行分段。
    final paragraphs = text
        .split(RegExp(r'\n+'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: paragraphs.join('\n'), style: style),
          maxLines: collapsedLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final overflow = painter.didExceedMaxLines;
        painter.dispose();
        final toggles = overflow || canExpand;
        final l10n = context.l10n;
        return Pressable(
          scale: .99,
          onTap: toggles ? onToggle : null,
          semanticLabel: toggles
              ? (expanded ? l10n.collapse : l10n.expand)
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (expanded)
                for (var i = 0; i < paragraphs.length; i++)
                  Padding(
                    padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                    child: Text(paragraphs[i], style: style),
                  )
              else
                Text(
                  paragraphs.join('\n'),
                  maxLines: collapsedLines,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              if (toggles)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    expanded ? l10n.collapse : l10n.expand,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: c.fg,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts(this.facts);
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Column(
      children: [
        for (final (label, value) in facts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 56,
                  child: Text(
                    label,
                    style: TextStyle(fontSize: 12.5, height: 1.5, color: c.fg3),
                  ),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: TextStyle(fontSize: 13.5, height: 1.45, color: c.fg),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _SocialRow extends StatelessWidget {
  const _SocialRow({required this.links, required this.onOpen});
  final List<ArtistSocialLink> links;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    return Wrap(
      spacing: 18,
      runSpacing: 2,
      children: [
        for (final link in links)
          Pressable(
            scale: .94,
            onTap: () => onOpen(link.url),
            semanticLabel: _label(context, link.kind),
            child: SizedBox(
              height: 36,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SocialGlyph(link.kind, color: c.fg2),
                  const SizedBox(width: 6),
                  Text(
                    _label(context, link.kind),
                    style: TextStyle(fontSize: 13, color: c.fg),
                  ),
                  if (link.handle != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      link.handle!,
                      style: TextStyle(fontSize: 12, color: c.fg3),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

String _label(BuildContext context, ArtistLinkKind kind) => switch (kind) {
  ArtistLinkKind.official => context.l10n.artistOfficialSite,
  ArtistLinkKind.instagram => 'Instagram',
  ArtistLinkKind.youtube => 'YouTube',
  ArtistLinkKind.x => 'X',
  ArtistLinkKind.facebook => 'Facebook',
  ArtistLinkKind.tiktok => 'TikTok',
  ArtistLinkKind.weibo => context.l10n.artistWeibo,
  ArtistLinkKind.bilibili => 'bilibili',
  ArtistLinkKind.bluesky => 'Bluesky',
  ArtistLinkKind.threads => 'Threads',
  ArtistLinkKind.soundcloud => 'SoundCloud',
  ArtistLinkKind.bandcamp => 'Bandcamp',
};

class _SocialGlyph extends StatelessWidget {
  const _SocialGlyph(this.kind, {required this.color});
  final ArtistLinkKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final icon = switch (kind) {
      ArtistLinkKind.official => Icons.language_rounded,
      ArtistLinkKind.instagram => Icons.camera_alt_outlined,
      ArtistLinkKind.youtube => Icons.smart_display_outlined,
      ArtistLinkKind.facebook => Icons.facebook,
      ArtistLinkKind.tiktok => Icons.tiktok,
      ArtistLinkKind.weibo => Icons.forum_outlined,
      ArtistLinkKind.bilibili => Icons.live_tv_rounded,
      ArtistLinkKind.bluesky => Icons.cloud_outlined,
      ArtistLinkKind.threads => Icons.alternate_email_rounded,
      ArtistLinkKind.soundcloud => Icons.cloud_outlined,
      ArtistLinkKind.bandcamp => Icons.album_outlined,
      ArtistLinkKind.x => null,
    };
    if (icon != null) return Icon(icon, size: 17, color: color);
    // Material 没有 X 的图标，用字母代替。
    return SizedBox.square(
      dimension: 17,
      child: Center(
        child: Text(
          'X',
          style: TextStyle(
            fontSize: 14.5,
            height: 1,
            fontWeight: FontWeight.w800,
            color: color,
          ),
        ),
      ),
    );
  }
}

class _Sources extends StatelessWidget {
  const _Sources({this.notice, required this.references, required this.onOpen});
  final String? notice;
  final List<ArtistReference> references;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = EchoColors.of(context);
    final muted = TextStyle(fontSize: 11.5, height: 1.4, color: c.fg3);
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (notice != null) Text(notice!, style: muted),
        for (final r in references)
          Pressable(
            scale: .94,
            onTap: () => onOpen(r.url),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                r.label,
                style: muted.copyWith(
                  color: c.fg2,
                  decoration: TextDecoration.underline,
                  decorationColor: c.hair,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
