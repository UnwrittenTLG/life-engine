# The Kotlin SDK

A Kotlin wrapper over a JNI layer that carries no logic. There is nothing to
install and nothing to publish.

```
zig build jni -Djava-home="$(/usr/libexec/java_home)"   # zig-out/jni/liblife.dylib
kotlinc src/main/kotlin/engine/life/Life.kt src/test/kotlin/Host.kt \
  -include-runtime -d host.jar
java -Djava.library.path=../../zig-out/jni -jar host.jar
```

`Host.kt` is a real host rather than a test. It opens a world, lives thirty
years, reads every view back, begins a second life outside the setting, and
runs the parity walk every other binding runs.

## On Android

`zig build targets` cross-compiles the engine for `aarch64-linux-android` and
`x86_64-linux-android`. Build the JNI layer against the NDK for each ABI and
package the result under `src/main/jniLibs/<abi>/liblife.so`; the Gradle build
here picks those up as resources. The Kotlin and the JNI source are the same on
Android as on the JVM.

## Why the native layer returns arrays

Every native function hands back a flat `LongArray` of primitives and nothing
else, so the C knows no Kotlin type at all and the field mapping lives in
`Life.kt` where the compiler checks it. Constructing data classes from C would
put thirty field names in a place nothing type-checks them.

The label functions and `lineText` are static on `World`, which is where
`@JvmStatic` in a companion actually puts a native method, so the JNI symbols
are `Java_engine_life_World_*` rather than `..._00024Companion_*`.

## What it does not do

Decide anything. A rule here would be a rule in the wrong place.
