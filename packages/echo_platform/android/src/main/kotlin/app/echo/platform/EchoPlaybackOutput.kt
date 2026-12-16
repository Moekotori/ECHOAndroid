package app.echo.platform

import android.content.Context
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoBitPerfectState
import app.echo.android.model.playback.EchoPlaybackDiagnostics
import app.echo.android.playback.withUsbAudioStatus
import io.flutter.plugin.common.MethodCall
import app.echo.android.model.playback.EchoUsbDsdMode
import app.echo.android.model.playback.EchoUsbFineVolume
import app.echo.android.model.playback.EchoUsbPcmReconstruction
import app.echo.android.model.playback.EchoUsbPcmUpsamplingMode
import app.echo.android.model.playback.EchoUsbPcmVoicing
import app.echo.android.playback.EchoDspSpectrumTap
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoUsbExclusiveApplyPolicy
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/** Keep USB attach and authorization handling alive along with the native media session. */
@UnstableApi
internal class EchoPlaybackOutput private constructor(context: Context, initialMode: Boolean) {
    private val runtime = EchoPlaybackProcessRuntime
    private val preferences = playbackPreferences(context)
    private val monitor = runtime.usbAudioMonitor(context)
    private val route = runtime.outputRouteMonitor(context).route
    private var routeIdentity: String? = null
    private var routeKey: String? = null
    var exclusive = initialMode
        private set
    val changes = combine(monitor.status, runtime.usbExclusiveStreamingRate, runtime.bitPerfectStates,
        runtime.usbPcmUpsampling, route, exclusiveMode) { Unit }

    private var bitPerfect = preferences.getBoolean("bitPerfect", true)
    val speedLocked get() = exclusive && bitPerfect
    private var dsp = MobilePlaybackDsp()
    private val usbVolume = EchoUsbVolume(preferences)

    init {
        val advanced = MobileUsbOptions.decode(preferences.getString("usbOptions", null))
        runtime.setUsbOutputOptions(advanced.applyTo(runtime.usbOutputOptions).copy(
            dsdMode = EchoUsbDsdMode.fromId(preferences.getString("dsdMode", null)),
            pcmUpsampling = EchoUsbPcmUpsamplingMode.fromId(preferences.getString("pcmUpsampling", null)),
            pcmVoicing = EchoUsbPcmVoicing.fromId(preferences.getString("pcmVoicing", null)),
            pcmReconstruction = EchoUsbPcmReconstruction.fromId(preferences.getString("pcmReconstruction", null)),
        ))
        applyListeningPolicy(preferences)
        runtime.setAudioRoutePlaybackPolicy(
            pauseOnDisconnect = preferences.getBoolean("pauseOnUnplug", true),
            resumeOnReconnect = preferences.getBoolean("resumeOnReconnect", false),
        )
        applyMode()
        exclusiveMode.value = exclusive
        runtime.scope.launch {
            var previous = monitor.status.value
            monitor.status.collect { status ->
                usbVolume.follow(status.vendorId, status.productId, status.connected)
                if (EchoUsbExclusiveApplyPolicy.shouldRebuildSinkAfterUsbRouteChange(
                        exclusiveEnabled = exclusive,
                        wasConnected = previous.connected,
                        isConnected = status.connected,
                        previouslyGranted = previous.hostPermissionGranted,
                        currentlyGranted = status.hostPermissionGranted,
                        previousDeviceName = previous.hostDeviceName,
                        currentDeviceName = status.hostDeviceName,
                    )) {
                    runtime.resetUsbPcmUpsampling()
                    runtime.reconfigureAudioPipeline(forceSinkReset = true)
                }
                previous = status
            }
        }
    }

    fun setListeningPolicy(call: MethodCall) = updateListeningPolicy(preferences, call)

    fun setMixWithOtherApps(enabled: Boolean) {
        preferences.edit().putBoolean("mixWithOtherApps", enabled).apply()
        applyListeningPolicy(preferences)
    }

    fun setUsbOptions(call: MethodCall) {
        val options = MobileUsbOptions.fromCall(call)
        preferences.edit().putString("usbOptions", options.encode()).apply()
        runtime.setUsbOutputOptions(options.applyTo(runtime.usbOutputOptions))
    }

    fun usbDiagnostics(): Map<String, Any?> =
        mobileUsbDiagnostics(EchoPlaybackDiagnostics().withUsbAudioStatus(monitor.status.value))

    fun setExclusive(enabled: Boolean, player: Player? = runtime.enginePolicyOrNull()?.boundPlayer()) {
        exclusive = enabled
        preferences.edit().putBoolean("usbExclusive", enabled).apply()
        applyMode()
        enforceDirectSpeed(player)
        exclusiveMode.value = enabled
    }

    fun enforceDirectSpeed(player: Player?) {
        if (speedLocked && player != null && player.playbackParameters != PlaybackParameters.DEFAULT) {
            player.playbackParameters = PlaybackParameters.DEFAULT
        }
    }

    /** Applies from the next process start. The current output keeps its mode. */
    fun setUsbAutoRequest(enabled: Boolean) {
        preferences.edit().putBoolean("usbAuto", enabled).apply()
    }

    fun setAudioRoutePolicy(pauseOnDisconnect: Boolean, resumeOnReconnect: Boolean) {
        preferences.edit().putBoolean("pauseOnUnplug", pauseOnDisconnect)
            .putBoolean("resumeOnReconnect", resumeOnReconnect).apply()
        runtime.setAudioRoutePlaybackPolicy(pauseOnDisconnect, resumeOnReconnect)
    }

    fun setPlaybackDsp(next: MobilePlaybackDsp, preferBitPerfect: Boolean) {
        if (dsp == next && bitPerfect == preferBitPerfect) return
        applyDspAndRoute(next, preferBitPerfect)
        dsp = next
        if (bitPerfect != preferBitPerfect) {
            bitPerfect = preferBitPerfect
            preferences.edit().putBoolean("bitPerfect", bitPerfect).apply()
        }
    }

    fun setDsdMode(mode: EchoUsbDsdMode) {
        val options = runtime.usbOutputOptions
        if (options.dsdMode == mode) return
        preferences.edit().putString("dsdMode", mode.id).apply()
        runtime.setUsbOutputOptions(options.copy(dsdMode = mode))
    }

    fun setPcmUpsampling(mode: EchoUsbPcmUpsamplingMode, voicing: EchoUsbPcmVoicing?,
        reconstruction: EchoUsbPcmReconstruction?) {
        val options = runtime.usbOutputOptions
        val next = options.copy(pcmUpsampling = mode, pcmVoicing = voicing ?: options.pcmVoicing,
            pcmReconstruction = reconstruction ?: options.pcmReconstruction)
        if (options == next) return
        preferences.edit().putString("pcmUpsampling", mode.id).putString("pcmVoicing", next.pcmVoicing.id)
            .putString("pcmReconstruction", next.pcmReconstruction.id).apply()
        runtime.setUsbOutputOptions(next)
    }

    fun requestUsbAccess() = monitor.prepareForTrack(null)

    /**
     * 独占且 DAC 在线时，音量键调 USB 输出音量。严格 bit-perfect 不允许改样本，只回报锁定。
     * 返回 null 时按键交还 Android 媒体音量。
     */
    fun usbVolumeKey(direction: Int): Map<String, Any?>? {
        val usb = monitor.status.value
        if (!exclusive || !usb.connected) return null
        if (runtime.usbVolumeLocked) return mapOf("locked" to true, "device" to usb.deviceName)
        val step = usbVolume.adjust(direction) ?: return null
        return mapOf("locked" to false, "db" to EchoUsbFineVolume.db(step).toDouble(), "muted" to (step == 0),
            "device" to usb.deviceName)
    }

    fun deviceStatus(playing: Boolean): Map<String, Any?> {
        val usb = monitor.status.value
        val sink = runtime.usbExclusiveSinkStatus
        val strict = runtime.bitPerfectStates.value.state
        val connected = usb.connected && usb.hostDeviceName != null
        val active = exclusive && connected && usb.hostPermissionGranted && playing && sink?.streaming == true
        val state = when {
            !exclusive -> "system"
            active && strict == EchoBitPerfectState.Direct -> "bitPerfect"
            active -> "usbExclusive"
            usb.hostPermissionPending -> "usbPermissionPending"
            !connected -> "usbDisconnected"
            !usb.hostPermissionGranted -> "usbPermissionRequired"
            else -> "usbReady"
        }
        val dsdMode = sink?.dsdMode?.takeIf { active && strict == EchoBitPerfectState.Direct }
        val dsdRateHz = when (dsdMode) {
            EchoUsbDsdMode.Native -> sink?.sampleRateHz?.times(32)
            EchoUsbDsdMode.Dop -> sink?.sampleRateHz?.times(16)
            else -> null
        }
        val pcmUpsampling = runtime.usbPcmUpsampling.value?.takeIf {
            state == "usbExclusive" && !speedLocked && it.deviceName == usb.hostDeviceName &&
                it.outputRateHz == sink?.sampleRateHz && it.mode == runtime.usbOutputOptions.pcmUpsampling
        }
        val system = route.value
        val dedicated = exclusive && connected
        val routeName = if (dedicated) usb.deviceName else system.deviceName
        val identity = when {
            dedicated -> "exclusiveUsb|${usb.vendorId}:${usb.productId}:${routeName.orEmpty()}"
            routeName != null || system.kind != "system" ->
                "${system.kind}|${system.address ?: routeName.orEmpty()}"
            else -> null
        }
        if (routeIdentity != identity) {
            routeIdentity = identity
            routeKey = identity?.let {
                java.security.MessageDigest.getInstance("SHA-256").digest(it.toByteArray(Charsets.UTF_8))
                    .take(16).joinToString("") { byte -> "%02x".format(byte) }
            }
        }
        return mapOf(
            "audioRouteKey" to routeKey,
            "audioRouteName" to routeName,
            "audioRouteKind" to if (dedicated) "usb" else system.kind,
            "pcmUpsampling" to pcmUpsampling?.let {
                mapOf("mode" to it.mode.id, "sourceRateHz" to it.sourceRateHz,
                    "outputRateHz" to it.outputRateHz, "factor" to it.factor, "fallback" to it.fallback?.id,
                    "voicing" to it.voicing.id, "reconstruction" to it.reconstruction.id)
            },
            "exclusive" to exclusive,
            "output" to state,
            "deviceName" to usb.deviceName,
            "usbDeviceKey" to EchoUsbFineVolume.deviceKey(usb.vendorId, usb.productId)
                ?.takeIf { connected },
            "sampleRateHz" to sink?.sampleRateHz?.takeIf { active },
            "bitDepth" to sink?.bitDepth?.takeIf { active },
            "dsdMode" to dsdMode?.id,
            "dsdRateHz" to dsdRateHz,
        )
    }

    private fun applyMode() {
        monitor.setExclusiveEnabled(exclusive)
        applyDspAndRoute(dsp, bitPerfect)
    }

    private fun applyDspAndRoute(effects: MobilePlaybackDsp, preferBitPerfect: Boolean) {
        val strict = exclusive && preferBitPerfect
        effects.applyTo(runtime, bypassed = strict)
        runtime.setUsbOutputMode(exclusive = exclusive, strict = strict)
        EchoDspSpectrumTap.session?.invalidate()
    }

    companion object {
        private var instance: EchoPlaybackOutput? = null
        private val exclusiveMode = MutableStateFlow<Boolean?>(null)

        fun get(context: Context) = getOrCreate(context) { initialExclusive(context) }

        fun toggleExclusive(context: Context): Boolean {
            val enabled = !(instance?.exclusive ?: initialExclusive(context))
            // On a cold toggle, initialize directly in the requested mode to avoid claiming a DAC when turning off.
            getOrCreate(context) { enabled }.setExclusive(enabled)
            return enabled
        }

        // Reading the tile must not initialize the output or request DAC access.
        fun observeExclusive(context: Context) = exclusiveMode.map { it ?: initialExclusive(context) }
            .distinctUntilChanged()

        private fun getOrCreate(context: Context, initialMode: () -> Boolean) = instance
            ?: EchoPlaybackOutput(context.applicationContext, initialMode()).also { instance = it }

        private fun playbackPreferences(context: Context) =
            context.getSharedPreferences("echo_mobile_playback", Context.MODE_PRIVATE)

        private fun initialExclusive(context: Context) = playbackPreferences(context).run {
            getBoolean("usbExclusive", false) && getBoolean("usbAuto", true)
        }
    }
}
