plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

import com.android.build.api.variant.FilterConfiguration
import java.io.FileInputStream
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.class2data.class2data"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    defaultConfig {
        applicationId = "com.class2data.class2data"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appName"] = "课小记"
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            manifestPlaceholders["appName"] = "课小记 Debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

flutter {
    source = "../.."
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

// Android Release 自动构建号规则（9 位整数）：
//   第 1~6 位：年月日 (YYMMDD)
//   第 7~8 位：当天第几次打包 (01~99)
//   第 9 位：CPU 架构码（1=armeabi-v7a, 2=arm64-v8a, 4=x86_64, 0=通用胖包/AAB）
// 放在 app 的 androidComponents.onVariants 中，确保在 FlutterPlugin 默认的
// (abi * 1000 + base) 计算之后执行并覆盖最终 versionCode。
val abiVersionDigitMap = mapOf(
    "armeabi-v7a" to 1,
    "arm64-v8a" to 2,
    "x86_64" to 4,
)

val targetPlatformDigitMap = mapOf(
    "android-arm" to 1,
    "android-arm64" to 2,
    "android-x64" to 4,
)

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        val rawBase8 = providers.gradleProperty("autoBuildCodeBase").orNull?.trim()
        val base8: Int = if (!rawBase8.isNullOrEmpty()) {
            require(rawBase8.matches(Regex("^\\d{8}$"))) {
                "autoBuildCodeBase 必须是 8 位数字 (YYMMDDNN)，当前值: $rawBase8"
            }
            val seq = rawBase8.substring(6, 8).toInt()
            require(seq in 1..99) {
                "autoBuildCodeBase 的第 7~8 位（当天次数）必须在 01..99 之间，当前值: $rawBase8"
            }
            rawBase8.toInt()
        } else {
            val buildDate = providers.gradleProperty("buildDate").orNull?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?: LocalDate.now().format(DateTimeFormatter.ofPattern("yyMMdd"))
            require(buildDate.matches(Regex("^\\d{6}$"))) {
                "buildDate 必须是 6 位数字 (YYMMDD)，当前值: $buildDate"
            }
            val buildSeq = providers.gradleProperty("buildSeq").orNull?.trim()
                ?.takeIf { it.isNotEmpty() }
                ?.toInt()
                ?: 1
            require(buildSeq in 1..99) {
                "buildSeq 必须在 1..99 之间，当前值: $buildSeq"
            }
            buildDate.toInt() * 100 + buildSeq
        }

        val targetPlatforms = providers.gradleProperty("target-platform").orNull
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            .orEmpty()
        val fallbackAbiDigit = if (targetPlatforms.size == 1) {
            targetPlatformDigitMap[targetPlatforms.first()] ?: 0
        } else {
            0
        }

        variant.outputs.forEach { output ->
            val abiName = output.filters
                .find { it.filterType == FilterConfiguration.FilterType.ABI }
                ?.identifier
            val abiDigit = if (abiName != null) {
                abiVersionDigitMap[abiName]
                    ?: error("未知的 Android ABI: $abiName，无法映射第 9 位架构码")
            } else {
                fallbackAbiDigit
            }
            output.versionCode.set(base8 * 10 + abiDigit)
        }
    }
}
