package app.echo.platform.widget

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.os.Build
import android.os.SystemClock
import android.text.format.DateUtils
import android.view.View
import android.widget.RemoteViews
import app.echo.platform.R

/** Fills one widget layout from a [EchoWidgetModel]. Views are touched only when the layout has them. */
internal class EchoWidgetViews(
    private val context: Context,
    private val model: EchoWidgetModel,
    private val cover: Bitmap?,
    private val thumbs: List<Bitmap?>,
    private val lyrics: EchoWidgetLyricState,
    private val night: Boolean,
    private val now: Long,
) {
    private val density = context.resources.displayMetrics.density
    private val tint = EchoWidgetPalette.tint(model.hue)
    private val accent = model.playing && !model.idle

    fun full(kind: EchoWidgetKind): RemoteViews {
        val views = RemoteViews(context.packageName, kind.layout)
        val parts = kind.parts
        views.setOnClickPendingIntent(android.R.id.background, EchoWidgetActions.open(context, kind))
        coverImage(views, kind)
        if (kind != EchoWidgetKind.Cover) titles(views, kind)
        play(views, kind)
        if (EchoWidgetPart.Next in parts) step(views, R.id.ew_next, EchoWidgetActions.Next, model.hasNext)
        if (EchoWidgetPart.Previous in parts) step(views, R.id.ew_prev, EchoWidgetActions.Previous, model.hasPrevious)
        if (EchoWidgetPart.DeviceIcon in parts || EchoWidgetPart.Device in parts) device(views, parts)
        if (EchoWidgetPart.RateTag in parts) tag(views, R.id.ew_tag_rate, model.rate.takeUnless { model.remote })
        if (EchoWidgetPart.FormatTag in parts) tag(views, R.id.ew_tag_format, model.format.takeUnless { model.remote })
        if (EchoWidgetPart.Album in parts) views.setTextViewText(R.id.ew_album, model.album.orEmpty().takeUnless { model.idle })
        if (EchoWidgetPart.Chip in parts) chip(views)
        if (EchoWidgetPart.Favorite in parts) favorite(views)
        if (EchoWidgetPart.Repeat in parts) repeat(views)
        if (EchoWidgetPart.Queue in parts) queue(views)
        progress(views, parts)
        if (EchoWidgetPart.Lyrics in parts) lyricLines(views)
        return views
    }

    /** Position and lyric line only, merged into what the launcher already shows. */
    fun partial(kind: EchoWidgetKind): RemoteViews? {
        val parts = kind.parts
        if (EchoWidgetPart.Progress !in parts && EchoWidgetPart.Lyrics !in parts) return null
        val views = RemoteViews(context.packageName, kind.layout)
        progress(views, parts)
        if (EchoWidgetPart.Lyrics in parts) lyricLines(views)
        return views
    }

    private fun coverImage(views: RemoteViews, kind: EchoWidgetKind) {
        val edgeDp = if (kind.coverDp == 0) 200 else kind.coverDp
        val edge = (edgeDp * density).toInt().coerceAtMost(560)
        // Android 12+ clips the full-bleed cover to the widget outline itself.
        val radius = if (kind == EchoWidgetKind.Cover && Build.VERSION.SDK_INT >= 31) 0f else kind.coverRadiusDp * density
        views.setImageViewBitmap(R.id.ew_cover, if (model.idle) {
            EchoWidgetArt.placeholder(context, edge, radius, night)
        } else {
            EchoWidgetArt.shape(cover, model.hue, model.mediaId ?: model.title, edge, edge, radius)
        })
    }

    private fun titles(views: RemoteViews, kind: EchoWidgetKind) {
        views.setTextViewText(R.id.ew_title, if (model.idle) text(R.string.echo_widget_idle_title) else model.title)
        color(views, R.id.ew_title, "setTextColor",
            if (accent && kind != EchoWidgetKind.Lyrics) tint else EchoWidgetPalette.fg)
        val subtitle = when {
            model.idle -> text(R.string.echo_widget_idle_subtitle)
            kind == EchoWidgetKind.Standard -> listOfNotNull(model.artist.ifBlank { null }, model.album?.ifBlank { null })
                .joinToString(" · ")
            model.remote && kind != EchoWidgetKind.Control -> listOfNotNull(model.device, model.artist.ifBlank { null })
                .joinToString(" · ")
            else -> model.artist
        }
        views.setTextViewText(R.id.ew_subtitle, subtitle)
    }

    private fun play(views: RemoteViews, kind: EchoWidgetKind) {
        views.setImageViewResource(R.id.ew_play,
            if (model.playing) R.drawable.echo_widget_ic_pause else R.drawable.echo_widget_ic_play)
        views.setContentDescription(R.id.ew_play,
            text(if (model.playing) R.string.echo_widget_pause else R.string.echo_widget_play))
        views.setOnClickPendingIntent(R.id.ew_play,
            if (model.idle) EchoWidgetActions.open(context, kind) else EchoWidgetActions.broadcast(context, EchoWidgetActions.Toggle))
    }

    private fun step(views: RemoteViews, id: Int, action: String, enabled: Boolean) {
        val active = enabled && !model.idle
        views.setInt(id, "setImageAlpha", if (active) 255 else 90)
        views.setOnClickPendingIntent(id, if (active) EchoWidgetActions.broadcast(context, action) else null)
    }

    private fun device(views: RemoteViews, parts: Set<EchoWidgetPart>) {
        val shown = EchoWidgetPart.Device in parts || model.remote
        views.setViewVisibility(R.id.ew_device_icon, if (shown) View.VISIBLE else View.GONE)
        views.setImageViewResource(R.id.ew_device_icon,
            if (model.remote) R.drawable.echo_widget_ic_pc else R.drawable.echo_widget_ic_phone)
        if (EchoWidgetPart.Device in parts) {
            views.setTextViewText(R.id.ew_device, when {
                model.remote -> model.device
                model.idle -> text(R.string.echo_widget_no_history)
                else -> text(R.string.echo_widget_this_phone)
            })
        }
    }

    private fun tag(views: RemoteViews, id: Int, value: String?) {
        val shown = !value.isNullOrBlank() && !model.idle
        views.setViewVisibility(id, if (shown) View.VISIBLE else View.GONE)
        if (shown) views.setTextViewText(id, value)
    }

    private fun chip(views: RemoteViews) {
        views.setViewVisibility(R.id.ew_chip, if (model.remote) View.VISIBLE else View.GONE)
        if (model.remote) views.setTextViewText(R.id.ew_device, model.device)
    }

    private fun favorite(views: RemoteViews) {
        val known = model.favorite != null && !model.idle && !model.remote
        val on = known && model.favorite == true
        views.setImageViewResource(R.id.ew_fav, if (on) R.drawable.echo_widget_ic_heart_fill else R.drawable.echo_widget_ic_heart)
        color(views, R.id.ew_fav, "setColorFilter", when {
            on && accent -> tint
            on -> EchoWidgetPalette.fg
            else -> EchoWidgetPalette.fg2
        })
        views.setInt(R.id.ew_fav, "setImageAlpha", if (known) 255 else 90)
        views.setOnClickPendingIntent(R.id.ew_fav,
            if (known) EchoWidgetActions.broadcast(context, EchoWidgetActions.Favorite) else null)
    }

    private fun repeat(views: RemoteViews) {
        val available = !model.idle && !model.remote
        color(views, R.id.ew_repeat, "setColorFilter", if (model.repeat) EchoWidgetPalette.fg else EchoWidgetPalette.fg2)
        views.setInt(R.id.ew_repeat, "setImageAlpha", if (!available) 90 else if (model.repeat) 255 else 150)
        views.setOnClickPendingIntent(R.id.ew_repeat,
            if (available) EchoWidgetActions.broadcast(context, EchoWidgetActions.Repeat) else null)
    }

    private fun queue(views: RemoteViews) {
        val items = model.queue.take(2)
        val shown = !model.idle && items.isNotEmpty()
        views.setViewVisibility(R.id.ew_queue, if (shown) View.VISIBLE else View.GONE)
        if (!shown) return
        views.setTextViewText(R.id.ew_queue_label,
            model.device?.let { context.getString(R.string.echo_widget_remote_queue, it) } ?: text(R.string.echo_widget_up_next))
        val position = model.queuePosition
        val total = model.queueTotal
        views.setTextViewText(R.id.ew_queue_count, if (position != null && total != null) "$position / $total" else "")
        val rows = listOf(
            QueueRow(R.id.ew_q1, R.id.ew_q1_cover, R.id.ew_q1_title, R.id.ew_q1_artist, R.id.ew_q1_duration),
            QueueRow(R.id.ew_q2, R.id.ew_q2_cover, R.id.ew_q2_title, R.id.ew_q2_artist, R.id.ew_q2_duration),
        )
        val edge = (36 * density).toInt()
        rows.forEachIndexed { i, row ->
            val item = items.getOrNull(i)
            views.setViewVisibility(row.root, if (item == null) View.GONE else View.VISIBLE)
            if (item == null) return@forEachIndexed
            views.setTextViewText(row.title, item.title)
            views.setTextViewText(row.artist, item.artist)
            views.setTextViewText(row.duration, if (item.durationMs > 0) clock(item.durationMs) else "")
            views.setImageViewBitmap(row.cover,
                EchoWidgetArt.shape(thumbs.getOrNull(i), model.hue, item.key, edge, edge, 8 * density))
            views.setOnClickPendingIntent(row.root,
                if (item.index >= 0) EchoWidgetActions.broadcast(context, EchoWidgetActions.PlayAt, item.index) else null)
        }
    }

    private fun progress(views: RemoteViews, parts: Set<EchoWidgetPart>) {
        if (EchoWidgetPart.Progress !in parts) return
        val duration = model.durationMs
        val position = model.positionAt(now)
        val fraction = if (duration > 0 && !model.idle) (position * 1000 / duration).toInt() else 0
        views.setProgressBar(R.id.ew_progress, 1000, fraction, false)
        if (Build.VERSION.SDK_INT >= 31) {
            val line = if (accent) tint else EchoWidgetPalette.fg3
            views.setColorStateList(R.id.ew_progress, "setProgressTintList",
                ColorStateList.valueOf(line.light), ColorStateList.valueOf(line.dark))
        }
        if (EchoWidgetPart.Times !in parts) return
        val ticking = model.playing && !model.idle && model.playbackRate == 1.0
        views.setViewVisibility(R.id.ew_elapsed, if (ticking) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.ew_elapsed_static, if (ticking) View.GONE else View.VISIBLE)
        views.setChronometer(R.id.ew_elapsed, SystemClock.elapsedRealtime() - position, null, ticking)
        views.setTextViewText(R.id.ew_elapsed_static, clock(if (model.idle) 0 else position))
        views.setTextViewText(R.id.ew_duration, if (duration > 0 && !model.idle) clock(duration) else "—")
    }

    private fun lyricLines(views: RemoteViews) {
        val state = lyrics
        val lines = state as? EchoWidgetLyricState.Lines
        val showPrevious = context.resources.configuration.fontScale < 1.3f && !lines?.previous.isNullOrBlank()
        views.setViewVisibility(R.id.ew_lyric_prev, if (showPrevious) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.ew_lyric_next, if (lines?.next.isNullOrBlank()) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.ew_lyric_prev, lines?.previous.orEmpty())
        views.setTextViewText(R.id.ew_lyric_next, lines?.next.orEmpty())
        views.setTextViewText(R.id.ew_lyric_now, when (state) {
            is EchoWidgetLyricState.Lines -> state.current
            EchoWidgetLyricState.None -> text(R.string.echo_widget_lyrics_none)
            EchoWidgetLyricState.NotLoaded -> text(R.string.echo_widget_lyrics_open)
            EchoWidgetLyricState.Idle -> text(R.string.echo_widget_lyrics_empty)
        })
        color(views, R.id.ew_lyric_now, "setTextColor", if (lines != null) EchoWidgetPalette.fg else EchoWidgetPalette.fg2)
        color(views, R.id.ew_lyric_marker, "setColorFilter", if (accent && lines != null) tint else EchoWidgetPalette.fg3)
    }

    private fun color(views: RemoteViews, id: Int, method: String, color: EchoWidgetColor) {
        if (Build.VERSION.SDK_INT >= 31) views.setColorInt(id, method, color.light, color.dark)
        else views.setInt(id, method, if (night) color.dark else color.light)
    }

    private fun text(id: Int) = context.getString(id)

    private fun clock(ms: Long) = DateUtils.formatElapsedTime(ms / 1000)

    private class QueueRow(val root: Int, val cover: Int, val title: Int, val artist: Int, val duration: Int)
}
