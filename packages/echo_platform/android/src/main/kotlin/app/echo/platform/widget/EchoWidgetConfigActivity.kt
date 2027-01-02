package app.echo.platform.widget

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.media3.common.util.UnstableApi
import app.echo.platform.R

/**
 * Samsung One UI–style widget configuration overlay (opened from the home screen
 * long-press "Settings" menu on Android 12+). Shows a live widget preview over the
 * user's real wallpaper and lets them pick solid / translucent / transparent background
 * and system / light / dark colour scheme.
 */
@UnstableApi
class EchoWidgetConfigActivity : Activity() {
    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID
    private lateinit var appearance: EchoWidgetAppearance

    private lateinit var previewCard: LinearLayout
    private lateinit var previewTitle: TextView
    private lateinit var previewSubtitle: TextView
    private lateinit var previewPlay: ImageView
    private lateinit var previewNext: ImageView
    private val bgButtons = mutableMapOf<String, TextView>()
    private val themeButtons = mutableMapOf<String, TextView>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        widgetId = intent?.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID
        setResult(RESULT_CANCELED)

        window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WALLPAPER)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= 29) {
            window.isNavigationBarContrastEnforced = false
        }

        appearance = EchoWidgetAppearance.load(this)
        setContentView(buildUi())
        refreshUi()
    }

    private fun dp(v: Float): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

    private fun systemNight(): Boolean =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    private fun buildUi(): View {
        val sysNight = systemNight()
        val sheetBg = if (sysNight) 0xF21B1B20.toInt() else 0xF5FFFFFF.toInt()
        val sheetFg = if (sysNight) 0xFFF4F4F6.toInt() else 0xFF111114.toInt()
        val sheetFg2 = if (sysNight) 0xFFA6A6AE.toInt() else 0xFF5A5A63.toInt()

        val root = FrameLayout(this).apply {
            setBackgroundColor(0x33000000)
            fitsSystemWindows = true
            setOnClickListener { finish() }
        }

        // Top live widget preview floating directly on the user's wallpaper.
        val previewHost = FrameLayout(this).apply {
            setPadding(dp(20f), dp(72f), dp(20f), dp(24f))
        }
        previewCard = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12f), dp(12f), dp(10f), dp(12f))
            isClickable = true
        }
        val cover = ImageView(this).apply {
            setImageBitmap(EchoWidgetArt.generated(224f, "preview", dp(56f)))
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply {
                cornerRadius = dp(14f).toFloat()
            }
            clipToOutline = true
        }
        previewCard.addView(cover, LinearLayout.LayoutParams(dp(56f), dp(56f)))

        val textCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12f), 0, dp(8f), 0)
        }
        previewTitle = TextView(this).apply {
            text = "ECHO"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
            maxLines = 1
        }
        previewSubtitle = TextView(this).apply {
            text = getString(R.string.echo_widget_preview_subtitle)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
            maxLines = 1
        }
        textCol.addView(previewTitle)
        textCol.addView(previewSubtitle)
        previewCard.addView(textCol, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))

        previewPlay = ImageView(this).apply {
            setImageResource(R.drawable.echo_widget_ic_play)
            setPadding(dp(11f), dp(11f), dp(11f), dp(11f))
        }
        previewCard.addView(previewPlay, LinearLayout.LayoutParams(dp(42f), dp(42f)).apply {
            marginEnd = dp(4f)
        })
        previewNext = ImageView(this).apply {
            setImageResource(R.drawable.echo_widget_ic_next)
            setPadding(dp(9f), dp(9f), dp(9f), dp(9f))
        }
        previewCard.addView(previewNext, LinearLayout.LayoutParams(dp(40f), dp(40f)))

        previewHost.addView(
            previewCard,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER_HORIZONTAL or Gravity.TOP,
            ),
        )
        root.addView(
            previewHost,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP,
            ),
        )

        // Bottom Samsung-style settings sheet.
        val sheet = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20f), dp(20f), dp(20f), dp(24f))
            background = GradientDrawable().apply {
                setColor(sheetBg)
                cornerRadius = dp(26f).toFloat()
            }
            isClickable = true
        }

        val header = TextView(this).apply {
            text = getString(R.string.echo_widget_settings_title)
            setTextColor(sheetFg)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            setPadding(dp(2f), 0, 0, dp(14f))
        }
        sheet.addView(header)

        sheet.addView(sectionLabel(getString(R.string.echo_widget_bg_label), sheetFg2))
        sheet.addView(
            segmentRow(
                listOf(
                    EchoWidgetAppearance.BackgroundSolid to getString(R.string.echo_widget_bg_solid),
                    EchoWidgetAppearance.BackgroundTranslucent to getString(R.string.echo_widget_bg_translucent),
                    EchoWidgetAppearance.BackgroundTransparent to getString(R.string.echo_widget_bg_transparent),
                ),
                bgButtons,
            ) { selected ->
                appearance = appearance.copy(background = selected)
                refreshUi()
            },
        )

        sheet.addView(sectionLabel(getString(R.string.echo_widget_theme_label), sheetFg2).apply {
            setPadding(dp(2f), dp(16f), 0, dp(8f))
        })
        sheet.addView(
            segmentRow(
                listOf(
                    EchoWidgetAppearance.ThemeSystem to getString(R.string.echo_widget_theme_system),
                    EchoWidgetAppearance.ThemeLight to getString(R.string.echo_widget_theme_light),
                    EchoWidgetAppearance.ThemeDark to getString(R.string.echo_widget_theme_dark),
                ),
                themeButtons,
            ) { selected ->
                appearance = appearance.copy(theme = selected)
                refreshUi()
            },
        )

        val done = TextView(this).apply {
            text = getString(R.string.echo_widget_settings_done)
            gravity = Gravity.CENTER
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.create("sans-serif-medium", Typeface.BOLD)
            setTextColor(if (sysNight) 0xFF111114.toInt() else 0xFFFFFFFF.toInt())
            background = GradientDrawable().apply {
                setColor(if (sysNight) 0xFFF4F4F6.toInt() else 0xFF111114.toInt())
                cornerRadius = dp(14f).toFloat()
            }
            setPadding(0, dp(12f), 0, dp(12f))
            setOnClickListener { applyAndFinish() }
        }
        sheet.addView(
            done,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                topMargin = dp(20f)
            },
        )

        root.addView(
            sheet,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ).apply {
                setMargins(dp(12f), 0, dp(12f), dp(16f))
            },
        )
        return root
    }

    private fun sectionLabel(title: String, color: Int): TextView = TextView(this).apply {
        text = title
        setTextColor(color)
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
        setPadding(dp(2f), 0, 0, dp(8f))
    }

    private fun segmentRow(
        options: List<Pair<String, String>>,
        store: MutableMap<String, TextView>,
        onPick: (String) -> Unit,
    ): LinearLayout {
        val sysNight = systemNight()
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(4f), dp(4f), dp(4f), dp(4f))
            background = GradientDrawable().apply {
                setColor(if (sysNight) 0xFF282830.toInt() else 0xFFEEEEF2.toInt())
                cornerRadius = dp(14f).toFloat()
            }
        }
        options.forEach { (key, label) ->
            val btn = TextView(this).apply {
                text = label
                gravity = Gravity.CENTER
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f)
                typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
                setPadding(dp(8f), dp(10f), dp(8f), dp(10f))
                setOnClickListener { onPick(key) }
            }
            store[key] = btn
            container.addView(btn, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        }
        return container
    }

    private fun refreshUi() {
        val sysNight = systemNight()
        val activeBg = if (sysNight) 0xFF3E3E4A.toInt() else 0xFFFFFFFF.toInt()
        val activeFg = if (sysNight) 0xFFFFFFFF.toInt() else 0xFF111114.toInt()
        val idleFg = if (sysNight) 0xFFA6A6AE.toInt() else 0xFF5A5A63.toInt()

        fun styleSegments(map: Map<String, TextView>, selected: String) {
            map.forEach { (key, tv) ->
                val active = key == selected
                tv.setTextColor(if (active) activeFg else idleFg)
                tv.background = if (active) GradientDrawable().apply {
                    setColor(activeBg)
                    cornerRadius = dp(11f).toFloat()
                } else null
            }
        }
        styleSegments(bgButtons, appearance.background)
        styleSegments(themeButtons, appearance.theme)

        val dark = appearance.effectiveNight(sysNight)
        previewCard.setBackgroundResource(
            when {
                appearance.isTransparent -> R.drawable.echo_widget_bg_transparent
                appearance.isTranslucent ->
                    if (dark) R.drawable.echo_widget_bg_translucent_dark
                    else R.drawable.echo_widget_bg_translucent_light
                else ->
                    if (dark) R.drawable.echo_widget_bg_dark
                    else R.drawable.echo_widget_bg_light
            },
        )
        val fg = if (dark) EchoWidgetPalette.fg.dark else EchoWidgetPalette.fg.light
        val fg2 = when {
            appearance.isTransparent && dark -> 0xE0FFFFFF.toInt()
            appearance.isTransparent -> 0xCC111114.toInt()
            dark -> EchoWidgetPalette.fg2.dark
            else -> EchoWidgetPalette.fg2.light
        }
        previewTitle.setTextColor(fg)
        previewSubtitle.setTextColor(fg2)
        previewNext.setColorFilter(fg2)
        if (appearance.isTransparent) {
            previewPlay.setBackgroundResource(
                if (dark) R.drawable.echo_widget_play_bg_transparent_dark
                else R.drawable.echo_widget_play_bg_transparent_light,
            )
            previewPlay.setColorFilter(fg)
        } else {
            previewPlay.setBackgroundResource(
                if (dark) R.drawable.echo_widget_play_bg_dark
                else R.drawable.echo_widget_play_bg_light,
            )
            previewPlay.setColorFilter(if (dark) 0xFF111114.toInt() else 0xFFFFFFFF.toInt())
        }
    }

    private fun applyAndFinish() {
        EchoWidgetRuntime.get(this).setAppearance(appearance, notifyApp = true)
        if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) {
            setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
        } else {
            setResult(RESULT_OK)
        }
        finish()
    }
}
