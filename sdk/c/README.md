# The C SDK

There is nothing to install. The engine is a static library and one header.

```
zig build                      # builds zig-out/lib/liblife.a and the header
cc -std=c99 -Iinclude sdk/c/example.c zig-out/lib/liblife.a -o example
./example
```

`zig build targets` cross-compiles the same library for macOS, Linux in glibc
and musl, Windows, iOS, Android and wasm, so a host on any of them links the
same way.

## The contract

`life_abi_version()` is the first call a host makes. The high sixteen bits are
the major; a mismatch means do not call anything else.

Every continuous value is Q16.16 fixed point in the unit interval, so 65536 is
one. Money is whole cents. Time is minutes since 1900-01-01 and is advanced by
the host: the engine never reads a clock, never touches a file and never opens
a socket.

Every call that mutates a world is simulation-thread-only. The reads are safe
from any thread while no mutating call is in flight. The engine starts no
threads of its own.

Strings handed back are static and must never be freed.

## The shape of a host

1. `life_world_create` once, with the capacities you want. Growth is refused
   rather than allocated, so size them for the save you intend to hold.
2. `life_world_begin_life` for the character, and again for anybody else.
3. `life_world_advance` by whole in-game minutes, then drain the events with
   `life_world_drain_events`.
4. `life_world_report_step` with how long your advance actually took, which is
   what drives the engine's own cadence ladder.
5. Read with `life_person_sheet`, `life_person_money`, `life_person_work`,
   `life_person_education`, `life_person_health` and `life_person_hardship`.
6. `life_world_snapshot` into your own buffer and write the file yourself.
