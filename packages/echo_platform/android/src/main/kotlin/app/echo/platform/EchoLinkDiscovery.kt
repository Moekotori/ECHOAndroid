package app.echo.platform

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.net.Inet4Address

@Suppress("DEPRECATION")
internal class EchoLinkDiscovery(context: Context, messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val manager = context.getSystemService(NsdManager::class.java)
    private val multicast = context.getSystemService(WifiManager::class.java)
        ?.createMulticastLock("echo-link-mdns")?.apply { setReferenceCounted(false) }
    private val handler = Handler(Looper.getMainLooper())
    private val channel = EventChannel(messenger, "app.echo.platform/link/discovery")
    private val pending = LinkedHashMap<String, NsdServiceInfo>()
    private val resolved = LinkedHashMap<String, Map<String, Any>>()
    private val attempts = HashMap<String, Int>()
    private var discovery: NsdManager.DiscoveryListener? = null
    private var sink: EventChannel.EventSink? = null
    private var resolving: NsdServiceInfo? = null
    private var present = false

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        sink = events
        events.success(emptyList<Any>())
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) = Unit
            override fun onDiscoveryStopped(serviceType: String) = Unit
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                handler.post { if (discovery === this) fail(errorCode) }
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit

            override fun onServiceFound(info: NsdServiceInfo) {
                handler.post {
                    if (discovery !== this) return@post
                    val name = info.serviceName
                    if (resolving?.serviceName == name && present) return@post
                    if (pending.size < DEVICE_LIMIT) pending[name] = info
                    resolveNext(this)
                }
            }

            override fun onServiceLost(info: NsdServiceInfo) {
                handler.post {
                    if (discovery !== this) return@post
                    val name = info.serviceName
                    pending.remove(name)
                    attempts.remove(name)
                    if (resolving?.serviceName == name) present = false
                    if (resolved.remove(name) != null) publish()
                }
            }
        }
        discovery = listener
        runCatching { multicast?.acquire() }
        try {
            requireNotNull(manager).discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: RuntimeException) {
            fail(null)
        }
    }

    private fun resolveNext(owner: NsdManager.DiscoveryListener) {
        if (discovery !== owner || resolving != null) return
        val info = pending.entries.firstOrNull()?.value ?: return
        val name = info.serviceName
        pending.remove(name)
        resolving = info
        present = true

        val finish = finish@{ result: NsdServiceInfo? ->
            if (discovery !== owner || resolving !== info) return@finish
            if (present && result != null) {
                attempts.remove(name)
                record(name, result)
            } else if (present) {
                // 部分机型（如 MIUI/HyperOS）首次解析常失败或不回调；系统不会再报同一服务，
                // 放弃就再也列不出这台电脑。与旧 Android 客户端一致，最多试三次。
                val tried = (attempts[name] ?: 0) + 1
                if (tried < RESOLVE_ATTEMPTS && pending.size < DEVICE_LIMIT) {
                    attempts[name] = tried
                    pending[name] = info
                } else {
                    attempts.remove(name)
                }
            }
            resolving = null
            resolveNext(owner)
        }
        val deadline = Runnable { finish(null) }
        handler.postDelayed(deadline, RESOLVE_TIMEOUT_MS)
        try {
            requireNotNull(manager).resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {
                    handler.post {
                        handler.removeCallbacks(deadline)
                        finish(null)
                    }
                }
                override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                    handler.post {
                        handler.removeCallbacks(deadline)
                        finish(serviceInfo)
                    }
                }
            })
        } catch (_: RuntimeException) {
            handler.removeCallbacks(deadline)
            finish(null)
        }
    }

    private fun record(name: String, info: NsdServiceInfo) {
        val hosts = if (Build.VERSION.SDK_INT >= 34) info.hostAddresses else listOfNotNull(info.host)
        val host = hosts.firstOrNull { it is Inet4Address } ?: hosts.firstOrNull() ?: return
        val address = host.hostAddress ?: return
        if (info.port !in 1..65535 || resolved.size >= DEVICE_LIMIT && name !in resolved) return
        val txt = info.attributes.mapNotNull { (key, value) ->
            value?.toString(Charsets.UTF_8)?.trim()?.takeIf(String::isNotEmpty)?.let { key to it }
        }.toMap()
        resolved[name] = mapOf("serviceName" to name, "host" to address, "port" to info.port, "txt" to txt)
        publish()
    }

    private fun publish() {
        val unique = resolved.values.toList().asReversed().distinctBy {
            val txt = it["txt"] as Map<*, *>
            txt["deviceId"] ?: (it["host"] to it["port"])
        }
        sink?.success(unique.asReversed())
    }

    private fun fail(code: Int?) {
        sink?.error("linkDiscovery", "Echo Link LAN discovery is unavailable", code)
        stop()
    }

    override fun onCancel(arguments: Any?) = stop()

    private fun stop() {
        val listener = discovery
        discovery = null
        sink = null
        resolving = null
        pending.clear()
        attempts.clear()
        resolved.clear()
        handler.removeCallbacksAndMessages(null)
        if (listener != null) runCatching { manager?.stopServiceDiscovery(listener) }
        runCatching { if (multicast?.isHeld == true) multicast.release() }
    }

    fun close() {
        stop()
        channel.setStreamHandler(null)
    }

    private companion object {
        const val SERVICE = "_echo-link._tcp."
        const val DEVICE_LIMIT = 64
        const val RESOLVE_ATTEMPTS = 3
        const val RESOLVE_TIMEOUT_MS = 10_000L
    }
}
