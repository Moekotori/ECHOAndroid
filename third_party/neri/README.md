# NeriPlayer 逐字对齐

作者 cwuom / ouom 与上游贡献者。ECHO 采用上游的 GPL-3.0 选项，保留原命名空间及 [GPL 原文](licenses/core-LICENSE)。

- [NeriPlayer-Core 786d1bba](https://github.com/cwuom/NeriPlayer-Core/tree/786d1bba276262828202db279e3e4603310f6663/native) 的 lyricalign 和 vocalsep 中的 FFT 源文件位于 native/，未引入人声分离模型。
- [NeriPlayer 50813a6c](https://github.com/cwuom/NeriPlayer/tree/50813a6c15a200748a44f65017f9dcc2c708425a/modules) 的 modules/native/src/main/cpp/lyricalign/neri_lyricalign_jni.cpp 位于 native/。modules/lyrics 与 modules/playback/runtime 的逐字分词、读音表、语言选择和 JNI 桥位于 [Android Kotlin 源码](../../packages/echo_platform/android/src/main/kotlin/moe/ouom/neriplayer)。2027-01-02 适配了库名和日志，精简了 LyricAlignment 结果类和 LyricAlignPlan 输入。ECHO 已将和声、译文与主唱分开，按传入的主唱索引对齐。推理、解码接线、下载和歌词合并由 ECHO 实现。
- Android 使用 Maven Central 的 org.pytorch:executorch-android:1.5.1，见 [BSD 许可](licenses/ET-LICENSE)。
- [NeriPlayer NLA v3](https://github.com/cwuom/NeriPlayer/releases/tag/lyric-alignment-v3) 的 nla-t-v3.pte 和 nla-c-v3.pte 由 cwuom 训练，原样下载，仅限非商业用途，[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)。读音表 nla-pron-v3.bin 另适用各词典的授权。见[上游完整声明](licenses/NOTICE)及[训练数据署名表](https://github.com/cwuom/NeriPlayer/releases/download/lyric-alignment-v3/nla-v3-training-data.csv)。模型和读音表不随仓库或 APK 分发。此功能不依赖赞助或购买。改变使用目的或分发方式前须重新核对授权。
- [技术文档](https://github.com/cwuom/NeriPlayer/blob/50813a6c15a200748a44f65017f9dcc2c708425a/docs/research/lyrics-alignment.md)和[研究仓库](https://github.com/cwuom/neri-lyric-alignment)。
