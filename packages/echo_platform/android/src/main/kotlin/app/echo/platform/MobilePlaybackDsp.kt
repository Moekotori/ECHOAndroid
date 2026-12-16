package app.echo.platform

import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoChannelBalanceState
import app.echo.android.model.playback.EchoCompressorMode
import app.echo.android.model.playback.EchoDspSettings
import app.echo.android.model.playback.EchoHeadphoneCorrectionSettings
import app.echo.android.model.playback.EchoMsebState
import app.echo.android.model.playback.EchoReplayGainMode
import app.echo.android.model.playback.EchoReplayGainPreampMinDb
import app.echo.android.model.playback.EchoReplayGainPreampMaxDb
import app.echo.android.model.playback.EchoSoundEffectSettings
import app.echo.android.playback.EchoPlaybackProcessRuntime
import io.flutter.plugin.common.MethodCall

@UnstableApi
internal data class MobilePlaybackDsp(
    val equalizer: MobileEqualizer = MobileEqualizer(),
    val routing: EchoChannelBalanceState = EchoChannelBalanceState(),
    val mseb: EchoMsebState = EchoMsebState(),
    val correction: EchoHeadphoneCorrectionSettings = EchoHeadphoneCorrectionSettings(),
    val replayGain: EchoReplayGainMode? = null,
    val replayGainPreampDb: Float = 0f,
    val volumeDb: Float = 0f,
    val effects: EchoDspSettings = EchoDspSettings(),
) {
    fun applyTo(runtime: EchoPlaybackProcessRuntime, bypassed: Boolean) {
        val eq = runtime.equalizerController()
        equalizer.applyTo(eq, bypassed, if (bypassed) mseb.copy(enabled = false) else mseb)
        val headphone = if (bypassed) correction.copy(enabled = false) else correction
        if (eq.state.value.headphoneCorrection != headphone) {
            eq.setHeadphoneCorrection(headphone)
        }
        val channelBalance = runtime.channelBalanceController()
        val balanceState = if (bypassed) EchoChannelBalanceState() else routing
        if (channelBalance.state.value.copy(processingSampleRateHz = null) != balanceState) {
            channelBalance.setState(balanceState)
        }
        val dsp = if (bypassed) EchoDspSettings() else effects
        if (runtime.dspSettings != dsp) runtime.setDspSettings(dsp)
        val volumeLevel = if (bypassed) 0f else volumeDb
        if (runtime.volumeSettings.levelDb != volumeLevel) {
            runtime.setVolumeSettings(runtime.volumeSettings.copy(levelDb = volumeLevel))
        }

        val replayMode = replayGain.takeUnless { bypassed }
        if (replayMode != null && runtime.replayGainMode != replayMode) {
            runtime.setReplayGainMode(replayMode)
        }
        val normalizeVolume = replayMode != null
        val preamp = if (normalizeVolume) replayGainPreampDb else 0f
        if (runtime.replayGainEnabled != normalizeVolume || runtime.replayGainPreampDb != preamp) {
            runtime.setReplayGain(normalizeVolume, preampDb = preamp)
        }
    }
}

@UnstableApi
internal class MobileDspDecoder(private val catalog: MobileHeadphoneCatalog) {
    private var lastRequest: Triple<String, String, String?>? = null
    private var lastCorrection = EchoHeadphoneCorrectionSettings()

    suspend fun decode(call: MethodCall): MobilePlaybackDsp {
        val equalizer = MobileEqualizer.from(call)
        val balance = call.number("balance", -1f..1f)
        val stereo = call.argument<String>("stereoEffect")
        require(stereo in setOf("off", "crossfeed", "hrtf"))
        val compressor = call.argument<String>("compressor")
        val soundPreset = call.argument<String>("soundPreset")
        val loudness = call.argument<Map<*, *>>("loudness")
        val compensation = loudness?.get("compensation") as? Map<*, *>
        val effects = EchoDspSettings(
            limiterEnabled = requireNotNull(call.argument<Boolean>("limiter")),
            limiterCeilingDb = call.number("limiterCeilingDb", -6f..-0.1f),
            compressor = EchoCompressorMode.entries.firstOrNull { it.id == compressor }
                ?: throw IllegalArgumentException("Unknown compressor mode"),
            crossfeedEnabled = stereo == "crossfeed",
            crossfeedAmount = call.number("crossfeedAmount", 0f..0.6f),
            hrtfEnabled = stereo == "hrtf",
            hrtfAmount = call.number("hrtfAmount", 0f..1f),
            soundEffect = EchoSoundEffectSettings.fromStored(soundPreset != null, soundPreset),
            equalLoudnessEnabled = compensation != null,
            equalLoudnessReferenceDb = compensation?.number("referenceDb", -30f..0f) ?: -10f,
            equalLoudnessBassDb = compensation?.number("bassDb", 0f..12f) ?: 6f,
            equalLoudnessTrebleDb = compensation?.number("trebleDb", 0f..6f) ?: 3f,
        )
        val replayGain = when (call.argument<String>("replayGain")) {
            "off" -> null
            "auto" -> EchoReplayGainMode.Auto
            "track" -> EchoReplayGainMode.Track
            "album" -> EchoReplayGainMode.Album
            else -> throw IllegalArgumentException("Unknown ReplayGain mode")
        }
        return MobilePlaybackDsp(
            equalizer = equalizer,
            routing = mobileChannelRouting(balance, call.argument("channelRouting")),
            mseb = mobileMseb(call.argument("mseb")),
            correction = correction(call),
            replayGain = replayGain,
            replayGainPreampDb = loudness?.number("replayGainPreampDb", EchoReplayGainPreampMinDb..EchoReplayGainPreampMaxDb) ?: 0f,
            volumeDb = loudness?.number("volumeDb", -60f..0f) ?: 0f,
            effects = effects,
        )
    }

    private suspend fun correction(call: MethodCall): EchoHeadphoneCorrectionSettings {
        val id = call.argument<String>("headphoneProfile") ?: return EchoHeadphoneCorrectionSettings()
        val model = requireNotNull(call.argument<String>("headphoneModel"))
        val configuration = call.argument<String>("headphoneConfiguration")
        val request = Triple(id, model, configuration)
        if (lastRequest == request) return lastCorrection
        val correction = if (configuration == null) catalog.legacyAutoEqCorrection(model, id)
            else MobileHeadphoneCorrectionCodec.decode(id, model, configuration)
        lastRequest = request
        lastCorrection = correction
        return correction
    }

    private fun MethodCall.number(key: String, range: ClosedFloatingPointRange<Float>): Float =
        requireNotNull(argument<Number>(key)).toFloat().also { require(it in range) }
}
