package app.echo.platform

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSpec
import app.echo.android.smb.EchoSmbEndpoint
import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.msfscc.FileAttributes
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.share.DiskShare
import java.io.IOException
import java.io.EOFException
import java.util.EnumSet
import java.util.concurrent.TimeUnit

internal class CloudSmb(address: String, user: String, private val secret: String) {
    private val endpoint = EchoSmbEndpoint.parseAddress(address) ?: throw CloudFailure("invalidAddress")
    private val domain = user.substringBefore('\\', "")
    private val username = user.substringAfter('\\')
    private val base = validated(endpoint.basePath)
    val normalized: String
        get() {
            val host = if (':' in endpoint.host) "[${endpoint.host}]" else endpoint.host
            val port = if (endpoint.port == 445) "" else ":${endpoint.port}"
            return "smb://$host$port/${endpoint.share}" + if (base.isEmpty()) "" else "/$base"
        }

    fun browse(folder: String?, cursor: String?): CloudDirectory =
        share { disk ->
            val path = path(folder.orEmpty())
            val rows = disk.list(path).filterNot { it.fileName in setOf(".", "..") }.mapNotNull { row ->
                val name = row.fileName
                if (name.isBlank() || '/' in name || '\\' in name) return@mapNotNull null
                val key = listOfNotNull(folder?.takeIf(String::isNotEmpty), name).joinToString("/")
                if (FileAttributes.FILE_ATTRIBUTE_DIRECTORY.value and row.fileAttributes != 0L) {
                    CloudEntry.folder(key, name)
                } else CloudEntry.sibling(key, name, null)
            }
            mountedPage(rows, cursor)
        }

    fun <T> share(block: (DiskShare) -> T): T =
        client.connect(endpoint.host, endpoint.port).use { connection ->
            val auth = if (username.isBlank()) AuthenticationContext.guest() else
                AuthenticationContext(username, secret.toCharArray(), domain.ifBlank { null })
            connection.authenticate(auth).use { session ->
                val disk = session.connectShare(endpoint.share) as? DiskShare ?: throw IOException("NAS share is unavailable")
                disk.use(block)
            }
        }

    fun open(key: String): SharedSmbFile {
        val path = path(key)
        val connection = client.connect(endpoint.host, endpoint.port)
        try {
            val auth = if (username.isBlank()) AuthenticationContext.guest() else
                AuthenticationContext(username, secret.toCharArray(), domain.ifBlank { null })
            val session = connection.authenticate(auth)
            val disk = session.connectShare(endpoint.share) as? DiskShare ?: throw IOException("NAS share is unavailable")
            val file = disk.openFile(path, EnumSet.of(AccessMask.GENERIC_READ), null, SMB2ShareAccess.ALL,
                SMB2CreateDisposition.FILE_OPEN, null)
            val length = file.fileInformation.standardInformation.endOfFile
            return SharedSmbFile(file, length) {
                runCatching { file.close() }
                runCatching { disk.close() }
                runCatching { session.close() }
                runCatching { connection.close() }
            }
        } catch (error: Exception) {
            runCatching { connection.close() }
            throw error
        }
    }

    private fun path(relative: String) = listOf(base, validated(relative)).filter(String::isNotEmpty)
        .joinToString("/").replace('/', '\\')

    private fun validated(path: String): String {
        require(path.length <= 8192)
        if (path.isEmpty()) return path
        val bits = path.split('/')
        require(bits.none { it.isBlank() || it == "." || it == ".." || '\\' in it || '\u0000' in it })
        return path
    }

    private companion object {
        val client = SMBClient(SmbConfig.builder().withTimeout(20, TimeUnit.SECONDS).withSoTimeout(30, TimeUnit.SECONDS).build())
    }
}

internal class SharedSmbFile(
    val file: com.hierynomus.smbj.share.File,
    val length: Long,
    val close: () -> Unit,
)

@UnstableApi
internal class CloudSmbDataSource(private val library: MobileCloudLibrary) : BaseDataSource(true) {
    private var current: SharedSmbFile? = null
    private var uri: Uri? = null
    private var position = 0L
    private var remaining = 0L
    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        val opened = library.smbFile(dataSpec.uri) ?: throw CloudFailure("sourceMissing")
        current = opened
        position = dataSpec.position
        if (position > opened.length) {
            close()
            throw IOException("Audio read position exceeds file size")
        }
        remaining = if (dataSpec.length == C.LENGTH_UNSET.toLong()) opened.length - position
            else minOf(dataSpec.length, opened.length - position)
        uri = dataSpec.uri
        transferStarted(dataSpec)
        return remaining
    }
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        val read = requireNotNull(current).file.read(buffer, position, offset, minOf(length.toLong(), remaining).toInt())
        if (read <= 0) throw EOFException("NAS audio ended before the expected byte count")
        remaining -= read
        position += read
        bytesTransferred(read)
        return read
    }
    override fun getUri(): Uri? = uri
    override fun close() {
        current?.close?.invoke()
        current = null
        if (uri != null) {
            uri = null
            transferEnded()
        }
    }
}

internal class CloudDocumentTree(private val resolver: ContentResolver, private val tree: Uri) {
    fun document(id: String): Uri {
        require(id.length in 1..8192)
        return DocumentsContract.buildDocumentUriUsingTree(tree, id)
    }

    fun browse(folder: String?, cursor: String?): CloudDirectory {
        val parent = folder ?: DocumentsContract.getTreeDocumentId(tree)
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent)
        val rows = ArrayList<CloudEntry>()
        val columns = arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE)
        val listing = resolver.query(children, columns, null, null, null) ?: throw CloudFailure("accessDenied")
        listing.use { result ->
            while (result.moveToNext()) {
                if (rows.size >= 20_000) throw CloudFailure("directoryTooLarge")
                val key = result.getString(0) ?: continue
                val name = result.getString(1) ?: continue
                val mime = result.getString(2)
                val row = if (mime == DocumentsContract.Document.MIME_TYPE_DIR) CloudEntry.folder(key, name)
                    else CloudEntry.sibling(key, name, mime)
                if (row != null) rows += row
            }
        }
        return mountedPage(rows, cursor)
    }
}

private fun mountedPage(rows: List<CloudEntry>, cursor: String?): CloudDirectory {
    if (rows.size > 20_000) throw CloudFailure("directoryTooLarge")
    val offset = cursor?.toIntOrNull() ?: 0
    require(offset >= 0 && (cursor == null || cursor == offset.toString()))
    val visible = rows.filterNot { it.companionFile }
    val page = visible.sortedWith(compareBy({ !it.folder }, { it.name.lowercase() })).drop(offset).take(100)
    return CloudDirectory(page, (offset + page.size).toString().takeIf { page.isNotEmpty() && offset + page.size < visible.size }, rows)
}
