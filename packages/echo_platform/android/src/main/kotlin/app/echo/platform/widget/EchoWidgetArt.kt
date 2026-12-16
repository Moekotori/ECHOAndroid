package app.echo.platform.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.Shader
import android.os.SystemClock
import app.echo.android.playback.EchoPlaybackArtwork
import app.echo.platform.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/** Covers for widgets: one decoded current cover, a few queue thumbnails, and generated fallbacks. */
internal object EchoWidgetArt {
    private const val MaxEdgePx = 512
    private const val ThumbEdgePx = 120
    private const val MaxBytes = 2 * 1024 * 1024
    private val mutex = Mutex()
    private val current = WidgetArtworkCache<Bitmap>(1)
    private val thumbs = WidgetArtworkCache<Bitmap>(8)

    suspend fun cover(context: Context, artworkUri: String?, playUri: String?): WidgetArtwork<Bitmap>? =
        decode(context, artworkUri, playUri, MaxEdgePx, current)

    suspend fun thumb(context: Context, artworkUri: String?, playUri: String?): WidgetArtwork<Bitmap>? =
        decode(context, artworkUri, playUri, ThumbEdgePx, thumbs)

    private suspend fun decode(
        context: Context,
        artworkUri: String?,
        playUri: String?,
        edge: Int,
        cache: WidgetArtworkCache<Bitmap>,
    ): WidgetArtwork<Bitmap>? {
        if (artworkUri.isNullOrBlank() && playUri.isNullOrBlank()) return null
        val key = "${artworkUri.orEmpty()}|${playUri.orEmpty()}"
        return mutex.withLock {
            cache.get(key, SystemClock.elapsedRealtime())?.let { return@withLock it }
            val bitmap = try {
                withContext(Dispatchers.IO) {
                    EchoPlaybackArtwork.load(context, artworkUri, playUri, edge, MaxBytes)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (_: Exception) {
                null
            }
            cache.store(key, bitmap, SystemClock.elapsedRealtime())
        }
    }

    /**
     * Center-crops [source] (or a generated cover) into a [width] × [height] bitmap with rounded corners
     * and a hairline edge like the app's cover images.
     */
    fun shape(source: Bitmap?, hue: Float, seed: String, width: Int, height: Int, radius: Float): Bitmap {
        val art = source ?: generated(hue, seed, max(width, height))
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val scale = max(width / art.width.toFloat(), height / art.height.toFloat())
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(art, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                setLocalMatrix(Matrix().apply {
                    setScale(scale, scale)
                    postTranslate((width - art.width * scale) / 2f, (height - art.height * scale) / 2f)
                })
            }
        }
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radius, radius, paint)
        val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 1f
            color = Color.argb(28, 128, 128, 140)
        }
        canvas.drawRoundRect(.5f, .5f, width - .5f, height - .5f, radius, radius, edge)
        if (source == null) art.recycle()
        return out
    }

    /** Empty cover slot before anything has played: a grey square with a note at a third of its size. */
    fun placeholder(context: Context, size: Int, radius: Float, night: Boolean): Bitmap {
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = if (night) 0xFF26262C.toInt() else 0xFFECECF0.toInt() }
        canvas.drawRoundRect(0f, 0f, size.toFloat(), size.toFloat(), radius, radius, fill)
        context.getDrawable(R.drawable.echo_widget_ic_note)?.mutate()?.let { note ->
            val glyph = (size * .36f).toInt()
            val inset = (size - glyph) / 2
            note.setTint(if (night) EchoWidgetPalette.fg3.dark else EchoWidgetPalette.fg3.light)
            note.setBounds(inset, inset, inset + glyph, inset + glyph)
            note.draw(canvas)
        }
        return out
    }

    /** Soft colour blobs on a dark base, the same family as lib/design/cover_art.dart. */
    fun generated(hue: Float, seed: String, size: Int): Bitmap {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(EchoWidgetPalette.hsl(inRange(hue + 15), .5f, .3f))
        val random = java.util.Random(seed.hashCode().toLong())
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        listOf(Triple(0f, .85f, .68f) to .72f, Triple(45f, .8f, .6f) to .7f, Triple(25f, .75f, .5f) to .78f)
            .forEach { (tone, reach) ->
                val color = EchoWidgetPalette.hsl(inRange(hue + tone.first), tone.second, tone.third)
                val x = size * (.1f + random.nextFloat() * .8f)
                val y = size * (.1f + random.nextFloat() * .8f)
                paint.shader = RadialGradient(x, y, size * reach, color, color and 0x00FFFFFF, Shader.TileMode.CLAMP)
                canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), paint)
            }
        return bitmap
    }

    /** Dominant hue of a cover, folded into the blue → violet → rose → red range the app allows. */
    fun hue(bitmap: Bitmap): Float? {
        val small = Bitmap.createScaledBitmap(bitmap, 24, 24, true)
        val hsv = FloatArray(3)
        var x = 0.0
        var y = 0.0
        var weight = 0.0
        for (py in 0 until small.height) for (px in 0 until small.width) {
            Color.colorToHSV(small.getPixel(px, py), hsv)
            if (hsv[1] < .15f || hsv[2] < .15f) continue
            val w = (hsv[1] * hsv[2]).toDouble()
            val radians = Math.toRadians(hsv[0].toDouble())
            x += cos(radians) * w
            y += sin(radians) * w
            weight += w
        }
        if (small !== bitmap) small.recycle()
        if (weight < 6 || abs(x) + abs(y) < weight * .2) return null
        return inRange(((Math.toDegrees(atan2(y, x)) + 360) % 360).toFloat())
    }

    /** Mirrors `_inRange` in lib/design/cover_art.dart: no orange, yellow or green. */
    fun inRange(hue: Float): Float {
        var value = ((hue % 360) + 360) % 360
        if (value > 356f) value = 356f - (value - 356f)
        if (value < 200f) value = 200f + (200f - value)
        return value.coerceIn(200f, 356f)
    }
}

internal class EchoWidgetColor(val light: Int, val dark: Int)

/** Widget greys from res/values(-night)/echo_widget_colors.xml, for colours set from code. */
internal object EchoWidgetPalette {
    val fg = EchoWidgetColor(0xFF111114.toInt(), 0xFFF4F4F6.toInt())
    val fg2 = EchoWidgetColor(0xFF5A5A63.toInt(), 0xFFA6A6AE.toInt())
    val fg3 = EchoWidgetColor(0xFF9C9CA5.toInt(), 0xFF6E6E76.toInt())

    /** Same as `EchoColors.tintInk`: darker on light surfaces, lighter on dark ones. */
    fun tint(hue: Float) = EchoWidgetColor(hsl(hue, .62f, .38f), hsl(hue, .85f, .76f))

    fun hsl(hue: Float, saturation: Float, lightness: Float): Int {
        val c = (1 - abs(2 * lightness - 1)) * saturation
        val h = (((hue % 360) + 360) % 360) / 60f
        val x = c * (1 - abs(h % 2 - 1))
        val (r, g, b) = when {
            h < 1 -> Triple(c, x, 0f)
            h < 2 -> Triple(x, c, 0f)
            h < 3 -> Triple(0f, c, x)
            h < 4 -> Triple(0f, x, c)
            h < 5 -> Triple(x, 0f, c)
            else -> Triple(c, 0f, x)
        }
        val m = lightness - c / 2
        fun channel(v: Float) = ((v + m) * 255).toInt().coerceIn(0, 255)
        return Color.rgb(channel(r), channel(g), channel(b))
    }
}
