package app.echo.platform

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

/** Process-local keepalive for the explicitly enabled LAN listeners. */
class EchoPhoneSharingService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var serviceEpoch = -1L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            revokeAll()
            stopSelf()
            return START_NOT_STICKY
        }
        serviceEpoch = intent?.getLongExtra(EXTRA_EPOCH, -1L) ?: -1L
        try {
            val notification = notification()
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            if (owners.isEmpty()) {
                stopSelf(startId)
            } else if (serviceEpoch == epoch) {
                holdLocks()
                ready?.complete(Unit)
            }
        } catch (error: Exception) {
            if (serviceEpoch == epoch) {
                ready?.completeExceptionally(error)
                revokeAll()
            }
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (serviceEpoch == epoch) revokeAll()
        runCatching { wakeLock?.let { if (it.isHeld) it.release() } }
        runCatching { wifiLock?.let { if (it.isHeld) it.release() } }
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun holdLocks() {
        if (wakeLock?.isHeld != true) {
            val power = getSystemService(PowerManager::class.java)
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ECHO:PhoneSharing").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        if (Build.VERSION.SDK_INT < 34 && wifiLock?.isHeld != true) {
            wifiLock = applicationContext.getSystemService(WifiManager::class.java)
                ?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "ECHO:PhoneSharing")?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
    }

    private fun notification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val title = getString(R.string.echo_link_sharing_title)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_LOW))
        val stop = PendingIntent.getService(this, 0, Intent(this, javaClass).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Builder(this, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle(title)
            .setContentText(getString(R.string.echo_link_sharing_text))
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, getString(R.string.echo_link_sharing_stop), stop).build())
            .build()
    }

    internal companion object {
        private const val CHANNEL = "echo_link_phone_sharing"
        private const val NOTIFICATION_ID = 0xEC02
        private const val STOP = "app.echo.platform.STOP_PHONE_SHARING"
        private const val EXTRA_EPOCH = "epoch"
        // Service callbacks and plugin ownership are both confined to Android's main thread.
        private val owners = linkedMapOf<String, () -> Unit>()
        private var ready: CompletableDeferred<Unit>? = null
        private var epoch = 0L

        suspend fun retain(context: Context, id: String, revoke: () -> Unit) {
            check(id !in owners)
            owners[id] = revoke
            try {
                val foreground = ready ?: CompletableDeferred<Unit>().also {
                    ready = it
                    context.startForegroundService(
                        Intent(context, EchoPhoneSharingService::class.java).putExtra(EXTRA_EPOCH, ++epoch),
                    )
                }
                check(withTimeoutOrNull(5_000) { foreground.await(); true } == true)
            } catch (error: Exception) {
                release(context, id)
                throw error
            }
        }

        fun release(context: Context, id: String) {
            if (owners.remove(id) != null && owners.isEmpty()) {
                val foreground = ready
                ready = null
                if (foreground?.isCompleted == true) {
                    context.stopService(Intent(context, EchoPhoneSharingService::class.java))
                } else {
                    // Let a queued start satisfy Android's promotion deadline and stop itself.
                    foreground?.completeExceptionally(IllegalStateException("Phone sharing stopped"))
                }
            }
        }

        private fun revokeAll() {
            val callbacks = owners.values.toList()
            owners.clear()
            ready?.completeExceptionally(IllegalStateException("Phone sharing stopped"))
            ready = null
            callbacks.forEach { it() }
        }
    }
}
