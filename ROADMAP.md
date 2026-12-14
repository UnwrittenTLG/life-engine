# Roadmap

Every item is either done and ticked or named and open. Nothing is deferred to
a host, and nothing is listed here that the engine does not own. A box is
ticked only when the thing is built, tested, measured by the fuzzer where a
rate exists for it, and across the C ABI.

## Foundations

- [x] Fixed point throughout, Q16.16, with no floating point on any branch path
- [x] Integer cents for every amount of money
- [x] Counter-based splittable RNG, so call order cannot change a result
- [x] Calendar from 1900, civil days, weekdays, holidays, school terms, pay periods
- [x] Three cadences with a hysteresis-guarded degrade ladder
- [x] Struct-of-arrays person store with a slot pool and generation counters
- [x] Dense present list, so a fine tick costs the player's own place and nothing else
- [x] Snapshot as tagged, length-prefixed, little-endian bytes plus the input log
- [x] Branch from any recorded decision: snapshot, substitute, replay
- [x] Zero allocation in the steady state, proven across a lived century
- [x] Determinism proven on two architectures against one digest

## A person

- [x] Genetics, traits, aptitudes, appearance, with aptitude spread and a per-person tilt
- [x] Needs, decay, and the performance penalty they carry
- [x] Aging, stages, milestones
- [x] Mortality by cause, with a second-order daily conversion from an annual rate
- [x] Names drawn by birth year and sex
- [x] Health: onset, care, chronic load, care avoidance because cost keeps people away
- [x] Mind: mood, stress, dependency, relapse as part of recovery

## People together

- [x] Family, kinship in both directions, in-laws without recursion
- [x] A link per parent, so two child lists cannot corrupt each other
- [x] Relationships, closeness, trust, tension, and where they met
- [x] Memory, salience, sentiment
- [x] Reputation by circle, which does not average
- [x] Marriage, separation, divorce proper, child support, custody
- [x] Parenthood by every path: birth, adoption, fostering, relinquishment, none
- [x] Households, tenure including a vehicle, chores as a household's argument
- [x] Foster care, placements, reunification, termination, aging out
- [x] Dialogue topics from the relationship, the history, the tension and the place
- [x] The words themselves, shipped with the engine and composed without allocating

## Money, work and school

- [x] Double-entry ledger that asserts its own balance every tick
- [x] Tax, withholding, filing, the refund that is the common outcome
- [x] Credit file, score, and what a record does to it
- [x] Benefits applied for rather than granted, tested against the household's figures
- [x] Housing, rent that rises, a market that differs by region
- [x] Credentials, academics, transcripts, school terms
- [x] Careers, hiring, interviews, referrals, shifts, attendance, separation
- [x] Regional labour markets, shocks, and migration that can say moving is a bad idea
- [x] Retirement, claimed rather than granted

## The country

- [x] Justice: offence, arrest, charge, plea, trial, sentence, parole, reentry
- [x] Government and elections from a school board upward
- [x] Military service, the specialty that translates or does not, the transition
- [x] Standing: statuses, expiry, renewal, refusal, withdrawal for everybody at once
- [x] The queue, measured against origin, longer than a working life for some
- [x] Work tied to one employer, hours capped, and the clock after a job ends
- [x] Work without permission: cash, no cover, and no entitlement built
- [x] Removal proceedings stage by stage, with relief argued once at the hearing
- [x] Representation as the term that changes the outcome most
- [x] Naturalisation, the test, the fee, and the half who never apply
- [x] Renunciation, voluntary departure, and the bar on returning
- [x] A life outside the setting, before arriving and after leaving

## Adversity

- [x] Hardship states, each with an entry conjunction and its exits
- [x] A row that cannot be written without exits
- [x] At least one exit per row that needs neither money nor another person
- [x] Compounding on a clock a player can read
- [x] Cooldowns, so leaving and falling straight back is not a loop
- [x] Homelessness including living in a vehicle and in shelters
- [x] Dependency, treatment, relapse, recovery

## The surface

- [x] Frozen C ABI: opaque handles, extern POD structs, a version in one word
- [x] A baseline-diff gate, so a surface change cannot happen quietly
- [x] A real C host that exercises every view
- [x] SDKs at parity: C, Swift, Kotlin, TypeScript, each built and run by the gate
- [x] A real host per binding: opens a world, lives a life, reads every view back
- [x] One digest across every binding, so parity is measured rather than claimed
- [x] The web binding's struct offsets generated from the engine and diffed by the gate
- [x] A zero in a description struct means the default the header documents
- [x] The header documented byte for byte
- [x] Content schema and a validator holding the engine's own content to it

## Gates

- [x] Unit tests under a leak-checking allocator
- [x] The lifetime fuzzer: invariants, decision policies, starting buckets
- [x] No closed ceiling: every starting bucket reaches every education outcome
- [x] Every hardship entered is exited somewhere in the corpus
- [x] Rates measured against the country rather than asserted
- [x] Zero allocation and zero leaks in the steady state
- [x] Determinism, restore, and a second architecture
- [x] Four generations alive in one save, kinship right in both directions across every pair
