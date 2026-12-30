# The public API contract

Tracked, contributor-visible, and machine-enforceable. Every public `life_`
operation has a row here, and the ABI gate (`zig build abi`) holds the header,
the engine's own op list and the recorded baseline to each other. A new
operation gets its row in the same change that adds it to the header.

`tools/abi-baseline.txt` carries the version, the size of every surface struct
and the full op list. A surface change that does not move the version fails the
gate rather than landing quietly.

## The rules every operation follows

- Opaque handles only. The structs below are plain old data with extern layout,
  asserted in `core/abi/abi.zig` and documented field for field in `life.h`.
- Ownership is explicit in the name: `_create` pairs with `_destroy`.
- Every fallible call answers a `life_status`.
- Q16.16 fixed point in the unit interval for every continuous value, so 65536
  is one. Money is whole cents. Time is minutes since 1900-01-01.
- Vectors cross by pointer, never spread into scalar float parameters.
- Every mutating call is simulation-thread-only. Reads are safe from any thread
  while no mutating call is in flight.
- Strings handed back are static and are never freed.

## Lifetime and version

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_abi_version` | none | `uint32_t` | The first call a host makes. High sixteen bits are the major; a mismatch means stop. |
| `life_leak_check` | none | `bool` | True when the engine has leaked. Debug and ReleaseSafe only. |
| `life_abi_struct_count` | none | `uint32_t` | How many surface structs there are. |
| `life_abi_struct_name` | none | `const char *` | The name of one, static. |
| `life_abi_struct_bytes` | none | `uint32_t` | Its size, so a host asserts layout at load. |
| `life_world_create` | `life_world` | `life_status` | Capacities are taken once; growth is refused rather than allocated. |
| `life_world_destroy` | `life_world` | void | Null is accepted and does nothing. |

## Time

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_world_advance` | `life_world` | `life_status` | Advances by whole in-game minutes and reports what became due. |
| `life_world_report_step` | `life_world` | void | How long the host's advance actually took. The engine reads no clock. |
| `life_world_now` | `life_world` | `uint64_t` | Minutes since 1900-01-01. |
| `life_world_date` | `life_world` | `life_status` | The civil date, the weekday, the school session and the holiday. |

## People

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_world_begin_life` | `life_world` | `life_status` | A birth, with the parents and household drawn when not given. |
| `life_person_alive` | `life_world` | `bool` | |
| `life_person_sheet` | `life_world` | `life_status` | One page: everything a host draws, with no second query. |
| `life_person_summary` | `life_world` | `life_status` | The counted end of life record. |
| `life_person_act` | `life_world` | `life_status` | One action, recorded for replay. |
| `life_world_set_focus` | `life_world` | `life_status` | Who is being played. |
| `life_world_focus` | `life_world` | `life_person` | |
| `life_world_set_distance` | `life_world` | `life_status` | How far somebody is from the player. Distance zero is never thinned. |
| `life_kinship` | `life_world` | `uint8_t` | What `b` is to `a`, read in that direction. |
| `life_person_relationship` | `life_world` | `life_status` | One direction of an edge. The pair is two of these and they differ. |
| `life_person_household` | `life_world` | `life_status` | Who lives with whom, and what the housing takes. |
| `life_household_members` | `life_world` | `uint32_t` | The ids of a household's members and each one's role in it. |
| `life_role_label` | none | `const char *` | Names a role value from `life_household_members`. |

## The lived systems

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_person_money` | `life_world` | `life_status` | The budget, by category, plus the credit file and the cover. |
| `life_person_work` | `life_world` | `life_status` | The job, the wage, the performance and the attendance. |
| `life_person_education` | `life_world` | `life_status` | What is held, what is being worked toward, and the transcript. |
| `life_person_health` | `life_world` | `life_status` | Conditions active and treated, the chronic load, the mind. |
| `life_person_hardship` | `life_world` | `life_status` | Where somebody stands, and every way out. Never an empty list. |
| `life_person_family` | `life_world` | `life_status` | Who somebody is with, who they support, and what outlived the marriage. |
| `life_person_placement` | `life_world` | `life_status` | Where a childhood is being spent when it is not at home. |
| `life_person_standing` | `life_world` | `life_status` | How somebody is spoken of, circle by circle. They do not average. |
| `life_person_papers` | `life_world` | `life_status` | Who is permitted to be here, on what terms and for how long. |
| `life_person_relief` | `life_world` | `life_status` | Everything available to somebody facing removal, with what each costs. |
| `life_person_depart` | `life_world` | `life_status` | Leaving, either way. Voluntary avoids the longest bar on returning. |

## The map and the record

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_world_life_map` | `life_world` | `uint32_t` | Routes reachable from here, with cost, time, risk and the obstacle. |
| `life_world_record_decision` | `life_world` | `life_status` | A decision plus the options that were on the table. |
| `life_world_branch_points` | `life_world` | `uint32_t` | Every decision that had another option. The What If list. |
| `life_world_branch` | `life_world` | `life_status` | Branches at a decision. The caller owns and destroys the new world. |
| `life_world_timeline_count` | `life_world` | `uint32_t` | |
| `life_world_timeline_at` | `life_world` | `life_status` | One record of a life. |
| `life_world_drain_events` | `life_world` | `uint32_t` | Drains the ring and reports what the bound dropped. |
| `life_person_topics` | `life_world` | `uint32_t` | What two people have to talk about, with the line address for each. |
| `life_line_text` | none | `uint32_t` | The words for a line address, written into the caller's buffer. |
| `life_line_max_bytes` | none | `uint32_t` | The buffer size that is always enough, so a host sizes one once. |

## Persistence

| Operation | Owning type | Answers | Notes |
|---|---|---|---|
| `life_world_snapshot` | `life_world` | `life_status` | Writes into the caller's buffer. A null buffer sizes it and answers `LIFE_AGAIN`. |
| `life_world_restore` | none | `life_status` | Rebuilds a world from bytes. |
| `life_world_hash` | `life_world` | `life_status` | A stable digest two worlds that agree agree on. |

## Labels

All static, never freed, and the only strings the engine hands out:
`life_given_name`, `life_family_name`, `life_stage_label`, `life_trait_label`,
`life_aptitude_label`, `life_need_label`, `life_milestone_label`,
`life_cause_label`, `life_action_label`, `life_kinship_label`,
`life_tenure_label`, `life_record_label`, `life_occupation_title`,
`life_credential_label`, `life_condition_label`, `life_hardship_label`,
`life_exit_label`, `life_topic_label`, `life_life_state_label`,
`life_account_label`, `life_marital_label`, `life_custody_label`,
`life_grounds_label`, `life_placement_label`, `life_care_reason_label`,
`life_care_support_label`, `life_circle_label`, `life_meeting_label`,
`life_chore_label`, `life_parenthood_label`, `life_status_label`,
`life_origin_label`, `life_sponsor_label`, `life_proceedings_label`,
`life_relief_label`, `life_status_loss_label`, `life_after_leaving_label`.

`life_line_text` is the one exception and is not a label: it writes into a
buffer the caller owns, because a line is composed rather than looked up.

## Beginning a life outside the setting

`life_birth_desc` carries an arrival. Set `begins_outside`, and the person is
born abroad with the status, origin and sponsor named, arriving at
`arrival_age_years`. Until then the engine lives them somewhere else: they age,
they fall ill, their family happens, and this country's payroll, schools and
assistance are not theirs. Everything after arrival is read through
`life_person_papers`, and `life_person_relief` is what a host shows somebody
facing removal.
