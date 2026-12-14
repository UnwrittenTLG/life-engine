# The SDKs

One Zig core, one frozen C ABI, thin bindings over it. A host in Swift, Kotlin
or TypeScript runs the simulation with no Zig toolchain: the compiled core
ships as an opaque artifact inside the package.

| SDK | What it is | The artifact |
|---|---|---|
| [c](c/) | The header and the static library | `zig-out/lib/liblife.a` plus `include/life.h` |
| [swift](swift/) | A SwiftPM package over the header | the static library, for macOS and iOS |
| [kotlin](kotlin/) | A Kotlin wrapper over a JNI layer with no logic | the shared library, per Android ABI |
| [ts](ts/) | A typed surface over the same core as wasm | `life.wasm`, from wasm32-freestanding |

`zig build targets` cross-compiles the core for every one of them.

## What every binding does the same way

The first call is the version check, and a major mismatch means stop. Q16.16 in
the unit interval, so 65536 is one. Money in whole cents. Time in minutes since
1900-01-01, advanced by the host. Every mutating call is
simulation-thread-only. A snapshot is bytes and the host owns the file.

## Words

A binding does not write any. The core selects the topic and the register and
composes the sentence; the binding passes a buffer and reads the bytes back. A
host with its own authored lines keys them on the same line id and ignores the
built-in text, which is a choice rather than a gap in the engine.

## What a binding may not do

Decide anything. If a binding computes a rule, prices a wage, or chooses a
line, that rule belongs in the core and the binding is a defect. A binding owns
the handle, marshals plain old data, and turns a status into whatever its
language calls an error.
