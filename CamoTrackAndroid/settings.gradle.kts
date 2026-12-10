pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    // PREFER_PROJECT: the Kotlin/JS plugin adds Node and Yarn download repos to the root project (:web)
    repositoriesMode.set(RepositoriesMode.PREFER_PROJECT)
    repositories { google(); mavenCentral() }
}
rootProject.name = "CamoTrack"
include(":app", ":core", ":web")
