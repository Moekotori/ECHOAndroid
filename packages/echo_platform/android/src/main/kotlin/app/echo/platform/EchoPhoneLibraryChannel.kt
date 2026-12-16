package app.echo.platform

import android.content.Context
import app.echo.android.EchoPhoneArtworkOpener
import app.echo.android.connect.EchoLinkCastPolicy
import app.echo.android.connect.EchoLinkCastServer
import app.echo.android.connect.EchoLinkLanAddresses
import app.echo.android.connect.EchoPhoneLibraryRoutes
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicReference

internal class EchoPhoneLibraryChannel(
    private val context: Context,
    private val library: LocalLibrary,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
) {
    private val channel = MethodChannel(messenger, "app.echo.platform/link/phone-library")
    private val revoked = EventChannel(messenger, "app.echo.platform/link/phone-library/revoked")
    private var revokeEvents: EventChannel.EventSink? = null
    private val servers = mutableMapOf<String, Publication>()
    private var pending = 0
    private var closed = false

    init {
        revoked.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) { revokeEvents = events }
            override fun onCancel(arguments: Any?) { revokeEvents = null }
        })
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("start", "renew", "tracks", "stop")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            scope.launch {
                try {
                    check(!closed)
                    val value = if (call.method == "start") {
                        start(
                            requireNotNull(call.argument<String>("peerHost")),
                            requireNotNull(call.argument<Int>("peerPort")),
                            call.argument<Int>("listenPort") ?: 0,
                        )
                    } else {
                        val id = requireNotNull(call.argument<String>("sessionId"))
                        val owned = servers[id]
                        when (call.method) {
                            "stop" -> { stop(id); null }
                            "renew" -> { renew(requireOwned(owned)); null }
                            else -> {
                                val ids = requireNotNull(call.argument<List<String>>("trackIds"))
                                require(ids.size in 1..EchoLinkCastPolicy.MaxQueueSize &&
                                    ids.all { it.isNotBlank() && it.toByteArray().size <= 1024 })
                                val current = requireOwned(owned)
                                withContext(Dispatchers.IO) { current.catalog.describe(ids) }
                                    .also { requireOwned(servers[id]) }
                            }
                        }
                    }
                    result.success(value)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: LibraryFailure) {
                    result.error(error.code, error.message, null)
                } catch (_: IllegalArgumentException) {
                    result.error("invalidPhoneShare", "Invalid Echo Link phone share request", null)
                } catch (_: Exception) {
                    result.error("phoneShareUnavailable", "Echo Link phone share is unavailable", null)
                }
            }
        }
    }

    private suspend fun start(host: String, port: Int, listenPort: Int): Map<String, Any> {
        require(host.isNotBlank() && host.length <= 253 && port in 1..65535)
        require(listenPort == 0 || listenPort in 1024..65535)
        if (servers.size + pending >= MAX_PUBLICATIONS) {
            throw LibraryFailure("phoneShareCapacity", "Too many active phone library shares")
        }

        pending++
        val id = EchoLinkCastPolicy.newToken()
        val token = EchoLinkCastPolicy.newToken()
        var server: EchoLinkCastServer? = null
        try {
            val published = withContext(Dispatchers.IO) {
                val address = EchoLinkLanAddresses.ipv4ForPeer(host, port)
                    ?: throw LibraryFailure("phoneShareIpv4", "The PC route has no usable phone IPv4 address")
                val catalog = PhoneSharedCatalog(context, library)
                val routes = AtomicReference<EchoPhoneLibraryRoutes>()
                val artwork = EchoPhoneArtworkOpener(context)
                val listener = EchoLinkCastServer(
                    openBody = catalog.media,
                    bindHost = address,
                    bindPort = listenPort,
                    authenticatePeer = { path, headers ->
                        !headers.containsKey("cookie") && headers.keys.none { it.startsWith("sec-fetch-") } &&
                            routes.get()?.authenticatesPeer(path, headers) == true
                    },
                    metadata = { path, headers ->
                        routes.get()?.metadata(path, headers)?.let {
                            if (path.substringBefore('?').endsWith("/lyrics")) withGpuiTimedLyrics(it) else it
                        }
                    },
                    resolvePublication = { path -> routes.get()?.publication(path) },
                    openArtwork = artwork::open,
                    maxConnections = EchoLinkCastPolicy.PhoneLibraryMaxConnections,
                )
                server = listener
                val origin = EchoLinkCastPolicy.advertisedBaseUrl(address, listener.start())
                routes.set(catalog.routes(token, origin))
                Publication(id, origin, listener, catalog)
            }
            check(!closed)
            servers[id] = published
            try {
                EchoPhoneSharingService.retain(context, id) { revoke(id) }
                check(!closed && servers[id] === published)
            } catch (error: Exception) {
                stop(id)
                throw error
            }
            renew(published)
            return mapOf("sessionId" to id, "baseUrl" to published.origin, "token" to token)
        } finally {
            pending--
            // Dispatchers.IO can finish opening the socket after engine detachment.
            if (id !in servers) server?.stop()
        }
    }

    private fun requireOwned(value: Publication?) =
        value ?: throw LibraryFailure("phoneShareExpired", "Echo Link phone share has expired")

    private fun renew(owned: Publication) {
        owned.expiry?.cancel()
        owned.expiry = scope.launch {
            delay(LEASE_MS)
            revoke(owned.id)
        }
    }

    private fun revoke(id: String) {
        if (id !in servers) return
        stop(id)
        revokeEvents?.success(id)
    }

    private fun stop(id: String) {
        val owned = servers.remove(id) ?: return
        owned.expiry?.cancel()
        owned.server.stop()
        EchoPhoneSharingService.release(context, id)
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        revoked.setStreamHandler(null)
        revokeEvents = null
        servers.keys.toList().forEach(::stop)
    }

    private class Publication(
        val id: String,
        val origin: String,
        val server: EchoLinkCastServer,
        val catalog: PhoneSharedCatalog,
        var expiry: Job? = null,
    )

    private companion object {
        const val MAX_PUBLICATIONS = 4
        const val LEASE_MS = 180_000L
    }
}
