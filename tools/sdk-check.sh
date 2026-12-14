#!/usr/bin/env bash
# Every binding, built and run. A binding that compiles is not a binding that
# works, so each of these opens a world, lives a life and reads the views back.
# A toolchain that is not installed is reported and skipped; a toolchain that
# is installed and fails is a failure.
set -u
cd "$(dirname "$0")/.." || exit 1

failures=0
skipped=0
digests=""

say() { printf '%s\n' "$1"; }

# The same seed lived the same way is the same world, whatever language asked.
# Each host prints its digest and they all have to agree.
note_digest() {
  line=$(printf '%s' "$1" | grep 'digest ' | tail -1)
  if [ -n "$line" ]; then
    digests="$digests$2=${line##*digest }
"
  fi
}

fail() {
  say "  FAIL $1"
  failures=$((failures + 1))
}

skip() {
  say "  skipped: $1"
  skipped=$((skipped + 1))
}

say "sdk check"

# C. The header and the library, exercised by a real C host.
if ! zig build c-abi > /dev/null 2>&1; then
  fail "the C host"
else
  say "  c: a C host compiled against the header and ran"
fi

# The artifacts every other binding needs.
zig build > /dev/null 2>&1 || fail "the static library"
zig build wasm > /dev/null 2>&1 || fail "the wasm module"

# Swift. Built and run, with the index store off because it is enormous and
# proves nothing.
if command -v swift > /dev/null 2>&1; then
  if (cd sdk/swift && swift build --disable-index-store -Xlinker -L../../zig-out/lib > /dev/null 2>&1); then
    if out=$(./sdk/swift/.build/debug/life-host 2>&1); then
      say "  swift: $(printf '%s' "$out" | tail -1)"
      note_digest "$out" swift
    else
      printf '%s\n' "$out"
      fail "the swift host"
    fi
  else
    fail "the swift build"
  fi
else
  skip "swift is not installed"
fi

# Kotlin on the JVM. The same JNI layer Android loads, built for the host.
if command -v kotlinc > /dev/null 2>&1 && command -v java > /dev/null 2>&1; then
  home=$(/usr/libexec/java_home 2>/dev/null || printf '%s' "${JAVA_HOME:-}")
  if [ -z "$home" ]; then
    skip "no JDK for the JNI headers"
  elif ! zig build jni "-Djava-home=$home" > /dev/null 2>&1; then
    fail "the jni layer"
  else
    work=$(mktemp -d)
    if kotlinc sdk/kotlin/src/main/kotlin/engine/life/Life.kt sdk/kotlin/src/test/kotlin/Host.kt \
        -include-runtime -d "$work/host.jar" > /dev/null 2>&1; then
      if out=$(java -Djava.library.path=zig-out/jni -jar "$work/host.jar" 2>&1); then
        say "  kotlin: $(printf '%s' "$out" | tail -1)"
        note_digest "$out" kotlin
      else
        printf '%s\n' "$out"
        fail "the kotlin host"
      fi
    else
      fail "the kotlin build"
    fi
    rm -rf "$work"
  fi
else
  skip "kotlinc or java is not installed"
fi

# The web binding, against the wasm the engine actually produces.
if command -v bun > /dev/null 2>&1 || command -v node > /dev/null 2>&1; then
  runner=$(command -v bun || command -v node)
  if command -v tsc > /dev/null 2>&1; then
    (cd sdk/ts && tsc --noEmit) || fail "the web binding's types"
  else
    skip "tsc is not installed"
  fi
  if out=$("$runner" sdk/ts/host.ts 2>&1); then
    say "  web: $(printf '%s' "$out" | tail -1)"
    note_digest "$out" web
  else
    printf '%s\n' "$out"
    fail "the web host"
  fi
else
  skip "bun and node are both missing"
fi

# Parity is not that each binding runs; it is that they all run the same world.
seen=$(printf '%s' "$digests" | cut -d= -f2 | sort -u | grep -c .)
if [ "$seen" -gt 1 ]; then
  printf '%s' "$digests"
  fail "the bindings do not agree on one world"
elif [ "$seen" -eq 1 ]; then
  say "  every binding agrees on digest $(printf '%s' "$digests" | head -1 | cut -d= -f2)"
fi

say "sdk check: $failures failures, $skipped skipped"
[ "$failures" -eq 0 ]
