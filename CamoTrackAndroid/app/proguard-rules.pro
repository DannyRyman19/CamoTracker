# kotlinx.serialization: keep the generated serializers of the @Serializable models
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.**
-keepclassmembers class kotlinx.serialization.json.** { *** Companion; }
-keepclasseswithmembers class kotlinx.serialization.json.** { kotlinx.serialization.KSerializer serializer(...); }
-keep,includedescriptorclasses class app.camotrack.android.**$$serializer { *; }
-keepclassmembers class app.camotrack.android.** { *** Companion; }
-keepclasseswithmembers class app.camotrack.android.** { kotlinx.serialization.KSerializer serializer(...); }

# LevelPlay and its networks ship their own consumer rules; these cover reflection they document
-keep class com.unity3d.mediation.** { *; }
-keep class com.ironsource.** { *; }
-dontwarn com.ironsource.**
-dontwarn com.unity3d.**

# Play's edge-to-edge check looks for a call to androidx.activity.EdgeToEdge.enable
# (Kotlin's enableEdgeToEdge) in the shipped code. R8 renamed it (c.p.a in 1.0.6),
# so Play warned "Edge-to-edge may not display for all users" though both
# activities call it. Keep its name so the check can see it.
-keep class androidx.activity.EdgeToEdge {
    public static void enable(...);
}

# Firebase and ML Kit create their ComponentRegistrars by reflection (no-arg
# constructor). AGP 9's strict full mode (android.r8.strictFullModeForKeepRules)
# no longer keeps that constructor from the libraries' own `-keep class` rules,
# so 9 of the 15 registrars were dropped ("Invalid component registrar"),
# including ML Kit's text recognition behind "Read my stash".
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
