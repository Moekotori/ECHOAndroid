package app.echo.android.connect

// 旧 ECHOAndroid 的 EchoLanRendererBrowser 只用到 Echo Link 局域网浏览器里的这两项。
// 这里按原实现提供，避免把整个 Echo Link 发现与配对解析带进 Flutter 构建。

enum class EchoLinkDiscoveryState { Idle, Searching, Watching, Failed }

object EchoLinkDiscoveryPolicy {
    fun decodeTxt(attributes: Map<String, ByteArray?>): Map<String, String> =
        attributes.mapNotNull { (key, value) ->
            val safeKey = key.trim().takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val text = value?.toString(Charsets.UTF_8)?.trim()?.takeIf { it.isNotEmpty() }
                ?: return@mapNotNull null
            safeKey to text
        }.toMap()
}
