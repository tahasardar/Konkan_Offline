plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
    namespace = "com.konkan.cardroom"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.konkan.cardroom"
        minSdk = 26
        targetSdk = 36
        versionCode = 12
        versionName = "1.2.8"
        testInstrumentationRunner = "android.test.InstrumentationTestRunner"
    }
    buildTypes {
        release { isMinifyEnabled = false; signingConfig = signingConfigs.getByName("debug") }
    }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
    testOptions { unitTests.isReturnDefaultValues = true }
}
dependencies { testImplementation("junit:junit:4.13.2") }
