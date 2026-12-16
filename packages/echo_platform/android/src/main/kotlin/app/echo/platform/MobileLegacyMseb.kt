package app.echo.platform

import app.echo.android.data.EchoSettingsStore
import app.echo.android.model.playback.EchoMsebUserPresets
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal suspend fun mobileLegacyMseb(store: EchoSettingsStore): Map<String, Any> {
    val (state, presets) = store.readMsebForMigration()
    return buildMap {
        if (state != null) {
            put("enabled", state.enabled)
            put("values", state.values.map { it.toDouble() })
        }
        if (presets != null) {
            // The Flutter collection addresses presets by name. Keep same-name legacy entries selectable.
            val named = EchoMsebUserPresets.merge(emptyList(), presets) { UUID.randomUUID().toString() }
            val rows = JSONArray()
            for (preset in named) {
                rows.put(JSONObject().put("name", preset.name).put("values", JSONArray(preset.values)))
            }
            put("presets", rows.toString())
        }
    }
}
