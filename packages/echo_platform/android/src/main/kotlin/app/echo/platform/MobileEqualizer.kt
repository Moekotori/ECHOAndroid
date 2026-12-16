package app.echo.platform

import androidx.media3.common.util.UnstableApi
import app.echo.android.model.playback.EchoEqFilterType
import app.echo.android.model.playback.EchoEqOptions
import app.echo.android.model.playback.EchoEqualizerShareCodec
import app.echo.android.model.playback.EchoEqualizerUserPreset
import app.echo.android.model.playback.EchoEqualizerPreset
import app.echo.android.model.playback.EchoMsebState
import app.echo.android.model.playback.OpraEqBand
import app.echo.android.playback.EchoEqualizerController
import io.flutter.plugin.common.MethodCall

/** The Flutter editor uses ten octave-wide bands; the native graphic preset bank has 31. */
@UnstableApi
internal data class MobileEqualizer(
    val enabled: Boolean = false,
    val gains: List<Float> = frequencies.map { 0f },
    val preamp: Float = 0f,
    val parametricBands: List<OpraEqBand>? = null,
    val portable: EchoEqualizerUserPreset? = null,
) {
    fun applyTo(controller: EchoEqualizerController, bypassed: Boolean, mseb: EchoMsebState) {
        val current = controller.state.value
        if (!enabled || bypassed) {
            if (current.enabled) controller.setEnabled(false, mseb) else controller.setMseb(mseb)
            return
        }
        if (portable != null) {
            controller.setConfig(
                true, EchoEqualizerPreset.Custom, portable.gainsDb, portable.preampDb,
                portable.filters, portable.sourceLabel, mseb, portable.options,
            )
            return
        }
        // Keep all ten filter slots during a drag so gain changes retain filter history.
        val filters = parametricBands ?: frequencies.mapIndexed { i, hz ->
            OpraEqBand(EchoEqFilterType.PeakDip, hz, gains[i], q = 1.4142135f, slope = null)
        }
        if (current.enabled && current.parametric && filters == current.filters &&
            current.options == EchoEqOptions()) {
            if (current.preampDb == preamp) {
                controller.setMseb(mseb)
                return
            }
            if (current.mseb == mseb) {
                controller.setPreamp(preamp)
                return
            }
        }
        // Publish a combined EQ/MSEB preset with its matching gain in one runtime update.
        controller.setConfig(true, EchoEqualizerPreset.Custom, emptyList(), preamp, filters,
            mseb = mseb, options = EchoEqOptions())
    }

    companion object {
        private val frequencies = mobileGraphicFrequencies

        fun from(call: MethodCall): MobileEqualizer {
            val bands = requireNotNull(call.argument<List<*>>("gainsDb"))
            require(bands.size == frequencies.size)
            val gains = bands.map { value ->
                requireNotNull((value as? Number)?.toFloat()).also { require(it in -12f..12f) }
            }
            val preamp = requireNotNull(call.argument<Number>("preampDb")).toFloat()
            require(preamp in -12f..0f)
            val filters = call.argument<List<Map<String, Any?>>>("parametricBands")?.let { rows ->
                require(rows.size in 1..31)
                rows.map { row ->
                    val type = when (row["type"]) {
                        "PK" -> EchoEqFilterType.PeakDip
                        "LS" -> EchoEqFilterType.LowShelf
                        "HS" -> EchoEqFilterType.HighShelf
                        else -> error("Unsupported filter")
                    }
                    val hz = requireNotNull((row["frequencyHz"] as? Number)?.toFloat())
                    val gain = requireNotNull((row["gainDb"] as? Number)?.toFloat())
                    val q = requireNotNull((row["q"] as? Number)?.toFloat())
                    require(hz in 20f..20000f && gain in -12f..12f && q in .1f..12f)
                    OpraEqBand(type, hz, gain, q, slope = null)
                }
            }
            val portable = call.argument<String>("portableEqualizer")?.let {
                requireNotNull(EchoEqualizerShareCodec.decode(it, "mobile-portable"))
            }
            return MobileEqualizer(requireNotNull(call.argument<Boolean>("enabled")), gains, preamp, filters, portable)
        }
    }
}
