# Flutter & platform channel classes
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.nachna.nachna.** { *; }

# Keep Gson/JSON serialization models if used by plugins
-keepattributes Signature
-keepattributes *Annotation*
# Optional Flutter Play Store deferred components (not used)
-dontwarn com.google.android.play.core.**
-dontwarn com.google.errorprone.annotations.**
