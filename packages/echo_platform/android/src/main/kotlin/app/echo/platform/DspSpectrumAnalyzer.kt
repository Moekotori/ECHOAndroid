package app.echo.platform

import app.echo.android.playback.EchoDspSpectrumTap
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin

/** Hann-windowed FFT. Each logarithmic band shows the stronger channel in dBFS. */
internal class DspSpectrumAnalyzer {
    private val size = EchoDspSpectrumTap.frameCount
    private val hann = DoubleArray(size) { 0.5 - 0.5 * cos(2 * PI * it / size) }
    private val real = DoubleArray(size)
    private val imaginary = DoubleArray(size)
    private val cosines = DoubleArray(size / 2) { cos(-2 * PI * it / size) }
    private val sines = DoubleArray(size / 2) { sin(-2 * PI * it / size) }
    private val reversed = IntArray(size) { Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(size)) }
    private val power = DoubleArray(size / 2 + 1)

    data class Result(
        val maxHz: Int,
        val before: DoubleArray,
        val after: DoubleArray,
        val clippedSamples: Int,
        val outputPeakDbfs: Double?,
        val outputRmsDbfs: Double?,
        val inputRmsDbfs: Double?,
        val outputLeftPeakDbfs: Double?,
        val outputRightPeakDbfs: Double?,
    )

    fun analyze(window: EchoDspSpectrumTap.Window): Result {
        val maxHz = minOf(20_000, window.sampleRate / 2)
        return Result(
            maxHz,
            bands(window.beforeLeft, window.beforeRight, window.sampleRate, maxHz),
            bands(window.afterLeft, window.afterRight, window.sampleRate, maxHz),
            window.clippedSamples,
            window.peak.takeIf { it > 0 }?.let { 20 * log10(it.toDouble()) },
            window.meanSquare.takeIf { it > 0 }?.let { 10 * log10(it) },
            inputRms(window.beforeLeft, window.beforeRight),
            peakDbfs(window.afterLeft),
            peakDbfs(window.afterRight),
        )
    }

    private fun peakDbfs(samples: FloatArray): Double? {
        var peak = 0f
        for (sample in samples) if (sample.isFinite()) peak = maxOf(peak, kotlin.math.abs(sample))
        return peak.takeIf { it > 0f }?.let { 20 * log10(it.toDouble()) }
    }

    private fun inputRms(left: FloatArray, right: FloatArray): Double? {
        var power = 0.0
        for (i in left.indices) {
            val l = left[i].toDouble()
            val r = right[i].toDouble()
            if (l.isFinite()) power += l * l
            if (r.isFinite()) power += r * r
        }
        return power.takeIf { it > 0 }?.let { 10 * log10(it / (2 * left.size)) }
    }

    private fun bands(left: FloatArray, right: FloatArray, sampleRate: Int, maxHz: Int): DoubleArray {
        power.fill(0.0)
        accumulate(left)
        accumulate(right)
        val binsPerHz = size.toDouble() / sampleRate
        val ratio = maxHz / 30.0
        val bands = 64
        return DoubleArray(bands) { band ->
            val start = 30 * ratio.pow(band.toDouble() / bands) * binsPerHz
            val end = 30 * ratio.pow((band + 1.0) / bands) * binsPerHz
            val first = ceil(start).toInt().coerceIn(1, size / 2)
            val last = floor(end).toInt().coerceIn(1, size / 2)
            val peak = if (last >= first) {
                var bandPeak = 0.0
                for (bin in first..last) bandPeak = maxOf(bandPeak, power[bin])
                bandPeak
            } else {
                val blend = (start + end) / 2
                val low = floor(blend).toInt().coerceAtLeast(1)
                val fraction = (blend - low).coerceIn(0.0, 1.0)
                power[low] * (1 - fraction) + power[first] * fraction
            }
            // The Hann window has a coherent gain of 0.5. The spectrum is single-sided.
            (10 * log10(peak * (4.0 / size).pow(2))).coerceIn(-90.0, 18.0)
        }
    }

    private fun accumulate(samples: FloatArray) {
        for (i in samples.indices) {
            val index = reversed[i]
            val sample = samples[i]
            real[index] = if (sample.isFinite()) sample * hann[i] else 0.0
            imaginary[index] = 0.0
        }
        var width = 2
        while (width <= size) {
            val half = width / 2
            val step = size / width
            for (start in 0 until size step width) {
                for (offset in 0 until half) {
                    val left = start + offset
                    val right = left + half
                    val phase = offset * step
                    val x = real[right] * cosines[phase] - imaginary[right] * sines[phase]
                    val y = real[right] * sines[phase] + imaginary[right] * cosines[phase]
                    real[right] = real[left] - x
                    imaginary[right] = imaginary[left] - y
                    real[left] += x
                    imaginary[left] += y
                }
            }
            width *= 2
        }
        for (bin in 1 until power.size) {
            power[bin] = maxOf(power[bin], real[bin] * real[bin] + imaginary[bin] * imaginary[bin])
        }
    }
}
