package app.echo.platform.widget

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.Color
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
    private val appearance: EchoWidgetAppearance = EchoWidgetAppearance(),
) {
    private val density = context.resources.displayMetrics.density
    private val tint = EchoWidgetPalette.tint(model.hue)
    private val accent = model.playing && !model.idle
    private val effectiveNight = appearance.effectiveNight(night)

    private val fgColor: EchoWidgetColor = EchoWidgetPalette.fg
    private val fg2Color: EchoWidgetColor = if (appearance.isTransparent) {
        EchoWidgetColor(0xD9111114.toInt(), 0xE6FFFFFF.toInt())
    } else if (appearance.isTranslucent) {
        EchoWidgetColor(0xCC222228.toInt(), 0xD9F0F0F4.toInt())
    } else {
        EchoWidgetPalette.fg2
    }
    private val fg3Color: EchoWidgetColor = if (appearance.isTransparent) {
        EchoWidgetColor(0xA6111114.toInt(), 0xB8FFFFFF.toInt())
    } else if (appearance.isTranslucent) {
        EchoWidgetColor(0x99383842.toInt(), 0xB3D0D0DA.toInt())
    } else {
        EchoWidgetPalette.fg3
    }
    private val btnFgColor: EchoWidgetColor = if (appearance.isTransparent) {
        fgColor
    } else {
        EchoWidgetColor(0xFFFFFFFF.toInt(), 0xFF111114.toInt())
    }
    private val trackBgColor: EchoWidgetColor = if (appearance.isTransparent || appearance.isTranslucent) {
        EchoWidgetColor(0x33111114.toInt(), 0x40FFFFFF.toInt())
    } else {
        EchoWidgetColor(0x17111114.toInt(), 0x1AFFFFFF.toInt())
    }

    fun full(kind: EchoWidgetKind): RemoteViews {
        val views = RemoteViews(context.packageName, kind.layout)
        val parts = kind.parts
        views.setOnClickPendingIntent(android.R.id.background, EchoWidgetActions.open(context, kind))
        applySurface(views, kind)
        coverImage(views, kind)
        if (kind != EchoWidgetKind.Cover) titles(views, kind)
        play(views, kind)
        if (EchoWidgetPart.Next in parts) step(views, R.id.ew_next, EchoWidgetActions.Next, model.hasNext, kind == EchoWidgetKind.Lyrics)
        if (EchoWidgetPart.Previous in parts) step(views, R.id.ew_prev, EchoWidgetActions.Previous, model.hasPrevious, false)
        if (EchoWidgetPart.DeviceIcon in parts || EchoWidgetPart.Device in parts) device(views, parts)
        if (EchoWidgetPart.RateTag in parts) tag(views, R.id.ew_tag_rate, model.rate.takeUnless { model.remote })
        if (EchoWidgetPart.FormatTag in parts) tag(views, R.id.ew_tag_format, model.format.takeUnless { model.remote })
        if (EchoWidgetPart.Album in parts) {
            views.setTextViewText(R.id.ew_album, model.album.orEmpty().takeUnless { model.idle })
            color(views, R.id.ew_album, "setTextColor", fg3Color)
        }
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

    private fun applySurface(views: RemoteViews, kind: EchoWidgetKind) {
        if (kind == EchoWidgetKind.Cover) return
        val bgRes = when {
            appearance.isTransparent -> R.drawable.echo_widget_bg_transparent
            appearance.isTranslucent -> when (appearance.theme) {
                EchoWidgetAppearance.ThemeLight -> R.drawable.echo_widget_bg_translucent_light
                EchoWidgetAppearance.ThemeDark -> R.drawable.echo_widget_bg_translucent_dark
                else -> R.drawable.echo_widget_bg_translucent
            }
            else -> when (appearance.theme) {
                EchoWidgetAppearance.ThemeLight -> R.drawable.echo_widget_bg_light
                EchoWidgetAppearance.ThemeDark -> R.drawable.echo_widget_bg_dark
                else -> R.drawable.echo_widget_bg
            }
        }
        views.setInt(android.R.id.background, "setBackgroundResource", bgRes)

        if (kind == EchoWidgetKind.Lyrics) {
            views.setViewVisibility(R.id.ew_divider, if (appearance.isTransparent) View.GONE else View.VISIBLE)
            if (!appearance.isTransparent) {
                color(views, R.id.ew_divider, "setBackgroundColor", trackBgColor)
            }
            val pillRes = when {
                appearance.isTransparent -> 0
                appearance.isTranslucent ->
                    if (effectiveNight) R.drawable.echo_widget_lyric_controls_translucent_dark
                    else R.drawable.echo_widget_lyric_controls_translucent_light
                appearance.theme == EchoWidgetAppearance.ThemeLight -> R.drawable.echo_widget_lyric_controls_light
                appearance.theme == EchoWidgetAppearance.ThemeDark -> R.drawable.echo_widget_lyric_controls_dark
                else -> R.drawable.echo_widget_lyric_controls
            }
            if (pillRes == 0) {
                views.setInt(R.id.ew_lyric_controls, "setBackgroundColor", Color.TRANSPARENT)
            } else {
                views.setInt(R.id.ew_lyric_controls, "setBackgroundResource", pillRes)
            }
        }
    }

    private fun coverImage(views: RemoteViews, kind: EchoWidgetKind) {
        val edgeDp = if (kind.coverDp == 0) 200 else kind.coverDp
        val edge = (edgeDp * density).toInt().coerceAtMost(560)
        // Android 12+ clips the full-bleed cover to the widget outline itself.
        val radius = if (kind == EchoWidgetKind.Cover && Build.VERSION.SDK_INT >= 31) 0f else kind.coverRadiusDp * density
        views.setImageViewBitmap(R.id.ew_cover, if (model.idle) {
            EchoWidgetArt.placeholder(context, edge, radius, effectiveNight)
        } else {
            EchoWidgetArt.shape(cover, model.hue, model.mediaId ?: model.title, edge, edge, radius)
        })
    }

    private fun titles(views: RemoteViews, kind: EchoWidgetKind) {
        views.setTextViewText(R.id.ew_title, if (model.idle) text(R.string.echo_widget_idle_title) else model.title)
        color(views, R.id.ew_title, "setTextColor",
            if (accent && kind != EchoWidgetKind.Lyrics && !appearance.isTransparent) tint else fgColor)
        val subtitle = when {
            model.idle -> text(R.string.echo_widget_idle_subtitle)
            kind == EchoWidgetKind.Standard -> listOfNotNull(model.artist.ifBlank { null }, model.album?.ifBlank { null })
                .joinToString(" · ")
            model.remote && kind != EchoWidgetKind.Control -> listOfNotNull(model.device, model.artist.ifBlank { null })
                .joinToString(" · ")
            else -> model.artist
        }
        views.setTextViewText(R.id.ew_subtitle, subtitle)
        color(views, R.id.ew_subtitle, "setTextColor", fg2Color)
    }

    private fun play(views: RemoteViews, kind: EchoWidgetKind) {
        views.setImageViewResource(R.id.ew_play,
            if (model.playing) R.drawable.echo_widget_ic_pause else R.drawable.echo_widget_ic_play)
        views.setContentDescription(R.id.ew_play,
            text(if (model.playing) R.string.echo_widget_pause else R.string.echo_widget_play))
        views.setOnClickPendingIntent(R.id.ew_play,
            if (model.idle) EchoWidgetActions.open(context, kind) else EchoWidgetActions.broadcast(context, EchoWidgetActions.Toggle))
        if (kind == EchoWidgetKind.Cover) return
        val lyrics = kind == EchoWidgetKind.Lyrics
        val playBg = when {
            appearance.isTransparent -> when {
                lyrics && effectiveNight -> R.drawable.echo_widget_lyric_play_transparent_dark
                lyrics -> R.drawable.echo_widget_lyric_play_transparent_light
                effectiveNight -> R.drawable.echo_widget_play_bg_transparent_dark
                else -> R.drawable.echo_widget_play_bg_transparent_light
            }
            appearance.theme == EchoWidgetAppearance.ThemeLight ->
                if (lyrics) R.drawable.echo_widget_lyric_play_light else R.drawable.echo_widget_play_bg_light
            appearance.theme == EchoWidgetAppearance.ThemeDark ->
                if (lyrics) R.drawable.echo_widget_lyric_play_dark else R.drawable.echo_widget_play_bg_dark
            else ->
                if (lyrics) R.drawable.echo_widget_lyric_play else R.drawable.echo_widget_play_bg
        }
        views.setInt(R.id.ew_play, "setBackgroundResource", playBg)
        color(views, R.id.ew_play, "setColorFilter", btnFgColor)
    }

    private fun step(views: RemoteViews, id: Int, action: String, enabled: Boolean, primaryTint: Boolean) {
        val active = enabled && !model.idle
        color(views, id, "setColorFilter", if (primaryTint || appearance.isTransparent) fgColor else fg2Color)
        views.setInt(id, "setImageAlpha", if (active) 255 else 90)
        views.setOnClickPendingIntent(id, if (active) EchoWidgetActions.broadcast(context, action) else null)
    }

    private fun device(views: RemoteViews, parts: Set<EchoWidgetPart>) {
        val shown = EchoWidgetPart.Device in parts || model.remote
        views.setViewVisibility(R.id.ew_device_icon, if (shown) View.VISIBLE else View.GONE)
        views.setImageViewResource(R.id.ew_device_icon,
            if (model.remote) R.drawable.echo_widget_ic_pc else R.drawable.echo_widget_ic_phone)
        color(views, R.id.ew_device_icon, "setColorFilter", fg3Color)
        if (EchoWidgetPart.Device in parts) {
            views.setTextViewText(R.id.ew_device, when {
                model.remote -> model.device
                model.idle -> text(R.string.echo_widget_no_history)
                else -> text(R.string.echo_widget_this_phone)
            })
            color(views, R.id.ew_device, "setTextColor", fg2Color)
        }
    }

    private fun tag(views: RemoteViews, id: Int, value: String?) {
        val shown = !value.isNullOrBlank() && !model.idle
        views.setViewVisibility(id, if (shown) View.VISIBLE else View.GONE)
        if (shown) {
            views.setTextViewText(id, value)
            color(views, id, "setTextColor", fg2Color)
            val bgRes = when {
                appearance.isTransparent || appearance.isTranslucent ->
                    if (effectiveNight) R.drawable.echo_widget_tag_bg_translucent_dark
                    else R.drawable.echo_widget_tag_bg_translucent_light
                else -> R.drawable.echo_widget_tag_bg
            }
            views.setInt(id, "setBackgroundResource", bgRes)
        }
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
            on -> fgColor
            else -> fg2Color
        })
        views.setInt(R.id.ew_fav, "setImageAlpha", if (known) 255 else 90)
        views.setOnClickPendingIntent(R.id.ew_fav,
            if (known) EchoWidgetActions.broadcast(context, EchoWidgetActions.Favorite) else null)
    }

    private fun repeat(views: RemoteViews) {
        val available = !model.idle && !model.remote
        color(views, R.id.ew_repeat, "setColorFilter", if (model.repeat) fgColor else fg2Color)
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
        color(views, R.id.ew_queue_label, "setTextColor", fg3Color)
        val position = model.queuePosition
        val total = model.queueTotal
        views.setTextViewText(R.id.ew_queue_count, if (position != null && total != null) "$position / $total" else "")
        color(views, R.id.ew_queue_count, "setTextColor", fg3Color)
        val rows = listOf(
            QueueRow(R.id.ew_q1, R.id.ew_q1_index, R.id.ew_q1_cover, R.id.ew_q1_title, R.id.ew_q1_artist, R.id.ew_q1_duration),
            QueueRow(R.id.ew_q2, R.id.ew_q2_index, R.id.ew_q2_cover, R.id.ew_q2_title, R.id.ew_q2_artist, R.id.ew_q2_duration),
        )
        val edge = (36 * density).toInt()
        rows.forEachIndexed { i, row ->
            val item = items.getOrNull(i)
            views.setViewVisibility(row.root, if (item == null) View.GONE else View.VISIBLE)
            if (item == null) return@forEachIndexed
            views.setTextViewText(row.title, item.title)
            views.setTextViewText(row.artist, item.artist)
            views.setTextViewText(row.duration, if (item.durationMs > 0) clock(item.durationMs) else "")
            color(views, row.index, "setTextColor", fg3Color)
            color(views, row.title, "setTextColor", fgColor)
            color(views, row.artist, "setTextColor", fg2Color)
            color(views, row.duration, "setTextColor", fg3Color)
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
            val line = if (accent && !appearance.isTransparent) tint else fg3Color
            colorList(views, R.id.ew_progress, "setProgressTintList", line)
            colorList(views, R.id.ew_progress, "setProgressBackgroundTintList", trackBgColor)
        }
        if (EchoWidgetPart.Times !in parts) return
        val ticking = model.playing && !model.idle && model.playbackRate == 1.0
        views.setViewVisibility(R.id.ew_elapsed, if (ticking) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.ew_elapsed_static, if (ticking) View.GONE else View.VISIBLE)
        views.setChronometer(R.id.ew_elapsed, SystemClock.elapsedRealtime() - position, null, ticking)
        views.setTextViewText(R.id.ew_elapsed_static, clock(if (model.idle) 0 else position))
        views.setTextViewText(R.id.ew_duration, if (duration > 0 && !model.idle) clock(duration) else "—")
        color(views, R.id.ew_elapsed, "setTextColor", fg2Color)
        color(views, R.id.ew_elapsed_static, "setTextColor", fg2Color)
        color(views, R.id.ew_duration, "setTextColor", fg3Color)
    }

    private fun lyricLines(views: RemoteViews) {
        val state = lyrics
        val lines = state as? EchoWidgetLyricState.Lines
        val showPrevious = context.resources.configuration.fontScale < 1.3f && !lines?.previous.isNullOrBlank()
        views.setViewVisibility(R.id.ew_lyric_prev, if (showPrevious) View.VISIBLE else View.GONE)
        views.setViewVisibility(R.id.ew_lyric_next, if (lines?.next.isNullOrBlank()) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.ew_lyric_prev, lines?.previous.orEmpty())
        views.setTextViewText(R.id.ew_lyric_next, lines?.next.orEmpty())
        color(views, R.id.ew_lyric_prev, "setTextColor", fg2Color)
        color(views, R.id.ew_lyric_next, "setTextColor", fg2Color)
        views.setTextViewText(R.id.ew_lyric_now, when (state) {
            is EchoWidgetLyricState.Lines -> state.current
            EchoWidgetLyricState.None -> text(R.string.echo_widget_lyrics_none)
            EchoWidgetLyricState.NotLoaded -> text(R.string.echo_widget_lyrics_open)
            EchoWidgetLyricState.Idle -> text(R.string.echo_widget_lyrics_empty)
        })
        color(views, R.id.ew_lyric_now, "setTextColor", if (lines != null) fgColor else fg2Color)
        color(views, R.id.ew_lyric_marker, "setColorFilter", if (accent && lines != null) tint else fg3Color)
    }

    private fun color(views: RemoteViews, id: Int, method: String, color: EchoWidgetColor) {
        when (appearance.theme) {
            EchoWidgetAppearance.ThemeLight -> views.setInt(id, method, color.light)
            EchoWidgetAppearance.ThemeDark -> views.setInt(id, method, color.dark)
            else -> if (Build.VERSION.SDK_INT >= 31) {
                views.setColorInt(id, method, color.light, color.dark)
            } else {
                views.setInt(id, method, if (night) color.dark else color.light)
            }
        }
    }

    private fun colorList(views: RemoteViews, id: Int, method: String, color: EchoWidgetColor) {
        if (Build.VERSION.SDK_INT < 31) return
        when (appearance.theme) {
            EchoWidgetAppearance.ThemeLight -> views.setColorStateList(id, method, ColorStateList.valueOf(color.light))
            EchoWidgetAppearance.ThemeDark -> views.setColorStateList(id, method, ColorStateList.valueOf(color.dark))
            else -> views.setColorStateList(id, method, ColorStateList.valueOf(color.light), ColorStateList.valueOf(color.dark))
        }
    }

    private fun text(id: Int) = context.getString(id)

    private fun clock(ms: Long) = DateUtils.formatElapsedTime(ms / 1000)

    private class QueueRow(
        val root: Int,
        val index: Int,
        val cover: Int,
        val title: Int,
        val artist: Int,
        val duration: Int,
    )
}
