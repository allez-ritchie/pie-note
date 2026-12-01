pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    // 版本与 Flutter 3.50 的官方模板一致（见 flutter_tools 的
    // templateAndroidGradlePluginVersion / templateKotlinGradlePluginVersion）：
    // Flutter 3.50 要求 Gradle >= 9.3.1，旧的 AGP 8.x 无法在该 Gradle 上运行。
    id("com.android.application") version "9.3.1" apply false
    // 注意：`android.newDsl=false`（见 gradle.properties）时 AGP 仍走旧 DSL，
    // 因此 app/build.gradle.kts 里的 `android {}` / `kotlin {}` 写法保持传统形式。
    // KGP 必须 >= 2.4.20：低于该版本 Flutter 3.50 会给出「soon be dropped」告警。
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")
