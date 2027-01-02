// Adapted for ECHO (2027-01-02). See third_party/neri/README.md for changes.
package moe.ouom.neriplayer.lyrics.align

/** 一行里每个字唱的时间，按音频的时间轴，单位毫秒；[unitEnds] 是各个字在原文里的终点 */
class AlignedLyricLine(
    val entryIndex: Int,
    val unitEnds: IntArray,
    val startMs: IntArray,
    val endMs: IntArray,
    /** 准到可以逐字显示 */
    val trusted: Boolean
)

class LyricAlignment(
    val lines: List<AlignedLyricLine>,
    /** 歌词自带的时间加上它才是唱的时间；没有自带时间或看不出规律时为空 */
    val offsetMs: Int?,
    /** 歌词原本有没有行时间 */
    val timed: Boolean
) {
    val trustedLines: Int get() = lines.count { it.trusted }

    /** 歌词是不是这首歌的，对齐时已经判断过；这里只排除零星几行碰巧对上的情况 */
    val usable: Boolean get() = trustedLines > 0 && trustedLines >= lines.size * MIN_TRUSTED_SHARE

    /** 知道什么时候唱的行。没有时间戳的歌词里，不够准到逐字显示的行，对齐的位置也比平均分布准得多 */
    internal val placedLines: Map<Int, AlignedLyricLine>
        get() = lines.filter { it.trusted || (!timed && it.startMs.first() >= 0) }.associateBy { it.entryIndex }

    private companion object {
        const val MIN_TRUSTED_SHARE = 0.1f
    }
}
