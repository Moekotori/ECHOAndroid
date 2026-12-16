package app.echo.platform

import android.content.Context
import android.util.Log
import androidx.media3.common.util.UnstableApi
import app.echo.android.data.EchoRadioStore
import app.echo.android.data.PodcastHttpClient
import app.echo.android.data.PodcastRepository
import app.echo.android.data.PodcastStore
import app.echo.android.data.RadioBrowserClient
import app.echo.android.data.RadioBrowserMirrorDiscovery
import app.echo.android.model.podcast.EchoPodcastEpisode
import app.echo.android.model.podcast.EchoPodcastFeed
import app.echo.android.model.radio.EchoRadioStation
import app.echo.android.model.radio.RadioDirectoryQuery
import app.echo.android.playback.EchoPlaybackProcessRuntime
import app.echo.android.playback.EchoPodcastProgressEvents
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

@UnstableApi
internal class EchoBroadcastLibrary(context: Context) {
    val radio = EchoRadioStore(context)
    val directory = RadioBrowserClient("Mobile", discoverMirrors = RadioBrowserMirrorDiscovery::discover)
    val podcastDirectory = PodcastDirectory()
    // Mobile networks and 20-30 MB feeds need a longer budget than the desktop default.
    val podcasts = PodcastRepository(PodcastStore(context), PodcastHttpClient("Mobile", timeoutMs = 30_000))
    val podcastAddress = PodcastAddress(podcastDirectory)
    val radioEdits = Mutex()

    init {
        // The media session keeps producing progress when the Flutter activity is gone.
        EchoPlaybackProcessRuntime.scope.launch(start = CoroutineStart.UNDISPATCHED) {
            EchoPodcastProgressEvents.samples.collect { sample ->
                try {
                    podcasts.store.progress(sample.id, sample.positionMs, sample.ended, sample.replay)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    Log.w("EchoBroadcast", "Could not save podcast progress")
                }
            }
        }
    }

    /** Subscribes to what a person pasted or picked; failures carry a [PodcastFailure] code. */
    suspend fun subscribe(raw: String): EchoPodcastFeed = try {
        podcasts.subscribe(podcastAddress.resolve(raw))
    } catch (cancelled: CancellationException) {
        if (cancelled is TimeoutCancellationException) throw PodcastFailure.classify(cancelled)
        throw cancelled
    } catch (error: Exception) {
        throw PodcastFailure.classify(error).also { Log.w("EchoBroadcast", "Podcast subscribe failed: ${it.code}") }
    }

    suspend fun feed(id: String): EchoPodcastFeed =
        requireNotNull(podcasts.store.feeds().firstOrNull { it.id == id })

    companion object {
        private var instance: EchoBroadcastLibrary? = null
        @Synchronized
        fun get(context: Context): EchoBroadcastLibrary =
            instance ?: EchoBroadcastLibrary(context.applicationContext).also { instance = it }
    }
}

@UnstableApi
internal class EchoBroadcastChannel(
    private val library: EchoBroadcastLibrary,
    messenger: BinaryMessenger,
    private val scope: CoroutineScope,
) {
    private val channel = MethodChannel(messenger, "app.echo.platform/broadcast").apply {
        setMethodCallHandler(::onCall)
    }

    private var progress: Job? = null
    private val events = EventChannel(messenger, "app.echo.platform/broadcast/progress").apply {
        setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                onCancel(arguments)
                progress = scope.launch {
                    library.podcasts.store.progressRevision.drop(1).collect { sink.success(it) }
                }
            }

            override fun onCancel(arguments: Any?) {
                progress?.cancel()
                progress = null
            }
        })
    }

    fun close() {
        channel.setMethodCallHandler(null)
        events.setStreamHandler(null)
        progress?.cancel()
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        scope.launch {
            try {
                val data = when (call.method) {
                    "stations" -> library.radio.load().map(EchoRadioStation::wire)
                    "searchRadio" -> library.directory.search(call.text("query"))
                        .take(30).map { it.toStation().wire() }
                    "browseRadio" -> library.directory.browse(
                        RadioDirectoryQuery(
                            tag = call.argument<String>("tag").orEmpty(),
                            countryCode = call.argument<String>("countryCode").orEmpty(),
                            page = call.argument<Int>("page") ?: 0,
                        ),
                    ).let { page ->
                        mapOf("stations" to page.stations.map { it.toStation().wire() }, "hasNext" to page.hasNext)
                    }
                    "addStation" -> library.radioEdits.withLock {
                        val station = call.radioStation(id = UUID.randomUUID().toString())
                        library.radio.save(station).map(EchoRadioStation::wire)
                    }
                    "favoriteStation" -> library.radioEdits.withLock {
                        val station = call.radioStation()
                        // Recommendations and directory entries become saved stations on favorite.
                        val existing = library.radio.load().firstOrNull { it.id == station.id || it.url == station.url }
                        if (existing == null) library.radio.save(station.copy(favorite = true)).map(EchoRadioStation::wire)
                        else library.radio.favorite(existing.id).map(EchoRadioStation::wire)
                    }
                    "deleteStation" -> library.radioEdits.withLock {
                        library.radio.delete(call.text("id")).map(EchoRadioStation::wire)
                    }
                    "feeds" -> library.podcasts.store.feeds().map(EchoPodcastFeed::wire)
                    "topPodcasts" -> library.podcastDirectory.top(
                        call.argument<String>("genre").orEmpty(),
                        call.argument<String>("country").orEmpty(),
                    )
                    "searchPodcasts" -> library.podcastDirectory.search(
                        call.text("term"),
                        call.argument<String>("country").orEmpty(),
                    )
                    "subscribe" -> library.subscribe(call.text("url")).wire()
                    "refreshFeed" -> library.feed(call.text("id")).let { feed ->
                        library.podcasts.refresh(feed)
                        library.feed(feed.id).wire()
                    }
                    "unfollow" -> library.podcasts.store.unfollow(call.text("id"))
                    "episodes" -> {
                        val page = library.podcasts.store.page(
                            feedId = call.text("id"),
                            query = call.argument<String>("query").orEmpty(),
                            page = call.argument<Int>("page") ?: 0,
                        )
                        mapOf("episodes" to page.episodes.map(EchoPodcastEpisode::wire), "hasNext" to page.hasNext)
                    }
                    "continueEpisode" -> library.podcasts.store.continueEpisode(call.text("id"))?.wire()
                    "markPlayed" -> library.podcasts.store.markPlayed(call.text("id"), requireNotNull(call.argument<Boolean>("played")))
                    else -> {
                        result.notImplemented()
                        return@launch
                    }
                }
                result.success(data.takeUnless { it == Unit })
            } catch (failure: PodcastFailure) {
                result.error(failure.code, failure.message, null)
            } catch (_: TimeoutCancellationException) {
                result.error("broadcastUnavailable", "Request timed out", null)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                result.error("broadcastUnavailable", "Could not complete the request", null)
            }
        }
    }
}

internal fun MethodCall.radioStation(id: String = text("id")): EchoRadioStation {
    val url = text("url")
    val name = text("name")
    require(id.isNotBlank() && id.length <= 128 && name.isNotBlank() && name.length <= 120)
    require(EchoRadioStation.validUrl(url))
    return EchoRadioStation(
        id = id, name = name, url = url,
        genre = argument<String>("genre").orEmpty().take(80),
        codec = argument<String>("codec")?.take(32),
        artworkUrl = argument<String>("artwork")?.takeIf(EchoRadioStation::validUrl),
    )
}

internal fun MethodCall.text(key: String): String = requireNotNull(argument<String>(key)).trim()

private fun EchoRadioStation.wire() = mapOf(
    "id" to id, "name" to name, "url" to url, "genre" to genre,
    "codec" to codec, "artwork" to artworkUrl, "favorite" to favorite,
)

private fun EchoPodcastFeed.wire() = mapOf(
    "id" to id, "title" to title, "author" to author, "artwork" to artworkUrl, "url" to url,
)

private fun EchoPodcastEpisode.wire() = mapOf(
    "id" to id, "title" to title, "publishedMs" to publishedMs,
    "durationMs" to durationMs, "positionMs" to positionMs, "played" to played,
    "description" to description, "artwork" to artworkUrl, "website" to website,
)
