package app.echo.platform

import app.echo.android.model.playback.EchoHeadphoneCorrectionSettings
import app.echo.android.model.playback.EchoParametricEq
import app.echo.android.model.playback.OpraEqBand
import app.echo.android.model.playback.OpraHeadphoneCorrectionPreset
import org.json.JSONArray
import org.json.JSONObject

/** Persists an applied curve so playback can restore it without reopening a catalog. */
internal object MobileHeadphoneCorrectionCodec {
    private const val MaxConfigurationLength = 16_384
    private val preampRange = -60f..24f

    fun encode(preset: OpraHeadphoneCorrectionPreset): String? {
        if (preset.preampDb !in preampRange) return null
        val filters = EchoParametricEq.sanitize(preset.bands) ?: return null
        val bands = JSONArray()
        for (filter in filters) {
            bands.put(JSONObject()
                .put("type", filter.type)
                .put("frequencyHz", filter.frequencyHz.toDouble())
                .put("gainDb", filter.gainDb.toDouble())
                .put("q", filter.q?.toDouble())
                .put("slope", filter.slope?.toDouble()))
        }
        return JSONObject().put("preampDb", preset.preampDb.toDouble()).put("bands", bands).toString()
    }

    fun decode(id: String, model: String, configuration: String): EchoHeadphoneCorrectionSettings {
        require((id.startsWith("autoeq:") || id.startsWith("opra:")) && id.length <= 256)
        require(model.length in 1..512 && configuration.length in 1..MaxConfigurationLength)
        val preset = JSONObject(configuration)
        val preamp = preset.getDouble("preampDb").toFloat()
        require(preamp in preampRange)
        val bands = preset.getJSONArray("bands")
        require(bands.length() in 1..EchoParametricEq.MaxBands)
        val filters = List(bands.length()) { index ->
            val band = bands.getJSONObject(index)
            OpraEqBand(
                type = band.getString("type"),
                frequencyHz = band.getDouble("frequencyHz").toFloat(),
                gainDb = band.getDouble("gainDb").toFloat(),
                q = band.optionalFloat("q"),
                slope = band.optionalFloat("slope"),
            )
        }
        return EchoHeadphoneCorrectionSettings(true, id, model, preamp, requireNotNull(EchoParametricEq.sanitize(filters)))
    }

    private fun JSONObject.optionalFloat(key: String): Float? =
        if (isNull(key)) null else getDouble(key).toFloat().also { require(it.isFinite()) }
}
