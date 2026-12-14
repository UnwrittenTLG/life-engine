# The SDKs

One Zig core, one frozen C ABI, thin bindings over it. A host in Swift, Kotlin
or TypeScript runs the simulation with no Zig toolchain: the compiled core
ships as an opaque artifact inside the package.

| SDK | What it is | The artifact | Built by |
|---|---|---|---|
| [c](c/) | The header and the static library | `zig-out/lib/liblife.a` plus `include/life.h` | `zig build` |
| [swift](swift/) | A SwiftPM package over the header | the static library, for macOS and iOS | `zig build targets` |
| [kotlin](kotlin/) | A Kotlin wrapper over a JNI layer with no logic | `zig-out/jni/liblife.dylib`, and a `.so` per Android ABI | `zig build jni` |
| [ts](ts/) | A typed surface over the same core as wasm | `zig-out/wasm/life.wasm` | `zig build wasm` |

Nothing here is published to a registry. A host points at the directory.

## Proving it

`zig build sdk` builds every binding and runs a real host on each: it opens a
world, lives thirty years, reads every view back, and begins a second life
outside the setting. A binding that compiles is not a binding that works.

Each host then runs the same parity walk, which is one world, one life, ten
years of days and one digest, and the check fails unless every binding reports
the same digest. Reading the same world through four languages is the only way
to find out which one is wrong.

A toolchain that is not installed is reported and skipped. A toolchain that is
installed and fails is a failure.

## What every binding does the same way

The first call is the version check, and a major mismatch means stop. Q16.16 in
the unit interval, so 65536 is one. Money in whole cents. Time in minutes since
1900-01-01, advanced by the host. Every mutating call is
simulation-thread-only. A snapshot is bytes and the host owns the file. A zero
in a description struct means the default the header documents beside the
field, so the defaults live in the engine and no binding restates them.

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
