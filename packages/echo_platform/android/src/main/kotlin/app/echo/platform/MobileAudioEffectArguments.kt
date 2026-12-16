package app.echo.platform

import app.echo.android.model.playback.EchoChannelBalance
import app.echo.android.model.playback.EchoChannelBalanceMonoMode
import app.echo.android.model.playback.EchoChannelBalanceState
import app.echo.android.model.playback.EchoMsebParameter
import app.echo.android.model.playback.EchoMsebState

internal fun mobileChannelRouting(balance: Float, routing: Map<*, *>?): EchoChannelBalanceState {
    if (routing == null) return EchoChannelBalanceState(enabled = balance != 0f, balance = balance)

    val left = requireNotNull(routing["left"] as? Map<*, *>)
    val right = requireNotNull(routing["right"] as? Map<*, *>)
    val gainRange = EchoChannelBalance.MinGainDb..EchoChannelBalance.MaxGainDb
    val delayRange = EchoChannelBalance.MinDelayMs..EchoChannelBalance.MaxDelayMs
    val state = EchoChannelBalanceState(
        balance = balance,
        leftGainDb = left.number("gainDb", gainRange),
        rightGainDb = right.number("gainDb", gainRange),
        swapLeftRight = routing.flag("swap"),
        monoMode = EchoChannelBalanceMonoMode.entries.firstOrNull { it.id == routing["mode"] }
            ?: throw IllegalArgumentException("Unknown channel mode"),
        constantPower = routing.flag("constantPower"),
        invertLeft = left.flag("invert"),
        invertRight = right.flag("invert"),
        leftBandGainsDb = left.tone(),
        rightBandGainsDb = right.tone(),
        leftDelayMs = left.number("delayMs", delayRange),
        rightDelayMs = right.number("delayMs", delayRange),
    )
    return state.copy(enabled = routing.flag("enabled") && state.affectsSignal)
}

internal fun mobileMseb(values: List<*>?): EchoMsebState = if (values == null) EchoMsebState() else {
    require(values.size == EchoMsebParameter.entries.size)
    EchoMsebState(enabled = true, values = values.map { bounded(it, -100f..100f) })
}

internal fun Map<*, *>.number(key: String, range: ClosedFloatingPointRange<Float>): Float =
    bounded(this[key], range)

private fun Map<*, *>.flag(key: String): Boolean = requireNotNull(this[key] as? Boolean)

private fun Map<*, *>.tone(): List<Float> {
    val gains = requireNotNull(this["toneDb"] as? List<*>)
    require(gains.size == EchoChannelBalance.BandCount)
    val range = EchoChannelBalance.MinBandGainDb..EchoChannelBalance.MaxBandGainDb
    return gains.map { bounded(it, range) }
}

private fun bounded(value: Any?, range: ClosedFloatingPointRange<Float>): Float =
    requireNotNull(value as? Number).toFloat().also { require(it in range) }
