package app.echo.platform.widget

import android.content.Context
import android.os.SystemClock
import androidx.media3.common.util.UnstableApi
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * What only the app knows: lyrics and cover hue for the current track, and the PC being remote
 * controlled. Remote button taps come back as `command` calls.
 */
@UnstableApi
internal class EchoWidgetChannel(context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "app.echo.platform/widgets")
    private val runtime = EchoWidgetRuntime.get(context)

    init {
        runtime.lyricsPlacementChanged = { placed -> channel.invokeMethod("lyricsPlaced", placed) }
        runtime.appearanceChanged = { style ->
            channel.invokeMethod(
                "appearanceChanged",
                mapOf("background" to style.background, "theme" to style.theme),
            )
        }
        channel.setMethodCallHandler(this)
        runtime.bindRemoteCommands { action, index ->
            val name = when (action) {
                EchoWidgetActions.Toggle -> "toggle"
                EchoWidgetActions.Next -> "next"
                EchoWidgetActions.Previous -> "previous"
                else -> return@bindRemoteCommands
            }
            channel.invokeMethod("command", mapOf("action" to name, "index" to index))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "refreshPlacement" -> {
                channel.invokeMethod("lyricsPlaced", runtime.lyricsPlaced())
                result.success(null)
            }
            "setTrack" -> {
                val trackId = call.argument<String>("trackId") ?: return result.error("badArgs", "trackId", null)
                val lines = call.argument<List<Map<String, Any?>>>("lyrics")?.mapNotNull { line ->
                    val at = (line["at"] as? Number)?.toLong() ?: return@mapNotNull null
                    EchoWidgetLyricLine(at, line["text"] as? String ?: "")
                }
                runtime.setTrack(trackId, call.argument<Number>("hue")?.toFloat(), lines)
                result.success(null)
            }
            "setRemote" -> {
                runtime.setRemote((call.arguments as? Map<*, *>)?.let(::remote))
                result.success(null)
            }
            "getAppearance" -> {
                val style = runtime.currentAppearance()
                result.success(
                    mapOf(
                        "background" to style.background,
                        "theme" to style.theme,
                        "editedByWidget" to runtime.isAppearanceEditedByWidget(),
                    ),
                )
            }
            "setAppearance" -> {
                val background = call.argument<String>("background")
                val theme = call.argument<String>("theme")
                runtime.setAppearance(
                    EchoWidgetAppearance(
                        background = EchoWidgetAppearance.normalizeBackground(background),
                        theme = EchoWidgetAppearance.normalizeTheme(theme),
                    ),
                    notifyApp = false,
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun remote(map: Map<*, *>): EchoWidgetModel = EchoWidgetModel(
        idle = false,
        mediaId = map["trackId"] as? String,
        title = map["title"] as? String ?: "",
        artist = map["artist"] as? String ?: "",
        playing = map["playing"] == true,
        positionMs = (map["positionMs"] as? Number)?.toLong() ?: 0,
        playbackRate = (map["playbackRate"] as? Number)?.toDouble()?.takeIf { it.isFinite() && it > 0 } ?: 1.0,
        durationMs = (map["durationMs"] as? Number)?.toLong() ?: 0,
        observedAt = SystemClock.elapsedRealtime(),
        device = map["device"] as? String ?: "PC",
        hue = (map["hue"] as? Number)?.toFloat()?.let(EchoWidgetArt::inRange) ?: EchoWidgetModel.DefaultHue,
        hasNext = map["canNext"] == true,
        hasPrevious = map["canPrevious"] == true,
    )

    fun close() {
        runtime.lyricsPlacementChanged = null
        runtime.appearanceChanged = null
        channel.setMethodCallHandler(null)
        runtime.bindRemoteCommands(null)
    }
}
