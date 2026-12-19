package app.echo.platform

import android.content.SharedPreferences
import app.echo.android.data.EchoSettingsStore
import app.echo.android.model.playback.EchoAudioInterruptionPolicy
import app.echo.android.model.playback.EchoPlaybackDiagnostics
import app.echo.android.model.playback.EchoUsbBufferMode
import app.echo.android.model.playback.EchoUsbOutputOptions
import app.echo.android.model.playback.EchoUsbVolumeMode
import app.echo.android.playback.EchoPlaybackRuntimeOptionsStore
import io.flutter.plugin.common.MethodCall
import kotlinx.coroutines.flow.first
import org.json.JSONObject

internal fun applyListeningPolicy(prefs: SharedPreferences) {
    val current = EchoPlaybackRuntimeOptionsStore.options.value
    EchoPlaybackRuntimeOptionsStore.setListeningOptions(
        policy = EchoAudioInterruptionPolicy.fromId(prefs.getString("audioInterruptionPolicy", null)),
        finishTrack = current.sleepTimerFinishTrack,
        stopOnTaskRemoved = prefs.getBoolean("stopOnTaskRemoved", false),
        audioFocusEnabled = !prefs.getBoolean("mixWithOtherApps", false),
    )
    EchoPlaybackRuntimeOptionsStore.setMediaButtons(
        prefs.getBoolean("mediaModeButton", false), prefs.getBoolean("mediaStopButton", false),
    )
    EchoPlaybackRuntimeOptionsStore.setPauseOnMute(prefs.getBoolean("pauseOnMute", false))
}

internal fun updateListeningPolicy(prefs: SharedPreferences, call: MethodCall) {
    val interruption = requireNotNull(call.argument<String>("interruption"))
    require(EchoAudioInterruptionPolicy.entries.any { it.id == interruption })
    prefs.edit()
        .putString("audioInterruptionPolicy", interruption)
        .putBoolean("restartTrackOnLaunch", call.argument<Boolean>("restartTrackOnLaunch") == true)
        .putBoolean("mediaModeButton", call.argument<Boolean>("mediaModeButton") == true)
        .putBoolean("mediaStopButton", call.argument<Boolean>("mediaStopButton") == true)
        .putBoolean("pauseOnMute", requireNotNull(call.argument<Boolean>("pauseOnMute")))
        .putBoolean("stopOnTaskRemoved", requireNotNull(call.argument<Boolean>("stopOnTaskRemoved")))
        .apply()
    applyListeningPolicy(prefs)
}

/** Only replaces negotiated format and advanced settings, leaving the live volume and DSD mode intact. */
internal class MobileUsbOptions(private val settings: EchoUsbOutputOptions) {
    fun applyTo(current: EchoUsbOutputOptions) = current.copy(
        sampleRateHz = settings.sampleRateHz,
        bitDepth = settings.bitDepth,
        channelCount = settings.channelCount,
        keepAliveOnPause = settings.keepAliveOnPause,
        keepAliveByDevice = settings.keepAliveByDevice,
        dopDeviceLimits = settings.dopDeviceLimits,
        volumeMode = settings.volumeMode,
        bufferMode = settings.bufferMode,
    )

    fun encode() = JSONObject().apply {
        put("usbSampleRate", settings.sampleRateHz)
        put("usbBitDepth", settings.bitDepth)
        put("usbChannels", settings.channelCount)
        put("usbKeepAlive", settings.keepAliveOnPause)
        put("usbKeepAliveByDevice", JSONObject(settings.keepAliveByDevice).toString())
        put("usbDopLimits", JSONObject(settings.dopDeviceLimits).toString())
        put("usbVolumeMode", settings.volumeMode.id)
        put("usbBufferMode", settings.bufferMode.id)
    }.toString()

    companion object {
        fun fromCall(call: MethodCall) = read(JSONObject(call.arguments as Map<*, *>))

        fun decode(raw: String?) = read(parseObject(raw))

        private fun parseObject(raw: String?): JSONObject =
            raw?.takeIf { it.length <= 8192 }?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()

        private fun read(value: JSONObject): MobileUsbOptions {
            val limits = parseObject(value.optString("usbDopLimits"))
            val keepAlive = parseObject(value.optString("usbKeepAliveByDevice"))
            return MobileUsbOptions(EchoUsbOutputOptions(
                sampleRateHz = value.optInt("usbSampleRate"),
                bitDepth = value.optInt("usbBitDepth"),
                channelCount = value.optInt("usbChannels"),
                keepAliveOnPause = value.optBoolean("usbKeepAlive", true),
                keepAliveByDevice = keepAlive.keys().asSequence().mapNotNull { key ->
                    (keepAlive.opt(key) as? Boolean)?.let { key to it }
                }.toMap(),
                dopDeviceLimits = limits.keys().asSequence().associateWith { limits.optInt(it) },
                volumeMode = EchoUsbVolumeMode.fromId(value.optString("usbVolumeMode")),
                bufferMode = EchoUsbBufferMode.fromId(value.optString("usbBufferMode", "stable")),
            ).normalized)
        }
    }
}

internal suspend fun mobileLegacyAudioSettings(store: EchoSettingsStore): Map<String, Any> {
    val legacy = store.appSettings.first()
    val usb = legacy.usbOutputOptions
    val saved = store.readUsbOutputOptionsForMigration()
    return mapOf(
        "audioInterruptionPolicy" to legacy.audioInterruptionPolicy,
        "mixWithOtherApps" to !legacy.audioFocusEnabled,
        "pauseOnMute" to legacy.pauseOnMute,
        "stopOnTaskRemoved" to legacy.stopOnTaskRemoved,
        "usbSampleRate" to (saved?.optInt("sampleRateHz") ?: 0).toString(),
        "usbBitDepth" to (saved?.optInt("bitDepth") ?: 0).toString(),
        "usbChannels" to (saved?.optInt("channelCount") ?: 0).toString(),
        "usbKeepAlive" to usb.keepAliveOnPause,
        "usbKeepAliveByDevice" to JSONObject(usb.keepAliveByDevice).toString(),
        "usbDopLimits" to JSONObject(usb.dopDeviceLimits).toString(),
        "usbVolumeMode" to usb.volumeMode.id,
        "usbBufferMode" to (usb.bufferMode.id.takeIf { saved?.has("bufferMode") == true } ?: "stable"),
        "eqPortablePresets" to encodePortablePresets(legacy.equalizerUserPresets).toString(),
    )
}

internal fun mobileUsbDiagnostics(status: EchoPlaybackDiagnostics): Map<String, Any?> = mapOf(
    "device" to status.usbDeviceName,
    "vendorId" to status.usbVendorId,
    "productId" to status.usbProductId,
    "transport" to status.usbExclusiveTransport,
    "audioClass" to status.usbAudioClass,
    "interfaceCount" to status.usbAudioInterfaceCount,
    "streamingInterfaceCount" to status.usbAudioStreamingInterfaceCount,
    "isochronous" to status.usbAudioHasIsochronousOut,
    "feedback" to status.usbAudioHasFeedbackEndpoint,
    "endpointSummary" to status.usbAudioEndpointSummary,
    "descriptorError" to status.usbAudioDescriptorError,
    "supportedRates" to status.usbSupportedSampleRates,
    "supportedDepths" to status.usbSupportedBitDepths,
    "supportedChannels" to status.usbSupportedChannelCounts,
    "requestedRate" to status.usbLastRequestedSampleRateHz,
    "requestError" to status.usbLastRequestError?.kind?.name,
    "bitPerfect" to status.bitPerfectState.name,
    "volume" to status.usbVolume?.let { volume ->
        mapOf("requested" to volume.requested, "effective" to volume.effective,
            "hardwareDb" to volume.hardwareDb, "readbackVerified" to volume.readbackVerified,
            "checked" to volume.checked, "handoff" to volume.handoff,
            "reason" to volume.reason, "closed" to volume.sessionClosed)
    },
    "rules" to status.usbCompatibilityRules.map { rule ->
        mapOf("id" to rule.id, "reason" to rule.reason, "verification" to rule.verification)
    },
    "transfer" to status.usbTransfer?.let { sample ->
        mapOf("queuedFrames" to sample.queuedFrames, "minQueuedFrames" to sample.minQueuedFrames,
            "capacityFrames" to sample.capacityFrames, "sampleRateHz" to sample.sampleRateHz,
            "bytesPerFrame" to sample.bytesPerFrame, "audioUrbs" to sample.audioUrbs,
            "feedbackUrbs" to sample.feedbackUrbs, "audioPacketErrors" to sample.audioPacketErrors,
            "feedbackPacketErrors" to sample.feedbackPacketErrors, "submitFailures" to sample.submitFailures,
            "reapFailures" to sample.reapFailures, "supplyGapCount" to sample.supplyGapCount,
            "supplyGapFrames" to sample.supplyGapFrames, "invalidFeedbackCount" to sample.invalidFeedbackCount,
            "lastErrorSource" to sample.lastErrorSource, "lastErrorCode" to sample.lastErrorCode,
            "fatal" to sample.fatal, "closed" to sample.sessionClosed,
            "ageMs" to (android.os.SystemClock.elapsedRealtime() - sample.sampledAtElapsedMs).coerceAtLeast(0))
    },
)
