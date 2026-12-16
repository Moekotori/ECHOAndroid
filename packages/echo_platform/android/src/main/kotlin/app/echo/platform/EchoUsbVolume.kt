package app.echo.platform

import android.content.SharedPreferences
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoUsbFineVolume
import app.echo.android.playback.EchoPlaybackProcessRuntime

/**
 * USB 独占输出的数字音量，按 DAC（VID:PID）分别记住。增益在 USB 打包时生效，
 * 不改 Android 媒体音量，由驱动选择软件增益或支持的 DAC 硬件音量。
 */
@UnstableApi
internal class EchoUsbVolume(private val preferences: SharedPreferences) {
    private val runtime = EchoPlaybackProcessRuntime
    private val saved = LinkedHashMap<String, Int>()
    private var device: String? = null

    init {
        preferences.getString(KEY, null).orEmpty().split(',').forEach { entry ->
            val parts = entry.split('=')
            val step = parts.getOrNull(1)?.toIntOrNull()
            if (parts.size == 2 && EchoUsbFineVolume.validKey(parts[0]) && step != null && step in 0..MAX) {
                saved[parts[0]] = step
            }
        }
        publish()
    }

    /** 换 DAC 时换成它记住的音量；没见过的 DAC 从 0 dB 开始。 */
    fun follow(vendorId: Int?, productId: Int?, connected: Boolean) {
        val key = if (connected) EchoUsbFineVolume.deviceKey(vendorId, productId) else null
        if (key == device) return
        device = key
        publish()
    }

    /** 每按一下 2 dB，最低一档是静音。认不出 DAC 时返回 null，按键交还系统。 */
    fun adjust(direction: Int): Int? {
        val key = device ?: return null
        val next = ((saved[key] ?: MAX) + direction.coerceIn(-1, 1) * KEY_STEP).coerceIn(0, MAX)
        saved.remove(key)
        saved[key] = next
        while (saved.size > EchoUsbFineVolume.MaxDevices) saved.remove(saved.keys.first())
        preferences.edit().putString(KEY, saved.entries.joinToString(",") { "${it.key}=${it.value}" }).apply()
        publish()
        return next
    }

    private fun publish() {
        val step = device?.let(saved::get) ?: MAX
        // 设备映射同时作为上限：会话先于设备绑定打开时，也不会以 0 dB 起播。
        runtime.setUsbOutputOptions(runtime.usbOutputOptions.withVolumeStep(step).copy(
            volumeDeviceKey = device,
            deviceVolumeSteps = saved.toMap(),
        ))
    }

    private companion object {
        const val KEY = "usbVolumeSteps"
        const val MAX = EchoUsbFineVolume.MaxStep
        const val KEY_STEP = 10
    }
}
