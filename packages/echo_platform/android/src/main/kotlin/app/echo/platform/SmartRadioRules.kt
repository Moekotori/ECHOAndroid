package app.echo.platform

import kotlin.math.abs

internal enum class SmartRadioStrategy { similar, deepCuts, recentlyAdded, night, headphoneTest }

internal data class RadioInterval(val enabled: Boolean, val window: Int)

internal data class RadioIdentity(val id: String, val artist: String, val album: Pair<String, String>?) {
    companion object {
        fun from(id: String, artist: String?, album: String?, albumArtist: String?): RadioIdentity {
            fun key(value: String?) = value.orEmpty().trim().lowercase()
            val credit = key(artist)
            return RadioIdentity(id, credit, key(album).takeIf(String::isNotEmpty)?.let {
                it to key(albumArtist).ifEmpty { credit }
            })
        }
    }
}

internal data class RadioPick(val identity: RadioIdentity, val score: Double, val reasons: List<String>)

// Selection order and default windows follow echo-library/src/radio.rs in ECHO GPUI.
internal data class SmartRadioRules(
    val strategy: SmartRadioStrategy = SmartRadioStrategy.similar,
    val intervals: List<RadioInterval> = listOf(RadioInterval(true, 100), RadioInterval(false, 3), RadioInterval(false, 5)),
    val strict: Boolean = false,
) {
    fun choose(candidates: List<RadioPick>, history: List<RadioIdentity>, count: Int): List<RadioPick> {
        val available = candidates.toMutableList()
        val chosen = mutableListOf<RadioPick>()
        while (chosen.size < count) {
            val recent = (chosen.asReversed().map { it.identity } + history).take(100)
            val best = available.asSequence().map { pick ->
                val id = pick.identity
                val repeated = chosen.any { previous ->
                    id.artist.isNotEmpty() && previous.identity.artist == id.artist ||
                        id.album != null && previous.identity.album == id.album
                }
                val relaxation = relaxation(id, recent)
                Triple(pick, relaxation, repeated)
            }.filter { !strict || it.second == 0 }
                .minWithOrNull(compareBy({ it.second }, { it.third }, { -it.first.score })) ?: break
            if (best.second != 0 && chosen.isNotEmpty()) break
            chosen += best.first
            available.remove(best.first)
        }
        return chosen
    }

    private fun relaxation(candidate: RadioIdentity, history: List<RadioIdentity>): Int {
        val oldest = intervals.filter { it.enabled }.maxOfOrNull { it.window } ?: return 0
        for ((index, previous) in history.take(oldest).withIndex()) {
            fun inside(kind: Int) = intervals[kind].enabled && index < intervals[kind].window
            if (inside(0) && candidate.id == previous.id ||
                inside(1) && candidate.artist.isNotEmpty() && candidate.artist == previous.artist ||
                inside(2) && candidate.album != null && candidate.album == previous.album
            ) return oldest - index
        }
        return 0
    }
}

internal data class RadioSignals(
    val identity: RadioIdentity,
    val genre: String?,
    val related: String?,
    val liked: Boolean,
    val playCount: Int,
    val observed: Int,
    val completed: Int,
    val nights: Int,
    val lastDays: Double?,
    val addedDays: Double?,
    val sampleRate: Int,
    val bitDepth: Int,
    val lossless: Boolean,
    val bitrate: Double,
) {
    // Weights from echo-library/src/radio/scoring.rs for the signals stored on Android.
    fun rank(strategy: SmartRadioStrategy, seed: RadioIdentity, seedGenre: String?, order: Int): RadioPick {
        val rate = if (observed > 0) (completed.toDouble() / observed).coerceIn(0.0, 1.0) else 0.0
        val plays = maxOf(playCount, observed)
        var score = 0.0
        val reasons = linkedSetOf<String>()
        fun add(points: Double, reason: String) {
            score += points
            reasons += reason
        }
        when (strategy) {
            SmartRadioStrategy.similar -> {
                related?.let { add(when (it) { "work" -> 64.0; "composer" -> 40.0; else -> 28.0 }, it) }
                if (identity.artist.isNotEmpty() && identity.artist == seed.artist) add(48.0, "artist")
                if (identity.album != null && identity.album == seed.album) add(36.0, "album")
                if (!genre.isNullOrBlank() && genre == seedGenre) add(26.0, "genre")
            }
            SmartRadioStrategy.deepCuts -> {
                if (liked) add(78.0, "liked") else score -= 18.0
                score += if (plays == 0) 32.0 else (30.0 - plays * 7.0).coerceAtLeast(0.0)
                score += lastDays?.let { (it / 4).coerceAtMost(34.0) } ?: 24.0
            }
            SmartRadioStrategy.recentlyAdded -> {
                addedDays?.takeIf { it < 100.0 / 1.4 }?.let { add(100.0 - it * 1.4, "recent") }
                if (plays == 0) add(28.0, "unheard")
            }
            SmartRadioStrategy.night -> if (nights > 0) add((nights * 16.0).coerceAtMost(84.0), "night")
            SmartRadioStrategy.headphoneTest -> {
                if (sampleRate >= 88200 || bitDepth >= 24) add(72.0, "resolution")
                if (lossless) add(38.0, "lossless")
                score += ((bitrate - 900000) / 100000).coerceIn(0.0, 18.0)
            }
        }
        if (liked) score += 14.0
        score += rate * 22 - (1 - rate) * (observed * 6.0).coerceAtMost(34.0)
        score += lastDays?.let { (it / 12).coerceAtMost(18.0) } ?: 8.0
        val fallback = when {
            liked -> "liked"
            observed >= 2 && rate >= 0.7 -> "completion"
            plays == 0 -> "unheard"
            else -> "rare"
        }
        if (reasons.isEmpty() || fallback != "rare") reasons += fallback
        return RadioPick(identity, score + 0.5 / (order + 1), reasons.take(2))
    }
}
