package app.echo.android.connect

import app.echo.android.model.connect.EchoRemoteAudioFormat
import app.echo.android.model.connect.EchoRemoteStreamItem
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.InputStream
import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

fun interface EchoLinkCastBodyFactory {
    fun open(uri: String, startByte: Long): EchoLinkCastBody?
}

data class EchoLinkCastBody(
    val stream: InputStream,
    val totalLength: Long?,
    val mimeType: String,
) : Closeable {
    override fun close() {
        runCatching { stream.close() }
    }
}

data class EchoLinkCastPublication(
    val token: String,
    val trackId: String,
    val uri: String,
    val mimeType: String? = null,
    val title: String,
    val artist: String,
    val album: String? = null,
    val artworkUrl: String? = null,
    val artworkToken: String? = null,
    val durationMs: Long = 0L,
    val format: EchoRemoteAudioFormat? = null,
    val peerHost: String? = null,
    val sourceRange: app.echo.android.model.connect.EchoRemoteSourceRange? = null,
)

data class EchoLinkHttpReply(val status: Int = 200, val body: String)

class EchoLinkCastPreparedQueue internal constructor(
    val items: List<EchoRemoteStreamItem>,
    internal val tokens: Set<String>,
    val usesRegisteredPhoneStream: Boolean = false,
)

class EchoLinkCastServer(
    private val openBody: EchoLinkCastBodyFactory,
    private val allowedPeerHost: () -> String? = { null },
    private val bindHost: String = "0.0.0.0",
    private val bindPort: Int = 0,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    private val metadata: ((String, Map<String, String>) -> EchoLinkHttpReply?)? = null,
    private val resolvePublication: ((String) -> Pair<EchoLinkCastPublication, Boolean>?)? = null,
    private val openArtwork: ((EchoLinkCastPublication, Long) -> EchoLinkCastBody?)? = null,
    private val maxConnections: Int = EchoLinkCastPolicy.MaxConnections,
    private val authenticatePeer: ((String, Map<String, String>) -> Boolean)? = null,
    private val allowSharedPublication: () -> Boolean = { true },
) {
    private val publications = ConcurrentHashMap<String, EchoLinkCastPublication>()
    private var preparedQueue: EchoLinkCastPreparedQueue? = null
    val hasPublications: Boolean get() = publications.isNotEmpty()
    private val running = AtomicBoolean(false)
    private val port = AtomicInteger(0)
    private val serverSocket = AtomicReference<ServerSocket?>(null)
    private val acceptThread = AtomicReference<Thread?>(null)
    private val workers = AtomicReference(newWorkers())
    private val stallWatchdog = AtomicReference<ScheduledExecutorService?>()
    private val connections = Semaphore(maxConnections)
    private val lastActivityMs = AtomicLong(0L)
    private val lastCastActivityMs = AtomicLong(0L)
    @Volatile private var phoneLibraryToken: String? = null
    private val activeClients = ConcurrentHashMap.newKeySet<Socket>()

    val isRunning: Boolean
        get() = running.get()

    val localPort: Int
        get() = port.get()

    @Synchronized
    fun start(): Int {
        if (running.get()) return port.get()
        val socket = ServerSocket()
        socket.reuseAddress = true
        socket.soTimeout = 0
        try { socket.bind(InetSocketAddress(bindHost, bindPort)) }
        catch (error: IOException) { socket.close(); throw error }
        serverSocket.set(socket)
        port.set(socket.localPort)
        lastActivityMs.set(nowMs())
        running.set(true)
        workers.set(newWorkers())
        stallWatchdog.set(newStallWatchdog())
        val thread = Thread({ acceptLoop(socket) }, "echo-link-cast-accept")
        thread.isDaemon = true
        acceptThread.set(thread)
        thread.start()
        return socket.localPort
    }

    @Synchronized
    fun stop() {
        running.set(false)
        publications.clear()
        preparedQueue = null
        activeClients.forEach { runCatching { it.close() } }
        activeClients.clear()
        runCatching { serverSocket.getAndSet(null)?.close() }
        acceptThread.getAndSet(null)?.interrupt()
        val abandoned = workers.getAndSet(newWorkers()).shutdownNow()
        // Cancelled queued tasks never reach their finally block to return the permit.
        repeat(abandoned.size) { connections.release() }
        stallWatchdog.getAndSet(null)?.shutdownNow()
        port.set(0)
        lastActivityMs.set(0L)
        lastCastActivityMs.set(0L)
        phoneLibraryToken = null
    }

    fun isIdle(nowMs: Long, timeoutMs: Long = EchoLinkCastPolicy.IdleTimeoutMs): Boolean {
        if (!running.get()) return false
        val last = lastActivityMs.get()
        return last > 0L && nowMs - last >= timeoutMs
    }

    fun isCastIdle(nowMs: Long): Boolean {
        val last = lastCastActivityMs.get()
        return hasPublications && last > 0L && nowMs - last >= EchoLinkCastPolicy.IdleTimeoutMs
    }

    @Synchronized
    fun prepare(
        items: List<EchoLinkCastPublication>,
        host: String,
        boundPort: Int,
        registeredPhoneToken: String? = null,
    ): EchoLinkCastPreparedQueue {
        check(preparedQueue == null) { "A cast queue is already being prepared" }
        require(registeredPhoneToken == null || EchoLinkCastPolicy.isCastToken(registeredPhoneToken))
        check(publications.isEmpty() || phoneLibraryToken == registeredPhoneToken)
        phoneLibraryToken = registeredPhoneToken
        val next = LinkedHashMap<String, EchoLinkCastPublication>()
        items.forEach { item ->
            if (EchoLinkCastPolicy.isCastToken(item.token)) next[item.token] = item
        }
        require(next.isNotEmpty() && next.keys.none { publications.containsKey(it) }) { "Cast tokens must be new" }
        val baseUrl = EchoLinkCastPolicy.advertisedBaseUrl(host, boundPort)
        val streams = next.values.map { item ->
            EchoRemoteStreamItem(
                id = if (registeredPhoneToken == null) item.trackId else item.token,
                streamUrl = if (registeredPhoneToken == null) EchoLinkCastPolicy.streamUrl(host, boundPort, item.token)
                    else "$baseUrl/echo-link/phone-stream/$registeredPhoneToken/${item.token}",
                title = item.title,
                artist = item.artist,
                album = item.album,
                artworkUrl = if (registeredPhoneToken == null) publishedArtworkUrl(item, host, boundPort)
                    else item.artworkToken?.let { "$baseUrl/echo-link/phone-art/$registeredPhoneToken/$it" },
                durationMs = item.durationMs,
                audio = item.format,
                sourceRange = item.sourceRange,
            )
        }
        publications.putAll(next)
        lastCastActivityMs.set(nowMs())
        return EchoLinkCastPreparedQueue(streams, next.keys.toSet(), registeredPhoneToken != null).also { preparedQueue = it }
    }

    @Synchronized
    fun commit(prepared: EchoLinkCastPreparedQueue): Boolean {
        if (preparedQueue !== prepared) return false
        publications.keys.retainAll(prepared.tokens)
        preparedQueue = null
        return true
    }

    @Synchronized
    fun rollback(prepared: EchoLinkCastPreparedQueue) {
        if (preparedQueue !== prepared) return
        publications.keys.removeAll(prepared.tokens)
        preparedQueue = null
    }

    @Synchronized
    fun publish(items: List<EchoLinkCastPublication>, host: String, boundPort: Int): List<EchoRemoteStreamItem> {
        val prepared = prepare(items, host, boundPort)
        check(commit(prepared))
        return prepared.items
    }

    @Synchronized
    fun clear() {
        publications.clear()
        preparedQueue = null
    }

    private fun acceptLoop(socket: ServerSocket) {
        while (running.get() && !socket.isClosed) {
            val client = try {
                socket.accept()
            } catch (_: SocketException) {
                break
            } catch (_: Throwable) {
                if (!running.get()) break else continue
            }
            val acquired = connections.tryAcquire()
            if (!acquired) {
                runCatching {
                    client.soTimeout = 2_000
                    reply(client.getOutputStream(), 503, "Service Unavailable", 0)
                    client.close()
                }
                continue
            }
            val pool = workers.get()
            activeClients.add(client)
            if (!running.get()) {
                activeClients.remove(client)
                runCatching { client.close() }
                connections.release()
                break
            }
            try {
                pool.execute {
                    try {
                        handle(client)
                    } catch (_: IOException) {
                        // Peer disconnects and stop() closing a live socket are normal lifecycle events.
                    } finally {
                        activeClients.remove(client)
                        runCatching { client.close() }
                        connections.release()
                    }
                }
            } catch (_: Throwable) {
                activeClients.remove(client)
                connections.release()
                runCatching { client.close() }
            }
        }
    }

    private fun handle(client: Socket) {
        runCatching { client.sendBufferSize = EchoLinkCastPolicy.SendBufferBytes }
        client.tcpNoDelay = true
        client.soTimeout = 15_000
        val input = BufferedInputStream(client.getInputStream())
        val output = BufferedOutputStream(client.getOutputStream(), EchoLinkCastPolicy.CopyBufferBytes)
        val request = readRequest(input) ?: run {
            reply(output, 400, "Bad Request", 0)
            return
        }
        // Candidate and committed queues can temporarily belong to different devices.
        val registered = locatePublication(request.path)
        val peerHost = registered?.first?.peerHost ?: allowedPeerHost()
        val peerAllowed = authenticatePeer?.invoke(request.path, request.headers)
            ?: EchoLinkCastPolicy.peerMatches(peerHost, client.inetAddress?.hostAddress)
        if (!peerAllowed) {
            reply(output, 403, "Forbidden", 0)
            return
        }
        val method = request.method
        if (method != "GET" && method != "HEAD") {
            reply(output, 405, "Method Not Allowed", 0)
            return
        }
        metadata?.invoke(request.path, request.headers)?.let { response ->
            val bytes = response.body.toByteArray(Charsets.UTF_8)
            writeStatus(output, response.status, if (response.status == 200) "OK" else "Request Failed",
                "application/json; charset=utf-8", bytes.size.toLong(), "Cache-Control: no-store\r\n")
            if (method != "HEAD") output.write(bytes)
            output.flush()
            lastActivityMs.set(nowMs())
            return
        }
        val located = registered ?: resolvePublication?.takeIf { allowSharedPublication() }?.invoke(request.path)
        if (located == null) {
            reply(output, 404, "Not Found", 0)
            return
        }
        val (publication, artwork) = located
        if (registered != null) lastCastActivityMs.set(nowMs())
        if (artwork) {
            lastActivityMs.set(nowMs())
            serveArtwork(client, output, method, publication, rangeHeader = request.headers["range"], cast = registered != null)
            return
        }
        lastActivityMs.set(nowMs())
        val range = EchoLinkCastPolicy.parseRange(request.headers["range"], null)
        if (request.headers["range"] != null && range == null) {
            reply(output, 416, "Range Not Satisfiable", 0)
            return
        }
        val start = range?.first ?: 0L
        val body = openBody.open(publication.uri, start) ?: run {
            reply(
                output,
                if (range != null) 416 else 404,
                if (range != null) "Range Not Satisfiable" else "Not Found",
                0,
            )
            return
        }
        body.use { opened ->
            val totalLength = opened.totalLength
            if (totalLength != null && start >= totalLength) {
                reply(output, 416, "Range Not Satisfiable", 0, extraHeaders = rangeUnsatisfiable(totalLength))
                return
            }
            val source = if (start == 0L) {
                BufferedInputStream(opened.stream, EchoLinkCastPolicy.HeaderSniffBytes)
            } else {
                opened.stream
            }
            val sniffed = if (start == 0L && source is BufferedInputStream) {
                source.mark(EchoLinkCastPolicy.HeaderSniffBytes)
                val header = ByteArray(EchoLinkCastPolicy.HeaderSniffBytes)
                val read = source.read(header)
                source.reset()
                if (read > 0) EchoLinkCastFormat.sniff(header.copyOf(read)) else null
            } else {
                null
            }
            val format = EchoLinkCastFormat.merge(publication.format, sniffed)
            if (format != null && format != publication.format && publications.containsKey(publication.token)) {
                publications[publication.token] = publication.copy(format = format)
            }
            val end = rangeEnd(range, totalLength)
            val mime = EchoLinkCastPolicy.mimeTypeForUri(
                publication.uri,
                format?.mimeType ?: publication.mimeType ?: opened.mimeType,
            )
            val contentLength = when {
                end != null -> (end - start + 1L).coerceAtLeast(0L)
                totalLength != null -> (totalLength - start).coerceAtLeast(0L)
                else -> null
            }
            val extra = buildString {
                append("Accept-Ranges: bytes\r\n")
                if (range != null && end != null) {
                    val total = totalLength?.toString() ?: "*"
                    append("Content-Range: bytes $start-$end/$total\r\n")
                }
                EchoLinkCastFormat.httpHeaders(format).forEach { (name, value) ->
                    append("$name: $value\r\n")
                }
            }
            val status = if (range != null) 206 else 200
            val reason = if (range != null) "Partial Content" else "OK"
            writeStatus(output, status, reason, mime, contentLength, extra)
            if (method == "HEAD") {
                output.flush()
                return
            }
            client.soTimeout = 0
            copyBody(client, source, output, contentLength, registered != null)
            output.flush()
        }
    }

    private fun locatePublication(path: String): Pair<EchoLinkCastPublication, Boolean>? {
        val normalized = path.substringBefore('?')
        val phoneToken = phoneLibraryToken
        val artPrefix = if (phoneToken == null) EchoLinkCastPolicy.ArtworkPathPrefix else "/echo-link/phone-art/$phoneToken/"
        val streamPrefix = if (phoneToken == null) EchoLinkCastPolicy.PathPrefix else "/echo-link/phone-stream/$phoneToken/"
        val artworkToken = tokenAfterPrefix(normalized, artPrefix)
        if (artworkToken != null) {
            val publication = publications.values.firstOrNull { it.artworkToken == artworkToken }
            return publication?.let { it to true }
        }
        val token = tokenAfterPrefix(normalized, streamPrefix) ?: return null
        val publication = publications[token] ?: return null
        return publication to false
    }

    private fun tokenAfterPrefix(path: String, prefix: String): String? {
        if (!path.startsWith(prefix)) return null
        return path.removePrefix(prefix).trim('/').takeIf(EchoLinkCastPolicy::isCastToken)
    }

    private fun publishedArtworkUrl(item: EchoLinkCastPublication, host: String, port: Int): String? {
        val raw = item.artworkUrl?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        if (EchoLinkCastPolicy.isRemoteHttpUri(raw)) return raw
        val token = item.artworkToken?.takeIf(EchoLinkCastPolicy::isCastToken) ?: return null
        return EchoLinkCastPolicy.artworkUrl(host, port, token)
    }

    private fun serveArtwork(
        client: Socket,
        output: OutputStream,
        method: String,
        publication: EchoLinkCastPublication,
        rangeHeader: String?,
        cast: Boolean,
    ) {
        val uri = publication.artworkUrl?.trim()?.takeIf { it.isNotEmpty() } ?: run {
            reply(output, 404, "Not Found", 0)
            return
        }
        val range = EchoLinkCastPolicy.parseRange(rangeHeader, null)
        if (rangeHeader != null && range == null) {
            reply(output, 416, "Range Not Satisfiable", 0)
            return
        }
        val start = range?.first ?: 0L
        val body = (if (openArtwork != null) openArtwork.invoke(publication, start) else openBody.open(uri, start)) ?: run {
            reply(output, 404, "Not Found", 0)
            return
        }
        body.use { opened ->
            val totalLength = opened.totalLength
            if (totalLength != null && start >= totalLength) {
                reply(output, 416, "Range Not Satisfiable", 0, extraHeaders = rangeUnsatisfiable(totalLength))
                return
            }
            val end = rangeEnd(range, totalLength)
            val mime = opened.mimeType.takeIf { it in setOf("image/jpeg", "image/png", "image/webp", "image/gif") }
                ?: EchoLinkCastPolicy.imageMimeType(uri)
            val contentLength = when {
                end != null -> (end - start + 1L).coerceAtLeast(0L)
                totalLength != null -> (totalLength - start).coerceAtLeast(0L)
                else -> null
            }
            val extra = buildString {
                append("Accept-Ranges: bytes\r\n")
                if (range != null && end != null) {
                    val total = totalLength?.toString() ?: "*"
                    append("Content-Range: bytes $start-$end/$total\r\n")
                }
            }
            writeStatus(
                output,
                if (range != null) 206 else 200,
                if (range != null) "Partial Content" else "OK",
                mime,
                contentLength,
                extra,
            )
            if (method == "HEAD") {
                output.flush()
                return
            }
            client.soTimeout = 0
            copyBody(client, opened.stream, output, contentLength, cast)
            output.flush()
        }
    }

    private fun readRequest(input: InputStream): CastHttpRequest? {
        val headerBytes = ByteArrayOutputStream(512)
        var blank = 0
        while (headerBytes.size() < MaxHeaderBytes) {
            val next = input.read()
            if (next < 0) return null
            headerBytes.write(next)
            when (next) {
                '\n'.code -> {
                    blank += 1
                    if (blank >= 2) break
                }
                '\r'.code -> Unit
                else -> blank = 0
            }
        }
        if (blank != 2) return null
        val text = headerBytes.toString(Charsets.US_ASCII.name())
        val lines = text.split("\r\n", "\n").filter { it.isNotEmpty() }
        val requestLine = lines.firstOrNull() ?: return null
        val parts = requestLine.split(' ')
        if (parts.size < 2) return null
        val headers = mutableMapOf<String, String>()
        lines.drop(1).forEach { line ->
            val index = line.indexOf(':')
            if (index <= 0) return@forEach
            headers[line.substring(0, index).trim().lowercase()] = line.substring(index + 1).trim()
        }
        return CastHttpRequest(method = parts[0].uppercase(), path = parts[1], headers = headers)
    }

    private fun reply(
        output: OutputStream,
        status: Int,
        reason: String,
        contentLength: Long,
        extraHeaders: String = "",
    ) {
        writeStatus(output, status, reason, "text/plain; charset=utf-8", contentLength, extraHeaders)
        output.flush()
    }

    private fun writeStatus(
        output: OutputStream,
        status: Int,
        reason: String,
        contentType: String,
        contentLength: Long?,
        extraHeaders: String,
    ) {
        val header = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: $contentType\r\n")
            if (contentLength != null) append("Content-Length: $contentLength\r\n")
            append("Connection: close\r\n")
            append(extraHeaders)
            append("\r\n")
        }
        output.write(header.toByteArray(Charsets.US_ASCII))
    }

    private fun copyBody(client: Socket, input: InputStream, output: OutputStream, limit: Long?, cast: Boolean) {
        val progressMs = AtomicLong(nowMs())
        val watchdog = stallWatchdog.get()
        val check = watchdog?.scheduleWithFixedDelay({
            if (nowMs() - progressMs.get() >= EchoLinkCastPolicy.WriteStallTimeoutMs) {
                // Closing the socket unblocks the stalled write so the worker and its
                // connection permit are freed instead of wedging all MaxConnections slots.
                runCatching { client.close() }
            }
        }, EchoLinkCastPolicy.WriteStallTimeoutMs, EchoLinkCastPolicy.WriteStallTimeoutMs, TimeUnit.MILLISECONDS)
        val buffer = ByteArray(EchoLinkCastPolicy.CopyBufferBytes)
        var remaining = limit
        try {
            while (remaining == null || remaining > 0L) {
                val allowed = when (remaining) {
                    null -> buffer.size
                    else -> minOf(buffer.size.toLong(), remaining).toInt()
                }
                val read = input.read(buffer, 0, allowed)
                if (read <= 0) break
                if (!cast && !allowSharedPublication()) throw IOException("Phone library sharing ended")
                output.write(buffer, 0, read)
                val now = nowMs()
                progressMs.set(now)
                lastActivityMs.set(now)
                if (cast) lastCastActivityMs.set(now)
                if (remaining != null) remaining -= read
            }
        } finally {
            check?.cancel(false)
        }
    }

    private fun rangeUnsatisfiable(totalLength: Long?): String =
        if (totalLength != null) "Content-Range: bytes */$totalLength\r\n" else ""

    private fun rangeEnd(range: Pair<Long, Long?>?, totalLength: Long?): Long? =
        if (totalLength != null) minOf(range?.second ?: Long.MAX_VALUE, totalLength - 1L)
        else range?.second

    private fun newWorkers() = Executors.newFixedThreadPool(maxConnections) { runnable ->
        Thread(runnable, "echo-link-cast-io").apply { isDaemon = true }
    }

    private fun newStallWatchdog() = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "echo-link-cast-stall").apply { isDaemon = true }
    }

    private data class CastHttpRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
    )

    private companion object {
        const val MaxHeaderBytes = 8 * 1024
    }
}
