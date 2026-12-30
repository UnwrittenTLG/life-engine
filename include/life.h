/* life.h - the Life Engine's frozen C ABI.
 *
 * C99. No includes beyond stdint, stddef and stdbool. Every symbol is
 * life_-prefixed. Opaque handles only; the structs below are plain old data
 * with extern layout, asserted in core/abi/abi.zig and documented field for
 * field here.
 *
 * Ownership is explicit in the name: life_world_create pairs with
 * life_world_destroy. Every fallible call answers a life_status. A function
 * that writes through an out pointer states that pointer's lifetime.
 *
 * Threading: every call that mutates a world is simulation-thread-only. The
 * read-only calls (sheet, summary, relationship, household, timeline, now,
 * date, kinship, hash, snapshot) may be made from any thread while no mutating
 * call is in flight. The engine starts no threads of its own.
 *
 * The engine never reads a clock, never touches a file, and never opens a
 * socket. Time is advanced by the host, and a snapshot is handed back as bytes
 * for the host to write.
 *
 * All continuous values are Q16.16 fixed point in the unit interval unless
 * stated otherwise: 0 is zero, 65536 is one. Money is whole cents.
 */
#ifndef LIFE_H
#define LIFE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define LIFE_ABI_MAJOR 0u
#define LIFE_FIXED_ONE 65536

/* (major << 16) | minor. The first call a host makes. A major mismatch must
 * fail closed: do not call anything else. */
uint32_t life_abi_version(void);

/* True when the engine has leaked. Debug and ReleaseSafe builds only; a
 * release build always answers false because the checking allocator is not in
 * play there. */
bool life_leak_check(void);

typedef enum life_status {
  LIFE_OK = 0,
  LIFE_INVALID = -1,
  LIFE_OUT_OF_MEMORY = -2,
  LIFE_NOT_FOUND = -3,
  LIFE_NOT_PERMITTED = -4,
  LIFE_FULL = -5,
  LIFE_AGAIN = -6,
  LIFE_UNSUPPORTED = -7
} life_status;

/* A person is a slot index above a generation counter. Zero is nobody, and a
 * stale id resolves to nobody rather than to whoever took the slot. */
typedef uint64_t life_person;
#define LIFE_NOBODY ((life_person)0)

typedef struct life_world life_world;

/* Capacities are taken once, at create. The engine refuses growth rather than
 * allocating inside a tick. Zero means the default stated here. */
typedef struct life_world_desc {
  uint64_t seed;                /* every roll derives from this */
  uint64_t start_minute;        /* minutes since 1900-01-01; 0 means 2026-01-01 */
  uint32_t people;              /* default 4096 */
  uint32_t edges;               /* default 32768 */
  uint32_t episodes;            /* default 32768 */
  uint32_t households;          /* default 1024 */
  uint32_t timeline;            /* default 8192 */
  uint32_t events;              /* default 256, the ring that drops the oldest */
  uint32_t input_log;           /* default 8192 */
  uint16_t max_degree;          /* default 256 relationships per person */
  uint16_t episodes_per_person; /* default 64 */
  uint64_t step_budget_ns;      /* what one advance may cost before thinning */
} life_world_desc;

/* What a birth decides. Leave mother and father as LIFE_NOBODY and set
 * synthesise_parents to have the engine draw a household to be born into. */
typedef struct life_birth_desc {
  life_person mother;
  life_person father;
  uint32_t household;               /* 0 to create one */
  uint32_t household_income_cents;  /* monthly */
  uint16_t region;
  uint8_t tenure;                   /* life_tenure_label names each value */
  uint8_t synthesise_parents;
  /* Set begins_outside to start the life outside the setting. The person is
   * born abroad and arrives at arrival_age_years, which is when their
   * standing here starts mattering. */
  uint8_t arrival_status;    /* life_status_label names it */
  uint8_t arrival_origin;    /* life_origin_label names it */
  uint8_t arrival_sponsor;   /* life_sponsor_label names it */
  uint8_t arrival_age_years;
  uint8_t arrival_fears_return;
  uint8_t begins_outside;
} life_birth_desc;

typedef struct life_tick_report {
  uint64_t minutes;
  uint32_t days;
  uint32_t months;
  uint32_t fine_people;    /* simulated per minute this step */
  uint32_t coarse_people;  /* simulated per day this step */
  uint32_t deaths;
  uint32_t births;
  uint32_t events_dropped;
  uint8_t degrade;         /* 0 none, rising as the distance is thinned */
} life_tick_report;

/* One page. Everything a host draws about a person, with no second query. */
typedef struct life_sheet {
  life_person person;
  uint32_t household;
  uint32_t age_months;
  uint32_t milestones;      /* bitmask; life_milestone_label names each bit */
  uint16_t age_years;
  uint16_t region;
  uint16_t given_name;      /* pass to life_given_name */
  uint16_t family_name;     /* pass to life_family_name */
  uint16_t relationships;
  uint16_t memories;
  uint8_t alive;
  uint8_t stage;            /* life_stage_label names each value */
  uint8_t sex;              /* read only by the life tables and inheritance */
  uint8_t needs_pressing;   /* how many needs are below their threshold */
  uint8_t death_cause;      /* life_cause_label names each value */
  int32_t traits[8];        /* life_trait_label names each index */
  int32_t aptitudes[7];     /* life_aptitude_label names each index */
  int32_t needs[9];         /* life_need_label names each index */
  int32_t performance_penalty;
  int32_t mood;
  int32_t stress;
  int32_t chronic;
  int32_t isolation;
} life_sheet;

typedef struct life_action {
  life_person target;  /* LIFE_NOBODY for an action on oneself */
  uint32_t place;
  uint32_t detail;
  uint8_t kind;        /* life_action_label names each value */
} life_action;

typedef struct life_event {
  uint64_t minute;
  life_person person;
  life_person other;
  uint32_t detail;
  uint8_t kind;
} life_event;

/* Counted from the timeline, never estimated. */
typedef struct life_summary {
  uint64_t born_minute;
  uint64_t died_minute;
  uint16_t years;
  uint16_t homes;
  uint16_t occupations;
  uint16_t children;
  uint16_t graduations;
  uint16_t relationships;
  uint16_t hardships_entered;
  uint16_t times_started_over;
  uint16_t achievements;
  uint16_t chapter_moments;
} life_summary;

/* One direction of a relationship. The pair is two of these and they differ. */
typedef struct life_relationship {
  life_person other;
  int32_t closeness;
  int32_t trust;
  int32_t affection;
  int32_t attraction;
  int32_t tension;
  int32_t obligation;
  uint8_t kind;
  uint8_t present;
} life_relationship;

typedef struct life_household {
  uint32_t id;
  uint32_t income_cents;
  uint32_t housing_cost_cents;
  int32_t housing_burden;   /* share of income the housing takes */
  int32_t attention;        /* adult attention per child */
  uint16_t region;
  uint8_t member_count;
  uint8_t adults;
  uint8_t children;
  uint8_t tenure;
} life_household;

/* A decision that had another option, which is what a What If branches at. */
typedef struct life_decision {
  uint64_t tick;
  uint64_t minute;
  uint32_t detail;
  uint16_t age_years;
  uint8_t taken;
  uint8_t option_count;
  uint32_t options[8];
} life_decision;

typedef struct life_record {
  uint64_t tick;
  uint64_t minute;
  life_person person;
  life_person other;
  uint32_t place;
  uint32_t detail;
  uint32_t media;      /* the host's media id, for the album */
  uint16_t age_years;
  uint16_t region;
  uint8_t kind;        /* life_record_label names each value */
  uint8_t stage;
} life_record;

typedef struct life_date {
  int32_t year;
  uint8_t month;
  uint8_t day;
  uint8_t hour;
  uint8_t minute;
  uint8_t weekday;            /* 0 is sunday */
  uint8_t in_school_session;
  uint8_t holiday;            /* 0 none, otherwise the holiday plus one */
} life_date;

/* The struct table, for a host that wants to assert layout at load. */
uint32_t life_abi_struct_count(void);
const char *life_abi_struct_name(uint32_t index); /* static, never freed */
uint32_t life_abi_struct_bytes(uint32_t index);

/* World lifetime. The out pointer is valid until life_world_destroy. */
life_status life_world_create(const life_world_desc *desc, life_world **out);
void life_world_destroy(life_world *world);

life_status life_world_begin_life(life_world *world, const life_birth_desc *desc, life_person *out);

/* Advances by whole in-game minutes and reports what became due. Pure: the
 * same world advanced the same way answers the same way on every target. */
life_status life_world_advance(life_world *world, uint64_t minutes, life_tick_report *out);

/* How long the host's last advance actually took. The engine reads no clock,
 * so this measurement is what drives the cadence ladder. */
void life_world_report_step(life_world *world, uint64_t step_ns);

uint64_t life_world_now(const life_world *world);
life_status life_world_date(const life_world *world, life_date *out);

life_status life_world_set_focus(life_world *world, life_person person);
life_person life_world_focus(const life_world *world);

/* How far a person is from the player, in the host's own terms. Distance zero
 * is never thinned, whatever the cadence ladder does. */
life_status life_world_set_distance(life_world *world, life_person person, uint8_t distance);

life_status life_person_sheet(const life_world *world, life_person person, life_sheet *out);
life_status life_person_act(life_world *world, life_person person, const life_action *action);
bool life_person_alive(const life_world *world, life_person person);
life_status life_person_summary(const life_world *world, life_person person, life_summary *out);

life_status life_world_record_decision(life_world *world, life_person person, uint8_t taken,
                                      const uint32_t *options, uint32_t option_count, uint32_t detail);
uint32_t life_world_branch_points(const life_world *world, life_person person,
                                  life_decision *out, uint32_t capacity);

uint32_t life_world_timeline_count(const life_world *world);
life_status life_world_timeline_at(const life_world *world, uint32_t index, life_record *out);

/* Drains the event ring. Answers how many were written and sets dropped to how
 * many were lost to the bound since the last drain. */
uint32_t life_world_drain_events(life_world *world, life_event *out, uint32_t capacity, uint32_t *dropped);

/* Writes the save into the caller's buffer and sets out_len to the size. Pass
 * a null buffer to size it: the call answers LIFE_AGAIN with out_len set. */
life_status life_world_snapshot(const life_world *world, uint8_t *out, size_t capacity, size_t *out_len);
life_status life_world_restore(const uint8_t *bytes, size_t len, life_world **out);

/* A stable digest of the whole state. Two worlds that agree agree here. */
life_status life_world_hash(const life_world *world, uint64_t *out);

uint8_t life_kinship(const life_world *world, life_person a, life_person b);
life_status life_person_relationship(const life_world *world, life_person from, life_person to, life_relationship *out);
life_status life_person_household(const life_world *world, life_person person, life_household *out);

/* The ids of everyone in this person's household and what each of them is to
 * it. A host rendering a house needs the ids before it can place anyone;
 * life_person_household returns counts only, and life_kinship needs both ids
 * before it can answer. The person asked about is included in the list. Either
 * array may be null, so call with both null and capacity 0 to size a buffer.
 * Writes up to capacity entries and returns the member count, which may be
 * larger than what was written. */
uint32_t life_household_members(const life_world *world, life_person person,
                                life_person *out_people, uint8_t *out_roles,
                                uint32_t capacity);

/* Names a role value from life_household_members. */
const char *life_role_label(uint8_t role);

/* The budget, as a host draws it. Every figure is whole cents. */
typedef struct life_money {
  int64_t liquid_cents;
  int64_t debt_cents;
  int64_t net_worth_cents;
  int64_t month_income_cents;
  int64_t month_expense_cents;
  int64_t lifetime_income_cents;
  int64_t lifetime_expense_cents;
  int64_t by_category_cents[11]; /* life_account_label names each index */
  uint16_t credit_score;
  uint8_t credit_band;
  uint8_t delinquency;
  uint8_t coverage;
} life_money;

typedef struct life_work {
  int64_t monthly_wage_cents;
  uint16_t occupation_id; /* life_occupation_title names it */
  uint16_t months_in_role;
  uint16_t total_experience_months;
  uint8_t hours_per_week;
  int32_t performance;
  int32_t manager_opinion;
  uint8_t attendance_occurrences;
  uint8_t discipline;
  uint8_t separation;
  uint8_t searching;
  uint16_t months_searching;
  uint8_t shift;
  uint8_t family;
} life_work;

typedef struct life_education {
  uint8_t credential; /* life_credential_label names it */
  uint8_t enrolled;
  uint8_t institution_kind;
  uint8_t toward;
  uint8_t part_time;
  uint8_t left_early;
  int32_t progress_bps;
  uint16_t credits_earned;
  uint16_t gpa_centis; /* 350 is a 3.50 */
  uint16_t courses_taken;
  uint16_t failures;
  uint16_t months_out;
  uint16_t earned_mask;   /* every credential ever earned, by index */
  uint32_t licences_mask; /* every licence held, by index */
} life_education;

typedef struct life_health {
  uint32_t active_mask;  /* life_condition_label names each bit */
  uint32_t treated_mask;
  int32_t chronic_load;
  int32_t capacity_penalty;
  int32_t mood;
  int32_t stress;
  int32_t dependency;
  uint16_t conditions_had;
  uint16_t relapses;
  uint16_t clean_months;
  uint8_t in_treatment;
  uint16_t avoided_visits;
} life_health;

/* Where a person stands against a hardship, and every way out of it. The exits
 * are never an empty list: that is a guarantee the engine's own content gate
 * enforces, not a convention. */
typedef struct life_hardship {
  uint8_t hardship;    /* life_hardship_label names it */
  uint16_t months_in;
  uint8_t working_exit; /* the exit being worked, plus one; 0 means none yet */
  uint16_t months_toward_exit;
  uint16_t exits_taken;
  uint16_t months_until_compounding; /* 0xffff when it never will */
  uint32_t pressures_mask;
  uint8_t exits[8]; /* life_exit_label names each */
  uint8_t exit_count;
} life_hardship;

/* One reachable route on the Life Map. A route that is shown is a route the
 * simulation can actually execute from here. */
typedef struct life_route {
  int64_t total_money_cents;
  int64_t forgone_income_cents;
  uint16_t total_months;
  int32_t risk_bps;
  uint8_t destination; /* life_life_state_label names it */
  uint8_t obstacle;
  uint8_t step_count;
  uint8_t steps[4];
} life_route;

typedef struct life_topic {
  int32_t weight;
  uint8_t topic;    /* life_topic_label names it */
  uint32_t line_id; /* the address of a line in the host's own bundle */
} life_topic;

life_status life_person_money(const life_world *world, life_person person, life_money *out);
life_status life_person_work(const life_world *world, life_person person, life_work *out);
life_status life_person_education(const life_world *world, life_person person, life_education *out);
life_status life_person_health(const life_world *world, life_person person, life_health *out);
life_status life_person_hardship(const life_world *world, life_person person, life_hardship *out);

/* The Life Map. Answers how many routes were written. */
uint32_t life_world_life_map(const life_world *world, life_person person, life_route *out, uint32_t capacity);

/* What If. Branches at a recorded decision and hands back a world the caller
 * owns and must destroy. Pass run_years 0 to be handed the branch at the
 * branch point instead of having it lived out. The original is untouched. */
life_status life_world_branch(const life_world *world, life_person person, uint64_t at_tick,
                             uint8_t take_option, uint16_t run_years, life_world **out);

/* What these two have to talk about, strongest first. */
uint32_t life_person_topics(const life_world *world, life_person speaker, life_person listener,
                            uint8_t place_kind, life_topic *out, uint32_t capacity);

/* Who somebody is with, who they are responsible for, and what outlived the
 * marriage. Every figure is whole cents. */
typedef struct life_family {
  life_person spouse;
  int64_t child_support_cents;
  int64_t spousal_support_cents;
  int64_t arrears_cents;
  int64_t legal_cost_cents;
  uint64_t began_minute;
  uint64_t ended_minute;
  uint16_t years_married;
  uint16_t spousal_support_months_left;
  uint8_t children_under_eighteen;
  uint8_t children_total;
  uint8_t status;   /* life_marital_label names it */
  uint8_t grounds;  /* life_grounds_label names it */
  uint8_t stage;
  uint8_t custody;  /* life_custody_label names it */
  uint8_t contested;
  uint8_t enforced;
  uint8_t met_at;   /* life_meeting_label names it */
} life_family;

/* Where a childhood is being spent when it is not at home, and what leaving
 * care looks like from here. The outlook figures are probabilities in basis
 * points, not verdicts. */
typedef struct life_placement {
  uint32_t household;
  uint16_t months_here;
  uint16_t months_in_care;
  uint16_t plan_months_done;
  uint16_t plan_months_needed;
  uint8_t kind;    /* life_placement_label names it */
  uint8_t reason;  /* life_care_reason_label names it */
  uint8_t placements;
  uint8_t siblings_together;
  uint8_t rights_terminated;
  uint8_t extended_support;
  uint8_t in_care;
  int32_t instability;
  int32_t homeless_within_a_year_bps;
  int32_t has_credential_bps;
  int32_t engaged_at_21_bps;
  uint8_t has_a_lasting_adult;
  uint8_t supports[8]; /* life_care_support_label names each */
  uint8_t support_count;
} life_placement;

/* How somebody is spoken of, circle by circle. They do not average: a person
 * can be respected at work and finished at church. */
typedef struct life_standing {
  int32_t value[8];          /* life_circle_label names each index */
  uint16_t quiet_months[8];
  uint8_t best_circle;       /* plus one; zero means nowhere in particular */
  uint8_t worst_circle;
  int32_t dating_pool;
} life_standing;

/* Who is permitted to be here, on what terms and for how long. For most of
 * the country this says citizen by birth and is never read again. */
typedef struct life_papers {
  uint8_t status;                 /* life_status_label names it */
  uint8_t origin;                 /* life_origin_label names it */
  uint8_t sponsor;                /* life_sponsor_label names it */
  uint8_t proceedings;            /* life_proceedings_label names it */
  uint8_t relief_used;            /* life_relief_label names it */
  uint8_t after_leaving;          /* life_after_leaving_label names it */
  uint8_t may_work;
  uint8_t tied_to_one_employer;
  uint8_t works_without_permission;
  uint8_t permanent;
  uint8_t precarious;
  uint8_t departed;
  uint8_t arrived;
  uint8_t credential_unrecognised;
  uint8_t renewal_refused;
  uint8_t bar_years;
  uint8_t hours_cap;
  uint16_t renewals;
  uint32_t months_present;
  uint32_t months_in_queue;
  uint32_t queue_months_remaining; /* UINT32_MAX when nobody is sponsoring */
  uint16_t months_in_proceedings;
  uint8_t arrives_at_age_years;
  uint8_t naturalisation_reason;
  uint8_t naturalisation_eligible;
  uint64_t expires_minute;         /* zero is permanent */
  int64_t renewal_cost_cents;
  int64_t fees_paid_cents;
  int64_t naturalisation_cost_cents;
} life_papers;

/* Everything available to somebody facing removal, with what arguing each one
 * costs and how often it works. Never empty while anything applies, and
 * plainly empty when nothing does. */
typedef struct life_relief {
  uint8_t available[10];  /* life_relief_label names each */
  int64_t cost_cents[10];
  int32_t odds_bps[10];
  uint8_t count;
  uint8_t represented;
  uint16_t years_present;
} life_relief;

life_status life_person_family(const life_world *world, life_person person, life_family *out);
life_status life_person_placement(const life_world *world, life_person person, life_placement *out);
life_status life_person_standing(const life_world *world, life_person person, life_standing *out);
life_status life_person_papers(const life_world *world, life_person person, life_papers *out);
life_status life_person_relief(const life_world *world, life_person person, life_relief *out);
/* Leaving, either way. Voluntary avoids the longest bar on returning. */
life_status life_person_depart(life_world *world, life_person person, uint8_t voluntary);

/* Every string below is static and must never be freed. */
const char *life_given_name(uint16_t packed_name);
const char *life_family_name(uint16_t index);
const char *life_stage_label(uint8_t stage);
const char *life_trait_label(uint8_t trait);
const char *life_aptitude_label(uint8_t aptitude);
const char *life_need_label(uint8_t need);
const char *life_milestone_label(uint8_t milestone);
const char *life_cause_label(uint8_t cause);
const char *life_action_label(uint8_t action);
const char *life_kinship_label(uint8_t kinship);
const char *life_tenure_label(uint8_t tenure);
const char *life_record_label(uint8_t kind);
const char *life_occupation_title(uint16_t occupation_id);
const char *life_credential_label(uint8_t credential);
const char *life_condition_label(uint8_t condition);
const char *life_hardship_label(uint8_t hardship);
const char *life_exit_label(uint8_t exit);
const char *life_topic_label(uint8_t topic);
const char *life_life_state_label(uint8_t state);
const char *life_account_label(uint8_t category);
const char *life_marital_label(uint8_t status);
const char *life_custody_label(uint8_t custody);
const char *life_grounds_label(uint8_t grounds);
const char *life_placement_label(uint8_t kind);
const char *life_care_reason_label(uint8_t reason);
const char *life_care_support_label(uint8_t support);
const char *life_circle_label(uint8_t circle);
const char *life_meeting_label(uint8_t meeting);
const char *life_chore_label(uint8_t chore);
const char *life_parenthood_label(uint8_t path);
const char *life_status_label(uint8_t status);
const char *life_origin_label(uint8_t origin);
const char *life_sponsor_label(uint8_t sponsor);
const char *life_proceedings_label(uint8_t stage);
const char *life_relief_label(uint8_t relief);
const char *life_status_loss_label(uint8_t reason);
const char *life_after_leaving_label(uint8_t after);

/* What somebody actually says. The engine ships its own words: it writes the
 * line into the caller's buffer, terminated, and returns the length. A host
 * with its own authored bundle keys it on the same line id and ignores this.
 * life_line_max_bytes is the size that is always enough. */
uint32_t life_line_text(uint32_t line_id, char *out, uint32_t capacity);
uint32_t life_line_max_bytes(void);

/* Scratch memory, for a host with no allocator it can share with the engine.
 * A native host passes its own buffers and never calls these; a wasm host
 * cannot, because the module's memory is the only memory there is. The size
 * passed to life_free must be the size that was allocated. */
void *life_alloc(size_t size);
void life_free(void *pointer, size_t size);

#ifdef __cplusplus
}
#endif

#endif /* LIFE_H */
