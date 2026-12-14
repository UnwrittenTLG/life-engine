# Life Engine

A headless simulation library that lives human lifetimes. Zig, Apache-2.0, one
frozen C ABI, no renderer, no network, no camera, no file IO.

It exists because a life simulation's rules belong in a library that can run
ten thousand lifetimes in a test, not inside a game loop where none of that is
possible.

## What it does

Every system named in the design is built, wired into the lived day, saved, and
readable across the C ABI.

**Time and people.** A civil calendar from 1900 with weekdays, federal
holidays, the school year and pay periods. Eleven life stages, sixteen
development milestones, eight traits and seven aptitudes, nine needs. Births
with inherited appearance, aptitude, trait and risk, so children resemble their
parents. Mortality as an assembled hazard from the published life tables,
chronic load, inherited risk, exposure and access to care, with the cause chosen
from the terms that contributed.

**Relationships and memory.** Directional edges carrying closeness, trust,
affection, attraction, tension and obligation, decayed lazily on read and
bounded in degree. Episodic memory per person, bounded, retiring what mattered
least, with routine compressing into one entry. Kinship to four generations.
Households with adult attention per child and the full range of housing tenure.

**Money.** A double entry book in integer cents that balances to zero on every
posting, checked every tick. Federal and state income tax with brackets, the
social insurance rates and their wage base, withholding through the year and a
filing that produces a refund or a bill. A credit score with the real inputs,
loan pricing that reads it, and the delinquency ladder. Rent, mortgages,
screening, and the eviction process stage by stage. Assistance programmes with
their eligibility, their waits, their recertification, and the benefit cliff: the
engine can tell a player a raise would leave them worse off before they take it.

**Education.** Preschool to a doctorate, trade school, apprenticeships, the
equivalency and every way back in. Admission as a function of the transcript and
the institution's selectivity. Financial aid with grants, scholarships, work
study, the employer tuition benefit and loans that follow a character for
decades. Credit transfer and credit for prior learning, so dropping out at
nineteen is not starting from nothing at thirty two. Dropping out, which is
mostly about money and hours rather than coursework. No requirement anywhere
names a maximum age, enforced by the content gate.

**Work.** An occupation catalogue across every industry family, built on
twenty-one reusable task kinds, with ladders, lateral moves, licences, wage
structures, shifts and benefits. The hiring pipeline: search, referral,
application, the automated screen, the silent rejection, the interview with a
person who has a mood, the offer, the negotiation that can lose it, and
onboarding. Shifts with a schedule posted ahead and changed on you, attendance
counted in occurrences, reviews, the discipline ladder, and every way a job
ends. Workplace culture as mechanics: the break room, the running joke, the
unfair manager, the refused promotion, layoffs, transfers and unionisation.

**Health.** Acute conditions, chronic load and the mind, every one with a
treatment. Care as an economic transaction: a wait, a price, a deductible,
coinsurance, an out of pocket maximum, charity care, and a bill that becomes
medical debt. Care avoidance, because cost keeps people away. Mood, stress and
dependency with their own dynamics, where relapse is part of recovery rather
than a failure of it.

**Civic life.** Offence through arrest, charge, plea, trial, sentence, parole
and reentry, with representation changing the outcome more than almost anything
else, and a documented route back from every stage. Elections from a school
board to the presidency, with signatures, money, endorsements and a budget that
changes the region a player's own children grow up in. Military service, the
specialty that translates or does not, and the veteran transition.

**Standing.** Who is permitted to be here, on what terms and for how long.
Statuses that expire, renew, are refused, or are withdrawn for everybody holding
them at once. A queue measured against where somebody was born, which for some
origins is longer than a working life. Work tied to one employer, hours capped,
and the sixty days that follow losing the job a visa depended on. Work without
permission, paid in cash, building no entitlement to anything later. Removal
proceedings stage by stage with every relief that applies argued at the hearing,
where representation changes the outcome more than any other single fact.
Naturalisation, renunciation, leaving on their own terms, and a life that
carries on outside the setting: rebuilt, struggling, better off, or a family
still in two places.

**Adversity.** Hardship states, each with its entry conjunction and its exits. The type makes the policy mechanical: a row cannot be written without
its exits, at least one exit always asks for neither money nor another person,
and compounding runs on a clock a player can read.

**The Life Map and What If.** A projection over the authored path graph,
filtered by the character's actual state, with each route's cost, time, risk and
honest obstacle. Branching at any recorded decision, played or run headless,
with the original untouched and a comparison that shows difference without
ranking it.

**The rest.** Dialogue topics computed from the relationship, the shared
episodes, the unresolved tension and the place, with line selection by register
and dialect. Regional labour markets, shocks, and migration that can tell a
player moving would be a bad idea for them specifically. A content validator
that holds the engine's own content to the same bar as anything a designer
writes.

**Words.** The engine ships its own. The selector picks a topic, a register and
a dialect; `life_line_text` returns the sentence, composed from authored
fragments so a few hundred written pieces produce tens of thousands of lines,
written into the caller's buffer with nothing allocated. A host with its own
bundle keys it on the same line id and ignores the built-in one.

## Where the engine stops

The engine is the simulation and nothing else. Rendering, audio, input,
navigation and the world's geometry belong to the game layer above it, which is
its own work with its own roadmap rather than a gap here. A snapshot crosses the
boundary as a byte slice because the engine performs no file IO at all: that is
what makes it the same engine on a console, in a browser tab and inside a test,
and it is a property the determinism gates depend on.

## Roadmap

[ROADMAP.md](ROADMAP.md) is the list, ticked as each thing is built, tested
and measured. Nothing in it is deferred to a host.

## Build and gates

Zig version, pinned in `.zigversion` and `build.zig.zon` and nowhere else.

```
zig build gate                      every gate below, in the order that fails fastest
zig build test                      unit tests under the leak checking allocator
zig build abi                       the header against the engine and the baseline
zig build c-abi                     a C host compiled against the shipped header
zig build sdk                       every binding built, run, and held to one digest
zig build ts-layout-check           the web binding's offsets against the engine's own structs
zig build licence                   every dependency tree carries a permitted licence
zig build content                   every authored bundle satisfies its schema
zig build targets                   the library for every target the engine ships to
zig build determinism               a seeded lifetime, replayed and restored
zig build determinism-second-arch   the same gate built for a second architecture
zig build zeroalloc                 a steady state tick allocates nothing
zig build leak                      the real scenarios under a leak checking allocator
zig build bench                     the hot paths measured against population size
zig build live                      one life, birth to death, printed
zig build fuzz                      a quick lane of random lifetimes
zig build fuzz-full                 ten thousand lifetimes in a release build
```

Eleven targets build: macOS and iOS on arm64, macOS on x86_64, Linux on arm64
and x86_64 in both glibc and musl, Windows, Android, and wasm32 freestanding
and wasi. The determinism gate runs on two architectures and both answer with
the same digest.

A ninety year life runs headless in 17 ms in a release build, which is what
makes ten thousand lifetimes a test rather than an overnight job.

The fuzzer is the gate that matters. It runs lifetimes across every starting
circumstance under four decision policies and asserts eighteen invariants,
including that every book balances, that no credential is ever taken away, that
every hardship entered is also left somewhere in the corpus, and that no
starting circumstance reaches only one outcome. Its report is also the design
document: it prints the outcome spread per starting circumstance, which is the
only honest way to defend the claim that nothing is predetermined.

## The SDKs

One core, one frozen ABI, thin bindings over it. A host in Swift, Kotlin or
TypeScript runs the simulation with no Zig toolchain. See [sdk/](sdk/).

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
zig-out/bin/life map 1861        the page at twenty five plus what is reachable
zig-out/bin/life timeline 1861   a whole life's record
zig-out/bin/life content         the content gate and its report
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
core/        the engine: time, randomness, people, social, household, money,
             school, work, health, civic, event, dialogue, timeline,
             population, content, world, persistence, the ABI
harness/     what proves it: live, determinism, fuzz, bench, zeroalloc, leak
tools/       the life command and the ABI, licence and content gates
include/     life.h, the frozen C ABI
docs/        API.md, the tracked operation contract the ABI gate enforces
sdk/         c, swift, kotlin and ts bindings over the one ABI
tests/       a C host compiled against the shipped header
```
