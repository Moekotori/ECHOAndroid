package app.echo.platform

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal class NavidromeFavoriteDownloads(private val context: Context) {
    private val preferences = context.getSharedPreferences("navidrome-offline-policy", Context.MODE_PRIVATE)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private val network = context.getSystemService(ConnectivityManager::class.java)

    fun wifiOnly(source: String) = preferences.getBoolean("wifi:$source", false)

    fun enabled(source: String) = preferences.getBoolean("favorites:$source", false)

    fun settings(source: String) = mapOf("wifiOnly" to wifiOnly(source), "favorites" to enabled(source))

    @Synchronized
    fun set(source: String, wifiOnly: Boolean, favorites: Boolean) {
        preferences.edit().putBoolean("wifi:$source", wifiOnly)
            .putBoolean("favorites:$source", favorites).apply()
        if (favorites) scheduleNow(source) else cancelIfUnused()
    }

    @Synchronized
    fun disable(source: String) {
        preferences.edit().remove("favorites:$source").apply()
        cancelIfUnused()
    }

    @Synchronized
    fun remove(source: String) {
        preferences.edit().remove("wifi:$source").apply()
        disable(source)
    }

    fun requireNetwork(source: String, automatic: Boolean = false): Network? {
        if (automatic && !enabled(source)) throw CloudFailure("cancelled")
        if (!automatic && !wifiOnly(source)) return null
        val active = network.activeNetwork ?: throw CloudFailure("navidromeOfflineWifiRequired")
        val caps = network.getNetworkCapabilities(active)
        if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) != true ||
            (automatic && !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED))) {
            throw CloudFailure("navidromeOfflineWifiRequired")
        }
        return active
    }

    @Synchronized
    fun scheduleNow(source: String) {
        if (!enabled(source)) return
        if (jobs.getPendingJob(periodic) == null) {
            jobs.schedule(spec(periodic).setPeriodic(TimeUnit.HOURS.toMillis(6)).build())
        }
        if (jobs.getPendingJob(immediate) == null) jobs.schedule(spec(immediate).build())
    }

    private fun cancelIfUnused() {
        if (preferences.all.none { (key, value) -> key.startsWith("favorites:") && value == true }) {
            jobs.cancel(periodic)
            jobs.cancel(immediate)
        }
    }

    private fun spec(id: Int) = JobInfo.Builder(id, ComponentName(context, NavidromeFavoriteDownloadJob::class.java))
        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
        .setBackoffCriteria(TimeUnit.MINUTES.toMillis(15), JobInfo.BACKOFF_POLICY_EXPONENTIAL)
        .setPersisted(true)

    companion object {
        const val key = "starred-songs"
        private const val periodic = 26_121_001
        private const val immediate = 26_121_002
    }
}

class NavidromeFavoriteDownloadJob : JobService() {
    private val running = mutableMapOf<Int, Job>()

    override fun onStartJob(params: JobParameters): Boolean {
        running[params.jobId] = CoroutineScope(Dispatchers.Main.immediate).launch {
            val retry = withContext(Dispatchers.IO) {
                try {
                    MobileCloudLibrary.get(applicationContext).syncOfflineFavorites()
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    true
                }
            }
            running.remove(params.jobId)
            jobFinished(params, retry)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        running.remove(params.jobId)?.cancel()
        return true
    }

    override fun onDestroy() {
        running.values.forEach { it.cancel() }
        running.clear()
        super.onDestroy()
    }
}
