import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "chat.liuxin.mission_book"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    packaging {
        jniLibs {
            // PRoot is executed from nativeLibraryDir and its loader resolves beside it.
            useLegacyPackaging = true
            // 正式发布只分发 arm64；插件原生库默认携带全部 ABI，会额外增加约 65 MB。
            if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
                excludes += listOf("lib/x86_64/**", "lib/armeabi-v7a/**", "lib/x86/**")
            }
        }
    }

    androidResources {
        // 内置 rootfs 归档本身已是 gzip，避免 aapt 二次压缩拖慢安装与读取。
        noCompress += "bin"
    }
    providers.environmentVariable("MISSIONBOOK_OFFLINE_ASSETS").orNull?.let { directory ->
        require(file(directory).resolve("speech/sensevoice/model.int8.onnx").isFile) {
            "MISSIONBOOK_OFFLINE_ASSETS 缺少 SenseVoice 模型"
        }
        sourceSets.getByName("main").assets.srcDir(directory)
        androidResources.noCompress += "onnx"
    }

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "chat.liuxin.mission_book"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        // Android 10+ 限制高 targetSdk 应用执行私有目录中的 Linux guest 文件。
        // PRoot 需要在应用私有目录运行解压后的 Node 与工具链。
        targetSdk = 28
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 本地客户端超级岛鉴权；未配置时保留普通通知，不使用示例 App ID。
        manifestPlaceholders["xiaomiAppId"] = providers.gradleProperty("xiaomiAppId").orElse("").get()
        // 当前各构建类型均使用 debug 证书；改用正式签名时一并改为 false。
        manifestPlaceholders["xiaomiBuildTypeDebug"] = providers.gradleProperty("xiaomiBuildTypeDebug").orElse("true").get()
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    lint {
        // targetSdk 28 is intentional: Android 10+ blocks executing PRoot guest
        // binaries from the app's private directory at higher target levels.
        // AGP treats the resulting expired-target warning as fatal for release.
        checkReleaseBuilds = false
        abortOnError = false
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("io.noties.markwon:core:4.6.2")
    implementation("io.noties.markwon:ext-tables:4.6.2")
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Flutter 生成的 GeneratedPluginRegistrant 会注册 dev 依赖 integration_test；
    // AGP 9 的 release 构建不把 dev 插件加入类路径，缺它时 compileReleaseJavaWithJavac 失败。
    implementation(project(":integration_test"))
    // 纯 Kotlin 规划器与几何逻辑用 JVM 单测回归；不冒充 Android View / 设备验收。
    testImplementation("junit:junit:4.12")
}

flutter {
    source = "../.."
}
