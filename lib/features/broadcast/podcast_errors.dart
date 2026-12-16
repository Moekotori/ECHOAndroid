import 'package:echo_platform/echo_platform.dart';

import '../../l10n/localization.dart';

/// 订阅失败时给用户看的原因。来自播客目录的节目地址是 Apple 给的，
/// 读到网页而不是 RSS 多半是节目源限制了当前网络，不让用户去检查地址。
String podcastSubscribeMessage(
  AppLocalizations l10n,
  Object error, {
  bool fromDirectory = false,
}) {
  if (error is! PodcastSubscribeException) return l10n.podcastReadError;
  return switch (error.failure) {
    PodcastSubscribeFailure.invalidAddress => l10n.podcastErrorInvalidAddress,
    PodcastSubscribeFailure.noPublicFeed => l10n.podcastErrorNoPublicFeed,
    PodcastSubscribeFailure.timeout => l10n.podcastErrorTimeout,
    PodcastSubscribeFailure.network => l10n.podcastErrorNetwork,
    PodcastSubscribeFailure.server => l10n.podcastErrorServer,
    PodcastSubscribeFailure.notFeed when fromDirectory =>
      l10n.podcastErrorFeedBlocked,
    PodcastSubscribeFailure.notFeed => l10n.podcastErrorNotFeed,
    PodcastSubscribeFailure.noEpisodes => l10n.podcastErrorNoEpisodes,
    PodcastSubscribeFailure.tooLarge => l10n.podcastErrorTooLarge,
    PodcastSubscribeFailure.limit => l10n.podcastErrorLimit,
  };
}

/// 添加弹层里的本地检查：只拦掉明显不是地址的输入，协议补全和
/// Apple 播客链接交给平台解析。
String? podcastAddressProblem(AppLocalizations l10n, String address) =>
    address.isEmpty || address.contains(RegExp(r'\s')) || !address.contains('.')
    ? l10n.podcastErrorInvalidAddress
    : null;
