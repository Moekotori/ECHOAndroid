-keep class moe.ouom.neriplayer.core.player.lyrics.align.engine.LyricAlignNativeBridge { *; }

# ExecuTorch uses fbjni to register native methods and construct HybridData
# from C++. fbjni 0.7.0 ships no consumer rules for these JNI entry points.
-keep class com.facebook.jni.** { *; }
