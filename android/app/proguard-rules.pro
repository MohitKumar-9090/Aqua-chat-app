# Flutter ProGuard Rules
# Keep Flutter classes and native methods
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep Firebase / Google Play Services classes
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }

# Keep WebRTC native classes and methods to prevent crashes during RTC calls
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**

# Keep model classes to prevent serialisation issues
-keep class com.aquachat.models.** { *; }
