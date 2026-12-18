allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

subprojects {
    if (name != "app") {
        plugins.withId("com.android.library") {
            val androidComponents = extensions.getByType(
                com.android.build.api.variant.LibraryAndroidComponentsExtension::class.java
            )
            androidComponents.finalizeDsl { androidExt ->
                val appCompileSdk = rootProject.project(":app").extensions
                    .findByType(com.android.build.api.dsl.ApplicationExtension::class.java)?.compileSdk
                if (appCompileSdk != null && (androidExt.compileSdk ?: 0) < appCompileSdk) {
                    androidExt.compileSdk = appCompileSdk
                }
            }
            plugins.withId("org.jetbrains.kotlin.android") {
                afterEvaluate {
                    val androidExt = extensions.getByType(com.android.build.api.dsl.LibraryExtension::class.java)
                    tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile::class.java).configureEach {
                        compilerOptions.jvmTarget.set(provider {
                            org.jetbrains.kotlin.gradle.dsl.JvmTarget.fromTarget(
                                androidExt.compileOptions.targetCompatibility.toString()
                            )
                        })
                    }
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
