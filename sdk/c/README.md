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

## The description structs

`memset` the description to zero and set only what you care about. A zero in
`life_world_desc` means the default documented beside the field, not the
smallest legal value, so a host that sets a seed and nothing else gets a world
it can actually use.

## The shape of a host

1. `life_world_create` once, with the capacities you want. Growth is refused
   rather than allocated, so size them for the save you intend to hold.
2. `life_world_begin_life` for the character, and again for anybody else.
3. `life_world_advance` by whole in-game minutes, then drain the events with
   `life_world_drain_events`.
4. `life_world_report_step` with how long your advance actually took, which is
   what drives the engine's own cadence ladder.
5. Read with `life_person_sheet`, `life_person_money`, `life_person_work`,
   `life_person_education`, `life_person_health`, `life_person_hardship`,
   `life_person_family`, `life_person_placement`, `life_person_standing`,
   `life_person_household`, `life_person_papers` and `life_person_relief`.
6. `life_world_snapshot` into your own buffer and write the file yourself.

## Words

`life_person_topics` gives the topic and a line address for each; pass that
address to `life_line_text` with a buffer of `life_line_max_bytes` and the
engine writes the sentence into it. A host with its own authored lines keys
them on the same address and ignores the built-in text.

## Memory

`life_alloc` and `life_free` exist for a host that has no allocator it can
share with the engine, which in practice means a wasm caller. A C host passes
its own buffers and never calls them.

## Proving it

`zig build c-abi` compiles `tests/abi_smoke.c` against this header and runs it:
a real host that opens a world, lives a life and reads every view back. `zig
build sdk` does the same for every other binding.
