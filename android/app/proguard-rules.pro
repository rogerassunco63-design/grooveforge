# ONNX Runtime's native code looks its Java classes up by name.
-keep class ai.onnxruntime.** { *; }

# Called from native_audio/stem_network.
-keep class com.grooveforge.grooveforge.StemSeparator { boolean onWindow(int, int); }
