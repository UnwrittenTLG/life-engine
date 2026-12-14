# The Swift SDK

A SwiftPM package over the same C ABI. There is nothing to install and nothing
to publish: point a host at this directory.

```
zig build                                              # zig-out/lib/liblife.a
swift build --disable-index-store -Xlinker -L../../zig-out/lib
./.build/debug/life-host
```

`life-host` is a real host rather than a test. It opens a world, lives thirty
years, reads every view back, begins a second life outside the setting, and
runs the parity walk every other binding runs.

## Adding it to an app

```swift
.package(path: "../life-engine/sdk/swift")
```

and pass the library's directory to the linker. `zig build targets` produces
the same static library for macOS and iOS, so a device build links the one
built for `aarch64-ios`.

## What the binding is

`World` owns the handle and destroys it in `deinit`. An opaque C type imports
as a pointer with no nameable pointee, so the handle is an `OpaquePointer` the
whole way through. Every status becomes a `LifeError`. The views come back as
the C structs themselves, because renaming thirty fields in Swift would be a
second place for them to drift.

`Unit` wraps Q16.16 and offers `fraction` and `percent` for display only.
Nothing in the engine branches on a float.

`Label` holds the static strings, including `Label.line`, which asks the engine
for the words it composed for a line address.

## What it does not do

Decide anything. A rule here would be a rule in the wrong place.
