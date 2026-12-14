# Life Engine

A headless simulation library that lives human lifetimes. Zig, Apache-2.0, one
frozen C ABI, no renderer, no network, no camera, no file IO.

It exists because a life simulation's rules belong in a library that can run
ten thousand lifetimes in a test, not inside a game loop where none of that is
possible.

## What it does today

- Births, with inheritance of appearance, aptitude, trait and risk from two
  parents, so children resemble their parents and siblings resemble each other.
- A civil calendar from 1900, with weekdays, federal holidays, the school year
  and pay periods, all in integers.
- Nine needs that decay at trait-modified rates and are satisfied by actions,
  with a performance penalty the rest of the simulation reads.
- Eight traits and seven aptitudes, bounded, slow moving, inherited weakly.
- Eleven life stages with smoothed transitions, and sixteen development
  milestones that fire inside a window weighted by the aptitude each one reads.
- Mortality as an assembled hazard rather than a timer: an age curve from the
  published life tables, chronic load, inherited risk, stress, occupational
  exposure and access to care, with the cause chosen from the terms that
  contributed.
- Directional relationship edges carrying closeness, trust, affection,
  attraction, tension and obligation, decayed lazily on read, bounded in degree,
  with family and an ex never decaying to nothing.
- Episodic memory per person, bounded, retiring what mattered least rather than
  refusing the newest, with routine events compressing into one entry.
- Kinship over the family tree, to four generations, answering parent, sibling,
  half sibling, grandparent, aunt, cousin and in law.
- Households: who lives with whom, who pays, adult attention per child, housing
  tenure including the hardship tenures, and the housing burden.
- An append-only timeline, with decision records that carry the options that
  were available, which is what a What If branches at.
- A save format: little endian, tagged, length prefixed, stepping over tags it
  does not know, plus a stable digest of the whole state.
- A C ABI with a struct table a host can assert layout against at load.

## What it does not do yet

Education, employment, money, health as a system, justice, government, the Life
Map projection, dialogue topics, and the regional population model are designed
and not built. The region table here is the minimum needed to bring a world up.
Every hardship route out is Phase 3 work and the fuzzer does not yet assert
those exits, because the systems they exit are not written.

## Build and gates

Zig 0.17.1, pinned in `.zigversion` and `build.zig.zon` and nowhere else.

```
zig build gate          every gate below, in the order that fails fastest
zig build test          unit tests under the leak checking allocator
zig build abi           the header against the engine and the baseline
zig build c-abi         a C host compiled against the shipped header
zig build determinism   a seeded lifetime, replayed and restored
zig build fuzz          random lifetimes with the invariants asserted
zig build live          one life, birth to death, printed
zig build bench         the hot paths measured against population size
```

A life runs birth to death headless in well under a second, which is what makes
the fuzzer possible.

## Using it

```c
#include "life.h"

life_world_desc desc = { .seed = 1861, .people = 4096 };
life_world *world = NULL;
life_world_create(&desc, &world);

life_birth_desc birth = { .region = 1, .household_income_cents = 280000, .synthesise_parents = 1 };
life_person person = LIFE_NOBODY;
life_world_begin_life(world, &birth, &person);

life_tick_report report;
life_world_advance(world, 1440, &report);   /* one in-game day */

life_sheet sheet;
life_person_sheet(world, person, &sheet);
```

`life_abi_version()` is the first call a host makes, and a major mismatch must
fail closed. Every continuous value is Q16.16 in the unit interval. Money is
whole cents. Time is minutes since 1900-01-01, advanced by the host; the engine
never reads a clock.

## Command line

```
zig-out/bin/life run 1861 2      live one life in a small town
zig-out/bin/life sheet 1861      one person's page at twenty
zig-out/bin/life timeline 1861   a whole life's record
zig-out/bin/life regions         the regions and their indices
zig-out/bin/life abi             the ABI version and surface
```

## Determinism

The same seed and the same inputs produce the same lifetime, bit for bit, in a
fresh process and from a restore. No floating point comparison decides a branch:
needs, traits and probabilities are fixed point, money is integer cents. Every
roll derives from (seed, person, tick, channel) with no sequential state, so no
call order anywhere can change a result. Iteration is array order, never map
order. That is what makes replay, branching and the fuzzer possible, and it is
checked by `zig build determinism` rather than assumed.

## Layout

```
core/        the engine: time, randomness, people, social, household, timeline,
             population, world, persistence, the ABI
harness/     what proves it: live, determinism, fuzz, bench
tools/       the life command and the ABI gate
include/     life.h, the frozen C ABI
tests/       a C host compiled against the shipped header
```
