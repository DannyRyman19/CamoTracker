plugins {
    // AGP 9 compiles the app's Kotlin itself (built-in Kotlin), so there is no
    // kotlin-android plugin; the Kotlin plugins below set the Kotlin version it uses.
    // AGP 9 is what Play's "R8 optimization" recommendation asks for.
    id("com.android.application") version "9.5.3" apply false
    id("org.jetbrains.kotlin.multiplatform") version "2.3.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.21" apply false
    id("org.jetbrains.kotlin.plugin.serialization") version "2.3.21" apply false
    id("com.google.gms.google-services") version "4.4.4" apply false
}
