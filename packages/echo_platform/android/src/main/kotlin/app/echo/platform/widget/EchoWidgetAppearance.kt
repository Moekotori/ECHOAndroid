package app.echo.platform.widget

import android.content.Context

/**
 * Widget background and colour scheme preference, modelled after Samsung Music's
 * solid / translucent / transparent background and system / light / dark tone controls.
 */
internal data class EchoWidgetAppearance(
    val background: String = BackgroundSolid,
    val theme: String = ThemeSystem,
) {
    val isTranslucent: Boolean get() = background == BackgroundTranslucent
    val isTransparent: Boolean get() = background == BackgroundTransparent
    val isSolid: Boolean get() = !isTranslucent && !isTransparent

    fun effectiveNight(systemNight: Boolean): Boolean = when (theme) {
        ThemeDark -> true
        ThemeLight -> false
        else -> systemNight
    }

    companion object {
        const val BackgroundSolid = "solid"
        const val BackgroundTranslucent = "translucent"
        const val BackgroundTransparent = "transparent"

        const val ThemeSystem = "system"
        const val ThemeLight = "light"
        const val ThemeDark = "dark"

        private const val PrefsName = "echo_widget_prefs"
        private const val KeyBackground = "background"
        private const val KeyTheme = "theme"
        private const val KeyEditedByWidget = "edited_by_widget"

        fun normalizeBackground(value: String?): String = when (value) {
            BackgroundTranslucent, BackgroundTransparent -> value
            else -> BackgroundSolid
        }

        fun normalizeTheme(value: String?): String = when (value) {
            ThemeLight, ThemeDark -> value
            else -> ThemeSystem
        }

        fun load(context: Context): EchoWidgetAppearance {
            val prefs = context.applicationContext.getSharedPreferences(PrefsName, Context.MODE_PRIVATE)
            return EchoWidgetAppearance(
                background = normalizeBackground(prefs.getString(KeyBackground, BackgroundSolid)),
                theme = normalizeTheme(prefs.getString(KeyTheme, ThemeSystem)),
            )
        }

        fun isEditedByWidget(context: Context): Boolean =
            context.applicationContext.getSharedPreferences(PrefsName, Context.MODE_PRIVATE)
                .getBoolean(KeyEditedByWidget, false)

        fun save(context: Context, appearance: EchoWidgetAppearance, editedByWidget: Boolean = false) {
            context.applicationContext.getSharedPreferences(PrefsName, Context.MODE_PRIVATE)
                .edit()
                .putString(KeyBackground, normalizeBackground(appearance.background))
                .putString(KeyTheme, normalizeTheme(appearance.theme))
                .putBoolean(KeyEditedByWidget, editedByWidget)
                .apply()
        }
    }
}
