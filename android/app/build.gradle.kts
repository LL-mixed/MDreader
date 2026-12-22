import java.io.File
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.ksp)
}

// Optional release-signing credentials. Kept out of version control in
// local.properties (gitignored). When absent, release builds are unsigned.
val localProperties = Properties().apply {
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

// Stage only the two notices. The repository root must never be an asset directory.
val noticeAssetsDir = layout.buildDirectory.dir("generated/noticeAssets")
val noticeAssets = tasks.register<Sync>("syncNoticeAssets") {
    val repo = rootProject.projectDir.parentFile
    for (name in listOf("LICENSE", "THIRD_PARTY_NOTICES.md")) {
        val source = repo.resolve(name)
        inputs.file(source)
        from(source)
    }
    into(noticeAssetsDir)
}
tasks.named("preBuild") { dependsOn(noticeAssets) }

android {
    namespace = "com.mdreader"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.mdreader"
        minSdk = 24
        targetSdk = 34
        versionCode = 1
        versionName = "0.1.0"

        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        vectorDrawables {
            useSupportLibrary = true
        }
    }

    signingConfigs {
        create("release") {
            localProperties.getProperty("mdreader.storeFile")?.let { path ->
                storeFile = File(path)
                storePassword = localProperties.getProperty("mdreader.storePassword")
                keyAlias = localProperties.getProperty("mdreader.keyAlias")
                keyPassword = localProperties.getProperty("mdreader.keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
        }
        release {
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            val releaseSigning = signingConfigs.getByName("release")
            if (releaseSigning.storeFile != null) {
                signingConfig = releaseSigning
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
    }
    composeOptions {
        kotlinCompilerExtensionVersion = libs.versions.composeCompiler.get()
    }
    sourceSets {
        getByName("main") {
            assets.srcDir(rootProject.projectDir.parentFile.resolve("shared"))
            assets.srcDir(noticeAssetsDir)
        }
        getByName("test") {
            resources.srcDir(rootProject.projectDir.parentFile.resolve("shared/specs"))
        }
    }
    packaging {
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.activity.compose)

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons.extended)
    implementation(libs.androidx.navigation.compose)

    implementation(libs.androidx.room.runtime)
    implementation(libs.androidx.room.ktx)
    ksp(libs.androidx.room.compiler)

    implementation(libs.io.coil.compose)
    implementation(libs.kotlinx.coroutines.android)

    debugImplementation(libs.androidx.compose.ui.tooling)

    testImplementation(libs.junit)
    testImplementation("org.json:json:20240303")
}
