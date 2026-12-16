package app.echo.platform

import app.echo.android.model.library.LibraryFileFormat
import app.echo.android.model.library.LibraryTrackFilter
import app.echo.android.model.library.LibraryTrackSortMode

internal data class LocalBrowseOptions(val sort: LibraryTrackSortMode, val filter: LibraryTrackFilter)

internal fun localBrowseOptions(values: Map<String, Any?>): LocalBrowseOptions {
    fun text(key: String) = values[key] as? String ?: ""
    fun number(key: String) = values[key] as? Number
    return LocalBrowseOptions(
        LibraryTrackSortMode.valueOf(text("sort")),
        LibraryTrackFilter(
            favoritesOnly = values["favorites"] == true,
            formats = (values["formats"] as? List<*>)?.map { LibraryFileFormat.valueOf(it as String) }?.toSet().orEmpty(),
            minDurationMs = number("minDurationMs")?.toLong(), maxDurationMs = number("maxDurationMs")?.toLong(),
        ).normalized(),
    )
}

private val spaces = Regex("\\s+")
internal fun browseTerms(query: String) = query.trim().lowercase().split(spaces).filter(String::isNotEmpty).distinct()
