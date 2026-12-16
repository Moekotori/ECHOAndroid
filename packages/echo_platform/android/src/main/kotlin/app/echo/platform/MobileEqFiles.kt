package app.echo.platform

import android.content.Context
import android.net.Uri
import app.echo.android.model.playback.EchoEqBundleCodec
import app.echo.android.model.playback.EchoEqFilterType
import app.echo.android.model.playback.EchoEqualizerUserPresets
import app.echo.android.model.playback.EchoEqImportConflict
import app.echo.android.model.playback.EchoEqPcJsonCodec
import app.echo.android.model.playback.EchoEqualizerShareCodec
import app.echo.android.model.playback.EchoEqualizerUserPreset
import app.echo.android.model.playback.OpraEqBand
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.ByteArrayOutputStream
import java.util.UUID

private fun EchoEqualizerUserPreset.portable(): Map<String, String> = mapOf(
    "id" to id,
    "name" to name,
    "code" to requireNotNull(EchoEqualizerShareCodec.encode(this)),
)

internal fun encodePortablePresets(presets: List<EchoEqualizerUserPreset>) =
    JSONArray(presets.map { it.portable() })

private fun decodePortablePresets(rows: List<Map<String, Any?>>) = rows.map { row ->
    requireNotNull(EchoEqualizerShareCodec.decode(row.getValue("code") as String, row.getValue("id") as String))
}

internal suspend fun readEqPresets(context: Context, uri: Uri) = withContext(Dispatchers.IO) {
    val output = ByteArrayOutputStream()
    requireNotNull(context.contentResolver.openInputStream(uri)).use { input ->
        val chunk = ByteArray(8192)
        while (true) {
            ensureActive()
            val count = input.read(chunk)
            if (count < 0) break
            require(count > 0 && output.size() + count <= EchoEqBundleCodec.MaxBytes)
            output.write(chunk, 0, count)
        }
    }
    EchoEqBundleCodec.decode(output.toString("UTF-8")).map { it.portable() }
}

internal fun mergeEqPresets(
    current: List<Map<String, Any?>>,
    incoming: List<Map<String, Any?>>,
    policy: String,
) = EchoEqBundleCodec.merge(
    decodePortablePresets(current),
    decodePortablePresets(incoming),
    EchoEqImportConflict.valueOf(policy),
    System.currentTimeMillis(),
).map { it.portable() }

internal suspend fun encodeEqExport(rows: List<Map<String, Any?>>, pcJson: Boolean) =
    withContext(Dispatchers.Default) {
        require(rows.size in 1..EchoEqualizerUserPresets.MaxCount)
        val presets = rows.map { row ->
            if (row.containsKey("code")) decodePortablePresets(listOf(row)).single()
            else flutterPreset(row)
        }
        if (pcJson) EchoEqPcJsonCodec.encode(presets) else EchoEqBundleCodec.encode(presets)
    }

internal suspend fun writeEqExport(context: Context, uri: Uri, raw: String) =
    withContext(Dispatchers.IO) {
        requireNotNull(context.contentResolver.openOutputStream(uri, "wt")).use {
            it.write(raw.toByteArray(Charsets.UTF_8))
        }
        true
    }

private fun flutterPreset(row: Map<String, Any?>): EchoEqualizerUserPreset {
    val bands = (row["bands"] as? List<*>)?.map { entry ->
        val band = entry as Map<*, *>
        val type = band["type"] as String
        require(type in setOf(EchoEqFilterType.PeakDip, EchoEqFilterType.LowShelf, EchoEqFilterType.HighShelf))
        OpraEqBand(type, (band["frequencyHz"] as Number).toFloat(),
            (band["gainDb"] as Number).toFloat(), (band["q"] as Number).toFloat(), null)
    }
    val gains = row.getValue("gains") as List<*>
    require(gains.size == mobileGraphicFrequencies.size)
    return EchoEqualizerUserPreset(
        id = UUID.randomUUID().toString(),
        name = row.getValue("name") as String,
        parametric = true,
        preampDb = (row["preampDb"] as? Number)?.toFloat() ?: 0f,
        filters = bands?.ifEmpty { listOf(OpraEqBand(EchoEqFilterType.PeakDip, 1000f, 0f, 1f, null)) }
            ?: mobileGraphicFrequencies.mapIndexed { index, hz ->
            val gain = (gains[index] as Number).toFloat()
            require(gain in -12f..12f)
            OpraEqBand(EchoEqFilterType.PeakDip, hz, gain, q = 1.4142135f, slope = null)
        },
    )
}

internal val mobileGraphicFrequencies = listOf(31f, 62f, 125f, 250f, 500f, 1000f, 2000f, 4000f, 8000f, 16000f)
