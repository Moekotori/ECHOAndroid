package app.echo.platform

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings
import android.text.TextUtils
import android.view.Gravity
import android.view.WindowManager
import android.widget.TextView
import androidx.core.content.ContextCompat
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.lyrics.EchoLyricLine
import app.echo.android.model.lyrics.EchoLyrics
import app.echo.android.model.settings.EchoLyricsOptions
import app.echo.android.playback.EchoNotificationLyricPolicy
import app.echo.android.playback.EchoPlaybackProcessRuntime
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

@UnstableApi
internal class EchoLyricsPresentation(
    private val context: Context,
    messenger: BinaryMessenger,
    scope: CoroutineScope,
    private val activity: () -> Activity?,
) : AutoCloseable {
    private val methods = MethodChannel(messenger, "app.echo.platform/playback/lyrics")
    private val windows = context.getSystemService(WindowManager::class.java)
    private val power = context.getSystemService(PowerManager::class.java)
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private val floating = MutableStateFlow(false)
    private val background = MutableStateFlow(false)
    private val screenVisible = MutableStateFlow(power.isInteractive && !keyguard.isKeyguardLocked)
    private var view: TextView? = null
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            screenVisible.value = intent.action != Intent.ACTION_SCREEN_OFF &&
                power.isInteractive && !keyguard.isKeyguardLocked
        }
    }

    private val job = scope.launch {
        combine(floating, background, screenVisible, EchoPlaybackProcessRuntime.lyricDisplaySnapshot) {
                enabled, away, visible, snapshot ->
            snapshot.current?.text?.takeIf {
                enabled && away && visible && snapshot.isPlaying && Settings.canDrawOverlays(context)
            }
        }.collect(::render)
    }

    init {
        ContextCompat.registerReceiver(context, screen, IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }, ContextCompat.RECEIVER_NOT_EXPORTED)
        methods.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "setOptions" -> {
                        EchoPlaybackProcessRuntime.setLyricsOptions(EchoLyricsOptions(
                            notificationEnabled = call.argument<Boolean>("notification") == true,
                            statusOverlayEnabled = call.argument<Boolean>("status") == true,
                            bluetoothDelayMs = call.argument<Int>("bluetoothDelayMs") ?: 0,
                        ))
                        floating.value = call.argument<Boolean>("floating") == true
                        result.success(null)
                    }
                    "setBackground" -> {
                        background.value = call.argument<Boolean>("background") == true
                        result.success(null)
                    }
                    "setLyrics" -> {
                        val trackId = call.argument<String>("trackId")
                        if (trackId == null || trackId == EchoPlaybackProcessRuntime.surfaceSnapshot.mediaId) {
                            val rows = call.argument<List<Map<String, Any?>>>("lines").orEmpty().take(4000)
                            val translated = call.argument<Boolean>("notificationTranslation") == true
                            val lines = rows
                                .mapNotNull { row ->
                                    val at = (row["atMs"] as? Number)?.toLong() ?: return@mapNotNull null
                                    val text = (row["text"] as? String)?.take(300) ?: return@mapNotNull null
                                    EchoLyricLine(startMs = at, text = text, translation = (row["translation"] as? String)?.take(300))
                                }
                            EchoPlaybackProcessRuntime.setDisplayLyrics(
                                lines.takeIf { it.isNotEmpty() }?.let { EchoLyrics(lines = it) },
                            )
                            EchoPlaybackProcessRuntime.setNotificationLyrics(
                                EchoNotificationLyricPolicy.document(trackId, lines.map { line ->
                                    val translation = line.translation?.trim()
                                    val display = if (translated && !translation.isNullOrBlank() && translation != line.text && line.text.isNotBlank()) {
                                        "${line.text}  ·  $translation"
                                    } else line.text
                                    line.startMs to display
                                }),
                            )
                        }
                        result.success(null)
                    }
                    "openOverlayPermission" -> {
                        val host = checkNotNull(activity())
                        host.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.fromParts("package", host.packageName, null)))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("lyricsPresentationUnavailable", "Lyrics display is unavailable", null)
            }
        }
    }

    private fun render(line: String?) {
        if (line.isNullOrBlank()) {
            hide()
            return
        }
        val shown = view ?: TextView(context).apply {
            textSize = 16f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
            val size = (resources.displayMetrics.density * 12).toInt()
            setPadding(size, size, size, size)
            this.background = GradientDrawable().apply {
                setColor(Color.BLACK)
                cornerRadius = size.toFloat()
            }
        }.also { label ->
            val layout = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = (context.resources.displayMetrics.density * 56).toInt()
                alpha = .6f
            }
            if (runCatching { windows.addView(label, layout) }.isFailure) return
            view = label
        }
        shown.text = line
    }

    private fun hide() {
        view?.let { runCatching { windows.removeViewImmediate(it) } }
        view = null
    }

    override fun close() {
        methods.setMethodCallHandler(null)
        job.cancel()
        context.unregisterReceiver(screen)
        hide()
    }
}
