allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// ar_flutter_plugin_plus calls `kotlin { jvmToolchain(17) }`, which fails on
// machines without a JDK 17 installed. Compile it with the JDK Gradle runs on
// instead; its compileOptions/jvmTarget still produce Java 17 bytecode.
subprojects {
    if (name == "ar_flutter_plugin_plus") {
        afterEvaluate {
            extensions.findByType<JavaPluginExtension>()?.toolchain?.languageVersion?.set(
                JavaLanguageVersion.of(JavaVersion.current().majorVersion),
            )
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
