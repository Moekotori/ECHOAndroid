import 'package:material_ui/material_ui.dart';

import '../../../design/cover_art.dart';

/// 互联页的展示模型。只描述界面需要的字段，真实会话、发现和账号接入时由适配层填充。

enum PeerState {
  /// 当前会话正在使用的设备。
  connected,
  connecting,

  /// 已配对且在局域网里找到，点一下即可连接。
  available,

  /// 新发现、尚未配对。
  discovered,
  pairing,

  /// 已配对但这次没找到。
  offline,
}

/// 一台 Echo Link 设备（PC 或另一台手机）。
@immutable
class LinkPeer {
  const LinkPeer({
    required this.id,
    required this.name,
    required this.kind,
    required this.state,
    this.address,
    this.paired = false,
    this.libraryOnly = false,
  });

  final String id, name;

  /// `pc`、`laptop`、`phone`
  final String kind;
  final PeerState state;

  /// 主机和端口，例如 `192.168.1.20:26789`。
  final String? address;

  /// 使用配对凭据，局域网直连设备可单独保存。
  final bool paired;

  /// 只读 Bridge：可浏览、取流，不能遥控。
  final bool libraryOnly;

  LinkPeer copyWith({PeerState? state, bool? paired, String? address}) =>
      LinkPeer(
        id: id,
        name: name,
        kind: kind,
        state: state ?? this.state,
        address: address ?? this.address,
        paired: paired ?? this.paired,
        libraryOnly: libraryOnly,
      );
}

/// 播放可以推送到的输出：本机、Echo Link 电脑、DLNA 渲染器和 Chromecast。
@immutable
class CastTarget {
  const CastTarget({
    required this.id,
    required this.name,
    required this.protocol,
    required this.icon,
    this.detail,
  });

  final String id, name, protocol;
  final IconData icon;
  final String? detail;
}

enum SourceHealth { synced, syncing, needsLogin }

/// 已接入的曲库来源：媒体服务器、网盘、局域网共享。
@immutable
class MediaSource {
  const MediaSource({
    required this.id,
    required this.name,
    required this.provider,
    required this.host,
    required this.health,
    this.summary,
  });

  final String id, name, host;
  final String? summary;
  final SourceProvider provider;
  final SourceHealth health;
}

enum SourceGroup { mediaServer, localNetwork }

enum SourceField {
  address,
  host,
  port,
  share,
  username,
  password,
  passwordOrKey,
}

/// 可添加的来源类型。[fields] 决定添加表单要问哪些信息。
@immutable
class SourceProvider {
  const SourceProvider({
    required this.id,
    required this.name,
    required this.mark,
    required this.hue,
    required this.group,
    required this.fields,
    this.browserSignIn = false,
  });

  final String id, name, mark;
  final SourceGroup group;
  final double hue;
  final List<SourceField> fields;
  final bool browserSignIn;
}

@immutable
class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.genre,
    required this.codec,
    required this.region,
    required this.cover,
    this.nowPlaying,
    this.listeners,
  });

  final String id, name, genre, codec, region;
  final CoverArt cover;
  final String? nowPlaying;
  final int? listeners;
}

@immutable
class PodcastShow {
  const PodcastShow({
    required this.id,
    required this.name,
    required this.author,
    required this.cover,
    this.unplayed = 0,
  });

  final String id, name, author;
  final CoverArt cover;
  final int unplayed;
}

@immutable
class PodcastEpisode {
  const PodcastEpisode({
    required this.id,
    required this.show,
    required this.title,
    required this.published,
    required this.duration,
    this.played = Duration.zero,
    this.downloaded = false,
  });

  final String id, title, published;
  final PodcastShow show;
  final Duration duration, played;
  final bool downloaded;

  double get progress =>
      duration.inSeconds == 0 ? 0 : played.inSeconds / duration.inSeconds;
}

/// 互联页一次展示所需的全部数据。
@immutable
class HubSnapshot {
  const HubSnapshot({
    required this.castTargets,
    required this.lanServers,
    required this.sources,
    required this.providers,
    required this.stations,
    required this.radioGenres,
    required this.shows,
    required this.episodes,
  });

  final List<CastTarget> castTargets;

  /// 局域网里发现、还没添加的媒体服务器（DLNA/UPnP、Jellyfin 等的广播）。
  final List<MediaSource> lanServers;
  final List<MediaSource> sources;
  final List<SourceProvider> providers;
  final List<RadioStation> stations;
  final List<String> radioGenres;
  final List<PodcastShow> shows;
  final List<PodcastEpisode> episodes;
}
