-keep class com.perz3us.keystone.MainActivity { *; }
-keep class io.flutter.plugins.GeneratedPluginRegistrant { *; }

# Plugins are created reflectively by the registrant
-keep class * implements io.flutter.embedding.engine.plugins.FlutterPlugin { public <init>(); }
-keep class * implements io.flutter.embedding.engine.plugins.activity.ActivityAware { public <init>(); }

-keepclasseswithmembernames class * { native <methods>; }
-keep @androidx.annotation.Keep class * { *; }
-keepclassmembers class * { @androidx.annotation.Keep *; }

-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod, Exceptions
-keepattributes SourceFile, LineNumberTable
-renamesourcefileattribute SourceFile

-repackageclasses 'a'
-allowaccessmodification

-dontwarn io.flutter.embedding.**
-dontwarn io.flutter.plugins.**
-dontwarn androidx.window.**
-dontwarn androidx.core.**
-dontwarn androidx.security.**

-assumenosideeffects class android.util.Log {
    public static *** v(...);
    public static *** d(...);
    public static *** i(...);
}
