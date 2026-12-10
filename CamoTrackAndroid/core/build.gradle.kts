// The tracking rules (GameTracker, the data models, sync), shared by the
// Android app (jvm) and the web tracker (js). Nothing here may use Android
// or Java APIs outside src/jvmMain.
plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("org.jetbrains.kotlin.plugin.serialization")
}

kotlin {
    jvm {
        compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
    }
    js {
        browser()
        // The transfer packing is tested under Node (CompressionStream, as in browsers)
        nodejs()
        binaries.library()
    }
    sourceSets {
        jsTest.dependencies {
            implementation(kotlin("test"))
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
        }
        commonMain.dependencies {
            api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
            api("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.9.0")
            api("org.jetbrains.kotlinx:kotlinx-datetime:0.6.1")
        }
    }
}
