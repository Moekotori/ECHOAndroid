package app.echo.platform

import android.content.Context
import android.os.Environment
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import app.echo.android.data.LibraryScanPolicy

/** A SAF grant can survive ejecting a card. Resolve its volume separately from its permission. */
internal class FolderStorage(private val context: Context) {
    private val manager = context.getSystemService(StorageManager::class.java)
    private val publicVolumeId = Regex("(?i)(?:[0-9a-f]{4}-[0-9a-f]{4}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})")

    fun volumes(): List<StorageVolume>? = try {
        manager?.storageVolumes
    } catch (_: SecurityException) { null }

    fun describe(documentId: String, volumes: List<StorageVolume>? = volumes()): Location {
        val (key, path) = LibraryScanPolicy.splitDocumentTreeId(documentId) ?: return Location(documentId, true)
        val primary = key.equals("primary", ignoreCase = true)
        val volume = volumes?.firstOrNull { if (primary) it.isPrimary else key.equals(it.uuid, ignoreCase = true) }
        val label = volume?.getDescription(context)?.takeIf { it.isNotBlank() }
        val root = when {
            label == null -> key
            primary || label.equals(key, ignoreCase = true) -> label
            else -> "$label ($key)"
        }
        val readable = when {
            volume != null -> volume.state == Environment.MEDIA_MOUNTED || volume.state == Environment.MEDIA_MOUNTED_READ_ONLY
            // Vendors can provide document IDs that have no corresponding public StorageVolume UUID.
            else -> volumes == null || !publicVolumeId.matches(key)
        }
        return Location(if (path.isEmpty()) root else "$root / $path", readable)
    }

    data class Location(val path: String, val readable: Boolean)
}
