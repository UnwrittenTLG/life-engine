// The Kotlin binding. The native library is the one `zig build targets`
// produces for each android ABI; this packages it and the Kotlin wrapper over
// it. The JNI layer carries no logic.
plugins {
    kotlin("jvm") version "2.1.0"
}

repositories { mavenCentral() }

kotlin { jvmToolchain(17) }

// Where the engine's own build drops the per ABI artifacts. A host that
// vendors the engine points this at its own build output.
val jniLibs = layout.projectDirectory.dir("src/main/jniLibs")

tasks.register<Exec>("buildEngine") {
    description = "Cross compile the engine for every android ABI"
    workingDir = rootDir.resolve("../..")
    commandLine("zig", "build", "targets")
}

tasks.named("compileKotlin") { dependsOn("buildEngine") }

sourceSets["main"].resources.srcDir(jniLibs)
