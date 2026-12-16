package app.echo.platform

import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.Closeable
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.io.IOException
import java.math.BigInteger
import java.net.InetAddress
import java.net.InetSocketAddress
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.util.Base64
import java.util.Date
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.GeneralName
import org.bouncycastle.asn1.x509.GeneralNames
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.json.JSONArray
import org.json.JSONObject

/** Protocol v1 LAN room. Each invitation has its own TLS identity and random admission token. */
internal class LanListeningHost(address: String, val name: String, private val roomName: String,
    private val changed: () -> Unit) : Closeable {
    private data class Frame(val opcode: Int, val bytes: ByteArray)
    private data class Member(val id: String, val name: String, val resume: String, var peer: Peer?, var until: Long = 0)
    private val hostId = UUID.randomUUID().toString()
    private val room = UUID.randomUUID().toString()
    private val token = randomToken()
    private val memberLock = Any()
    private val members = mutableMapOf<String, Member>()
    private val sockets = ConcurrentHashMap.newKeySet<SSLSocket>()
    private val permits = Semaphore(12)
    private val workers = Executors.newFixedThreadPool(24)
    private val deadlines = Executors.newSingleThreadScheduledExecutor()
    private var programme = JSONObject().put("programmeState", "stopped").put("streamEpoch", 0).put("title", "")
    private val identity = identity()
    private val listener = (identity.first.serverSocketFactory.createServerSocket() as SSLServerSocket).apply {
        bind(InetSocketAddress(InetAddress.getByName(address), 0), 12)
    }
    val invite: String = "echo-listen:" + encode(JSONObject()
        .put("server", "wss://" + address + ":" + listener.localPort)
        .put("lan", true).put("roomId", room).put("invitation", token)
        .put("lanInvite", JSONObject().put("endpoints", JSONArray().put(address + ":" + listener.localPort))
            .put("certificate", encode(identity.second))).toString().toByteArray(Charsets.UTF_8))
    val count: Int get() = synchronized(memberLock) { 1 + members.values.count { it.peer != null } }

    private val accepting = Thread({
        while (!listener.isClosed) {
            val socket = try { listener.accept() as SSLSocket } catch (_: IOException) { break }
            if (!permits.tryAcquire()) {
                runCatching { socket.close() }
                continue
            }
            sockets.add(socket)
            try {
                workers.execute { serve(socket) }
            } catch (_: java.util.concurrent.RejectedExecutionException) {
                sockets.remove(socket)
                permits.release()
                runCatching { socket.close() }
                break
            }
        }
    }, "echo-listening-accept").apply { isDaemon = true; start() }

    private class Peer(val socket: SSLSocket) {
        private val frames = ArrayBlockingQueue<Frame>(16)
        fun enqueue(frame: Frame) { if (!frames.offer(frame)) runCatching { socket.close() } }
        fun next(): Frame? = frames.poll(3, TimeUnit.SECONDS)
    }

    fun programme(state: String, epoch: Long, title: String, artist: String, album: String) {
        synchronized(memberLock) {
            programme = JSONObject().put("programmeState", state).put("streamEpoch", epoch).put("title", title.take(160))
                .put("track", JSONObject().put("title", title.take(160)).put("artist", artist.take(160)).put("album", album.take(160)))
            broadcastLocked(roomFrame())
        }
    }

    fun audio(packet: ByteArray) = synchronized(memberLock) {
        broadcastLocked(Frame(2, packet))
    }

    override fun close() {
        runCatching { listener.close() }
        for (socket in sockets) runCatching { socket.close() }
        deadlines.shutdownNow()
        workers.shutdownNow()
        synchronized(memberLock) { members.clear() }
    }

    private fun serve(socket: SSLSocket) {
        val peer = Peer(socket)
        var joined: Member? = null
        var left = false
        var deadline: java.util.concurrent.ScheduledFuture<*>? = null
        try {
            deadline = deadlines.schedule({ runCatching { socket.close() } }, 4, TimeUnit.SECONDS)
            socket.tcpNoDelay = true
            socket.soTimeout = 4_000
            socket.startHandshake()
            val input = DataInputStream(BufferedInputStream(socket.inputStream))
            val output = DataOutputStream(BufferedOutputStream(socket.outputStream))
            upgrade(input, output)
            val hello = request(readFrame(input))
            val data = hello.optJSONObject("data") ?: throw IOException("hello")
            if (hello.optString("type") != "hello" || data.optInt("protocol") != 1) throw IOException("protocol")
            val member = admit(data, peer)
            if (member == null) {
                write(output, text(JSONObject().put("id", hello.getString("id")).put("error", "invalid_invitation")))
                return
            }
            joined = member
            write(output, synchronized(memberLock) { roomFrame() })
            val capabilities = JSONObject().put("fixedAudioBitrate", 256_000).put("trackMetadata", true)
                .put("programmeState", true).put("mediaClock", false)
            write(output, reply(hello, JSONObject().put("peerId", member.id).put("resumeToken", member.resume)
                .put("name", "LAN").put("capabilities", capabilities)
                .put("limits", JSONObject().put("maxUsers", 6).put("maxRooms", 1).put("maxRoomUsers", 6))))
            deadline.cancel(false)
            synchronized(memberLock) { broadcastLocked(roomFrame()) }
            changed()
            socket.soTimeout = 15_000
            val sent = workers.submit {
                try {
                    while (!socket.isClosed && !Thread.currentThread().isInterrupted) {
                        val frame = peer.next() ?: continue
                        synchronized(output) { write(output, frame) }
                    }
                } catch (_: Exception) {
                    runCatching { socket.close() }
                }
            }
            try {
                while (!socket.isClosed) {
                    val frame = readFrame(input)
                    when (frame.opcode) {
                        8 -> break
                        9 -> peer.enqueue(Frame(10, frame.bytes))
                        10 -> Unit
                        1 -> {
                            val command = request(frame)
                            when (command.getString("type")) {
                                "rooms" -> peer.enqueue(reply(command, JSONArray()))
                                "leave" -> {
                                    left = true
                                    synchronized(output) { write(output, reply(command, true)) }
                                    break
                                }
                                else -> break
                            }
                        }
                        else -> break
                    }
                }
            } finally { sent.cancel(true) }
        } catch (_: Exception) {
            // The invitation and socket details stay out of logs.
        } finally {
            deadline?.cancel(false)
            sockets.remove(socket)
            runCatching { socket.close() }
            permits.release()
            synchronized(memberLock) {
                joined?.takeIf { it.peer === peer }?.let {
                    if (left) members.remove(it.id)
                    else { it.peer = null; it.until = (System.nanoTime() / 1_000_000L) + 30_000 }
                    broadcastLocked(roomFrame())
                }
            }
            changed()
        }
    }

    private fun admit(data: JSONObject, peer: Peer): Member? = synchronized(memberLock) {
        if (data.optString("roomId") != room) return null
        val now = (System.nanoTime() / 1_000_000L)
        members.values.removeAll { it.peer == null && it.until < now }
        val resume = data.optString("resumeToken")
        if (resume.length == 43) {
            val existing = members.values.firstOrNull { secureEquals(it.resume, resume) && it.peer == null }
            if (existing != null) {
                existing.peer = peer
                return existing
            }
        }
        if (!secureEquals(token, data.optString("invitation")) || members.size >= 5) return null
        val guest = data.optString("name").trim().take(48).ifBlank { "Guest" }
        Member(UUID.randomUUID().toString(), guest, randomToken(), peer).also { members[it.id] = it }
    }

    private fun roomFrame(): Frame {
        val guests = members.values.filter { it.peer != null || it.until >= (System.nanoTime() / 1_000_000L) }
        val output = JSONArray().put(JSONObject().put("id", hostId).put("name", name).put("online", true))
        for (guest in guests) output.put(JSONObject().put("id", guest.id).put("name", guest.name).put("online", guest.peer != null))
        return text(JSONObject().put("type", "room").put("room", JSONObject(programme.toString())
            .put("id", room).put("hostId", hostId).put("name", roomName).put("private", true)
            .put("maxUsers", 6).put("count", output.length()).put("members", output)))
    }

    private fun broadcastLocked(frame: Frame) {
        for (member in members.values) member.peer?.enqueue(frame)
    }

    private companion object {
        private val random = SecureRandom()
        private fun encode(bytes: ByteArray) = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
        private fun randomToken() = encode(ByteArray(32).also(random::nextBytes))
        private fun secureEquals(a: String, b: String): Boolean = b.length == a.length &&
            MessageDigest.isEqual(a.toByteArray(Charsets.US_ASCII), b.toByteArray(Charsets.US_ASCII))

        private fun identity(): Pair<SSLContext, ByteArray> {
            val key = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
            val local = "echo-listening.local"
            val subject = X500Name("CN=" + local)
            val now = System.currentTimeMillis()
            val certificate = JcaX509CertificateConverter().getCertificate(
                JcaX509v3CertificateBuilder(subject, BigInteger(120, random).add(BigInteger.ONE),
                    Date(now - 60_000), Date(now + 24 * 60 * 60_000L), subject, key.public)
                    .addExtension(Extension.subjectAlternativeName, false, GeneralNames(GeneralName(GeneralName.dNSName, local)))
                    .addExtension(Extension.basicConstraints, true, BasicConstraints(false))
                    .build(JcaContentSignerBuilder("SHA256withECDSA").build(key.private)),
            )
            val store = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
                load(null)
                setKeyEntry("room", key.private, CharArray(0), arrayOf(certificate))
            }
            val manager = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(store, CharArray(0)) }
            return SSLContext.getInstance("TLS").apply { init(manager.keyManagers, null, random) } to certificate.encoded
        }

        private fun upgrade(input: DataInputStream, output: DataOutputStream) {
            val limit = 8192
            val buffer = java.io.ByteArrayOutputStream()
            var ending = 0
            while (ending != 0x0d0a0d0a) {
                if (buffer.size() >= limit) throw IOException("upgrade")
                val byte = input.read()
                if (byte < 0) throw EOFException()
                buffer.write(byte)
                ending = (ending shl 8) or byte
            }
            val lines = buffer.toString("US-ASCII").split("\r\n")
            if (lines.firstOrNull() != "GET /v1/socket HTTP/1.1") throw IOException("upgrade")
            val headers = lines.drop(1).mapNotNull { line ->
                val colon = line.indexOf(':')
                if (colon < 1) null else line.substring(0, colon).lowercase() to line.substring(colon + 1).trim()
            }.toMap()
            val key = headers["sec-websocket-key"] ?: throw IOException("upgrade")
            if ("origin" in headers || headers["upgrade"]?.lowercase() != "websocket" ||
                headers["sec-websocket-version"] != "13" || Base64.getDecoder().decode(key).size != 16) throw IOException("upgrade")
            val accept = Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-1")
                .digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").toByteArray(Charsets.US_ASCII)))
            output.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
                "Sec-WebSocket-Accept: " + accept + "\r\n\r\n").toByteArray(Charsets.US_ASCII))
            output.flush()
        }

        private fun readFrame(input: DataInputStream): Frame {
            val flags = input.readUnsignedByte()
            val length = input.readUnsignedByte()
            if (flags and 0xf0 != 0x80 || length and 0x80 == 0) throw IOException("frame")
            val size = when (val announced = length and 0x7f) {
                126 -> input.readUnsignedShort()
                127 -> throw IOException("frame")
                else -> announced
            }
            val opcode = flags and 0x0f
            if (size > 4096 || opcode in 8..15 && size > 125) throw IOException("frame")
            val key = ByteArray(4).also(input::readFully)
            val payload = ByteArray(size).also(input::readFully)
            for (i in payload.indices) payload[i] = (payload[i].toInt() xor key[i % 4].toInt()).toByte()
            return Frame(opcode, payload)
        }

        private fun write(output: DataOutputStream, frame: Frame) {
            output.writeByte(0x80 or frame.opcode)
            if (frame.bytes.size < 126) output.writeByte(frame.bytes.size)
            else { output.writeByte(126); output.writeShort(frame.bytes.size) }
            output.write(frame.bytes)
            output.flush()
        }

        private fun request(frame: Frame): JSONObject {
            if (frame.opcode != 1) throw IOException("request")
            val value = JSONObject(frame.bytes.toString(Charsets.UTF_8))
            if (!value.optString("id").matches(Regex("[0-9]{1,20}"))) throw IOException("request")
            return value
        }
        private fun text(value: JSONObject) = Frame(1, value.toString().toByteArray(Charsets.UTF_8))
        private fun reply(request: JSONObject, value: Any) = text(JSONObject().put("id", request.getString("id")).put("result", value))
    }
}
