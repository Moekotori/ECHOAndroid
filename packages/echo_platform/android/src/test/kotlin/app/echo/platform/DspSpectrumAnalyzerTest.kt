package app.echo.platform

import app.echo.android.playback.EchoDspSpectrumTap
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.sin

class DspSpectrumAnalyzerTest {
    @Test fun reportsIndependentPostDspChannelPeaks() {
        val session = EchoDspSpectrumTap.Session()
        val size = EchoDspSpectrumTap.frameCount
        val pcm = ByteBuffer.allocate(size * 8).order(ByteOrder.nativeOrder())
        repeat(size) {
            pcm.putFloat(0.5f).putFloat(-0.125f)
        }
        pcm.flip()
        assertEquals(size, session.begin(48_000, size))
        session.capture(pcm, 2, size, beforeEq = false)
        session.finish(size, 0)

        val result = DspSpectrumAnalyzer().analyze(requireNotNull(session.take()))
        assertEquals(-6.021, requireNotNull(result.outputLeftPeakDbfs), .002)
        assertEquals(-18.062, requireNotNull(result.outputRightPeakDbfs), .002)
    }

    @Test fun capturesAnEqGainEvenWithOppositeStereoPolarity() {
        val session = EchoDspSpectrumTap.Session()
        val size = EchoDspSpectrumTap.frameCount
        val input = ByteBuffer.allocate(size * 8 + 8).order(ByteOrder.nativeOrder())
        fun capture(gain: Double, beforeEq: Boolean) {
            input.clear()
            input.position(8)
            repeat(size) { i ->
                val sample = (gain * sin(2 * PI * 43 * i / size)).toFloat()
                input.putFloat(sample).putFloat(-sample)
            }
            input.flip()
            input.position(8)
            session.capture(input, 2, size, beforeEq)
            assertEquals(8, input.position())
        }
        assertEquals(size, session.begin(48_000, size))
        capture(.25, true)
        capture(.5, false)
        session.finish(size, 3, samplePeak = 1.25f, sumSquares = size * .5, measuredSamples = size * 2)
        assertEquals(0, session.begin(48_000, size))

        val result = DspSpectrumAnalyzer().analyze(requireNotNull(session.take()))
        val peak = result.before.indices.maxBy { result.before[it] }
        assertTrue("1 kHz peak falls in the expected logarithmic band", peak in 33..35)
        assertEquals(-12.04, result.before[peak], .15)
        assertEquals(6.02, result.after[peak] - result.before[peak], .15)
        assertEquals(3, result.clippedSamples)
        assertEquals(1.938, requireNotNull(result.outputPeakDbfs), .002)
        assertEquals(-6.021, requireNotNull(result.outputRmsDbfs), .002)
        assertEquals(-15.051, requireNotNull(result.inputRmsDbfs), .002)
        assertNull(session.take())
    }

    @Test fun aStreamResetDropsBothCompleteAndPartialWindows() {
        val session = EchoDspSpectrumTap.Session()
        val size = EchoDspSpectrumTap.frameCount
        session.begin(48_000, size)
        session.finish(size, 12)
        session.invalidate()
        assertNull(session.take())
        session.begin(48_000, size / 2)
        session.finish(size / 2, 12)
        assertEquals(size, session.begin(44_100, size))
        session.finish(size, 0)
        val window = requireNotNull(session.take())
        assertEquals(44_100, window.sampleRate)
        assertEquals(0, window.clippedSamples)
    }
}
