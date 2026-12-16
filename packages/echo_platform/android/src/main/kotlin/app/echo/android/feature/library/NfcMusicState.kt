package app.echo.android.feature.library

enum class NfcMusicPhase { Waiting, Working, Overwrite, Verify, Success, Missing, Choosing, Bound, Error, Disabled, LaunchBlocked, Unsupported }
enum class NfcMusicProblem { ReadOnly, TooSmall, Unsupported, Changed, Disconnected, Storage, Load, Empty }
data class NfcMusicChoice(val mediaId: String, val label: String, val album: Boolean, val detail: String = "")
data class NfcMusicUiState(
    val phase: NfcMusicPhase,
    val label: String = "",
    val query: String = "",
    val choices: List<NfcMusicChoice> = emptyList(),
    val loading: Boolean = false,
    val problem: NfcMusicProblem? = null,
)
