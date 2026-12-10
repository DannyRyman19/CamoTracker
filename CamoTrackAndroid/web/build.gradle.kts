// The web tracker (camo-track.app/track/): the shared tracking rules in :core
// behind a plain DOM page. `./gradlew :web:jsBrowserDevelopmentRun` serves it
// locally; tools/build_web.sh builds it into the camo-track-site repo.
plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("org.jetbrains.kotlin.plugin.serialization")
}

kotlin {
    js {
        browser {
            commonWebpackConfig { outputFileName = "track.js" }
        }
        binaries.executable()
    }
    sourceSets {
        jsMain.dependencies {
            implementation(project(":core"))
        }
    }
}

// The game list and the app's strings, served beside the page (data/, strings/)
val webData by tasks.registering(Sync::class) {
    from(rootDir.resolve("../MW4CamoTracker/Resources/games.json")) { into("data") }
    from(rootDir.resolve("app/src/main/assets/strings")) { into("strings") }
    // The apps' drawings (tabs, modes, weapon classes) and display faces
    from(rootDir.resolve("app/src/main/res/drawable-nodpi")) {
        include("glyph_tab_*.png", "glyph_mode_*.png", "glyph_class_*.png")
        into("glyphs")
    }
    from(rootDir.resolve("app/src/main/res/font")) { include("*.ttf"); into("fonts") }
    into(layout.buildDirectory.dir("generated/webdata"))
}
kotlin.sourceSets.named("jsMain") { resources.srcDir(webData) }
