//! The frozen spine. One header, prefix `life_`, opaque handles only, plain
//! old data across the boundary, and a version every host checks first.
//!
//! Additions append. Nothing is reordered inside a major, because every host
//! crosses this one boundary and churn here breaks all of them at once.
const std = @import("std");
const builtin = @import("builtin");
const fixed = @import("../fixed.zig");
const store_mod = @import("../person/store.zig");
const traits_mod = @import("../person/traits.zig");
const needs_mod = @import("../person/needs.zig");
const aging = @import("../person/aging.zig");
const mortality = @import("../person/mortality.zig");
const namestab = @import("../person/names.zig");
const family = @import("../social/family.zig");
const relation = @import("../social/relation.zig");
const timeline_mod = @import("../timeline/timeline.zig");
const household_mod = @import("../household/household.zig");
const world_mod = @import("../world/world.zig");
const snapshot = @import("../persist/snapshot.zig");
const living = @import("../world/living.zig");
const ledger = @import("../money/ledger.zig");
const credit_mod = @import("../money/credit.zig");
const career = @import("../work/career.zig");
const school_mod = @import("../school/school.zig");
const health_mod = @import("../health/health.zig");
const hardship_mod = @import("../event/hardship.zig");
const lifemap = @import("../timeline/lifemap.zig");
const branch_mod = @import("../timeline/branch.zig");
const topic_mod = @import("../dialogue/topic.zig");
const select_mod = @import("../dialogue/select.zig");
const lines_mod = @import("../dialogue/lines.zig");
const credential_mod = @import("../school/credential.zig");
const marriage_mod = @import("../social/marriage.zig");
const placement_mod = @import("../household/placement.zig");
const immigration_mod = @import("../civic/immigration.zig");
const reputation_mod = @import("../social/reputation.zig");
const parenthood_mod = @import("../social/parenthood.zig");
const chores_mod = @import("../household/chores.zig");
const relation_mod = @import("../social/relation.zig");

const World = world_mod.World;

pub const abi_major: u32 = 0;

/// Every operation the header exports, named once. The minor number is
/// stamped from this list plus the field count of every surface struct, so a
/// field appended to something the engine writes into moves the number on its
/// own and a baseline whose surface changed cannot stand still.
pub const abi_functions = [_][]const u8{
    "life_abi_version",
    "life_leak_check",
    "life_abi_struct_count",
    "life_abi_struct_name",
    "life_abi_struct_bytes",
    "life_world_create",
    "life_world_destroy",
    "life_world_begin_life",
    "life_world_advance",
    "life_world_report_step",
    "life_world_now",
    "life_world_date",
    "life_world_set_focus",
    "life_world_focus",
    "life_world_set_distance",
    "life_person_sheet",
    "life_person_act",
    "life_person_alive",
    "life_person_summary",
    "life_world_record_decision",
    "life_world_branch_points",
    "life_world_timeline_count",
    "life_world_timeline_at",
    "life_world_drain_events",
    "life_world_snapshot",
    "life_world_restore",
    "life_world_hash",
    "life_kinship",
    "life_person_relationship",
    "life_person_household",
    "life_household_members",
    "life_role_label",
    "life_given_name",
    "life_family_name",
    "life_stage_label",
    "life_trait_label",
    "life_aptitude_label",
    "life_need_label",
    "life_milestone_label",
    "life_cause_label",
    "life_action_label",
    "life_kinship_label",
    "life_tenure_label",
    "life_record_label",
    "life_person_money",
    "life_person_work",
    "life_person_education",
    "life_person_health",
    "life_person_hardship",
    "life_world_life_map",
    "life_world_branch",
    "life_person_topics",
    "life_occupation_title",
    "life_credential_label",
    "life_condition_label",
    "life_hardship_label",
    "life_exit_label",
    "life_topic_label",
    "life_life_state_label",
    "life_account_label",
    "life_person_family",
    "life_person_placement",
    "life_person_standing",
    "life_marital_label",
    "life_custody_label",
    "life_grounds_label",
    "life_placement_label",
    "life_care_reason_label",
    "life_circle_label",
    "life_meeting_label",
    "life_chore_label",
    "life_parenthood_label",
    "life_care_support_label",
    "life_person_papers",
    "life_person_relief",
    "life_person_depart",
    "life_status_label",
    "life_origin_label",
    "life_sponsor_label",
    "life_proceedings_label",
    "life_relief_label",
    "life_status_loss_label",
    "life_after_leaving_label",
    "life_line_text",
    "life_line_max_bytes",
    "life_alloc",
    "life_free",
};

/// The structs that cross the boundary. Their layouts are asserted below and
/// documented byte for byte in the header.
pub const abi_surface_types = [_]type{
    WorldDesc,
    BirthDesc,
    TickReport,
    Sheet,
    Action,
    Event,
    Summary,
    Relationship,
    HouseholdView,
    Decision,
    Record,
    DateParts,
    MoneyView,
    WorkView,
    EducationView,
    HealthView,
    HardshipView,
    RouteView,
    TopicView,
    FamilyView,
    PlacementView,
    StandingView,
    PapersView,
    ReliefView,
};

fn surfaceFieldCount() u32 {
    var total: u32 = 0;
    for (abi_surface_types) |T| total += @intCast(@typeInfo(T).@"struct".field_types.len);
    return total;
}

pub const abi_minor: u32 = @intCast(abi_functions.len + surfaceFieldCount());

pub const Status = enum(i32) {
    ok = 0,
    invalid = -1,
    out_of_memory = -2,
    not_found = -3,
    not_permitted = -4,
    full = -5,
    again = -6,
    unsupported = -7,
};

fn statusOf(err: anyerror) Status {
    return switch (err) {
        error.OutOfMemory => .out_of_memory,
        error.NoSuchPerson => .not_found,
        error.NotPermitted, error.RomanceRefused => .not_permitted,
        error.StoreFull,
        error.EdgesFull,
        error.EpisodesFull,
        error.HouseholdsFull,
        error.HouseholdFull,
        error.TimelineFull,
        error.InputLogFull,
        error.TooManyChildren,
        error.CapacityExceeded,
        => .full,
        error.Truncated, error.BadMagic, error.UnsupportedVersion => .invalid,
        else => .invalid,
    };
}

/// A freestanding wasm module has no operating system under it, so the leak
/// checking allocator cannot be instantiated there at all: it reaches for
/// threads and for a random source the target does not have.
const hosted = !(builtin.target.cpu.arch.isWasm() and builtin.target.os.tag == .freestanding);

/// One allocator for every world a host creates. A debug build uses the
/// leak checking allocator so a running host reports on teardown, which is the
/// running-scenario half of the leak gate.
const DebugAllocator = if (hosted) std.heap.DebugAllocator(.{}) else void;
var debug_allocator: DebugAllocator = if (hosted) .init else {};

fn allocator() std.mem.Allocator {
    if (!hosted) return std.heap.wasm_allocator;
    return switch (builtin.mode) {
        .Debug, .ReleaseSafe => debug_allocator.allocator(),
        else => std.heap.smp_allocator,
    };
}

/// Scratch memory, for a host that has no allocator it can share with the
/// engine. A native host passes its own buffers and never calls these; a wasm
/// host cannot, because the module's memory is the only memory there is. The
/// size handed to life_free must be the size that was allocated.
pub export fn life_alloc(size: usize) ?[*]u8 {
    if (size == 0) return null;
    const bytes = allocator().alloc(u8, size) catch return null;
    return bytes.ptr;
}

pub export fn life_free(pointer: ?[*]u8, size: usize) void {
    const p = pointer orelse return;
    if (size == 0) return;
    allocator().free(p[0..size]);
}

/// Reports whether the engine has leaked anything, for a host that wants to
/// assert it at teardown. Always false in a release build, where the leak
/// checking allocator is not in play.
pub export fn life_leak_check() bool {
    if (!hosted) return false;
    return switch (builtin.mode) {
        .Debug, .ReleaseSafe => debug_allocator.detectLeaks() != 0,
        else => false,
    };
}

pub const WorldDesc = extern struct {
    seed: u64 = 1,
    start_minute: u64 = 0,
    people: u32 = 4096,
    edges: u32 = 32768,
    episodes: u32 = 32768,
    households: u32 = 1024,
    timeline: u32 = 8192,
    events: u32 = 256,
    input_log: u32 = 8192,
    max_degree: u16 = 256,
    episodes_per_person: u16 = 64,
    step_budget_ns: u64 = 2_000_000,
};

pub const BirthDesc = extern struct {
    mother: u64 = 0,
    father: u64 = 0,
    household: u32 = 0,
    household_income_cents: u32 = 300_000,
    region: u16 = 1,
    tenure: u8 = @intFromEnum(household_mod.Tenure.renting),
    synthesise_parents: u8 = 1,
    /// Set when the life begins outside the setting. Zero leaves it here.
    arrival_status: u8 = 0,
    arrival_origin: u8 = 0,
    arrival_sponsor: u8 = 0,
    arrival_age_years: u8 = 0,
    arrival_fears_return: u8 = 0,
    begins_outside: u8 = 0,
};

pub const TickReport = extern struct {
    minutes: u64 = 0,
    days: u32 = 0,
    months: u32 = 0,
    fine_people: u32 = 0,
    coarse_people: u32 = 0,
    deaths: u32 = 0,
    births: u32 = 0,
    events_dropped: u32 = 0,
    degrade: u8 = 0,
};

pub const Sheet = extern struct {
    person: u64 = 0,
    household: u32 = 0,
    age_months: u32 = 0,
    milestones: u32 = 0,
    age_years: u16 = 0,
    region: u16 = 0,
    given_name: u16 = 0,
    family_name: u16 = 0,
    relationships: u16 = 0,
    memories: u16 = 0,
    alive: u8 = 0,
    stage: u8 = 0,
    sex: u8 = 0,
    needs_pressing: u8 = 0,
    death_cause: u8 = 0,
    traits: [traits_mod.Trait.count]i32 = @splat(fixed.half),
    aptitudes: [traits_mod.Aptitude.count]i32 = @splat(fixed.half),
    needs: [needs_mod.Need.count]i32 = @splat(fixed.one),
    performance_penalty: i32 = 0,
    mood: i32 = fixed.half,
    stress: i32 = 0,
    chronic: i32 = 0,
    isolation: i32 = fixed.one,
};

pub const Action = extern struct {
    target: u64 = 0,
    place: u32 = 0,
    detail: u32 = 0,
    kind: u8 = 0,
};

pub const Event = extern struct {
    minute: u64 = 0,
    person: u64 = 0,
    other: u64 = 0,
    detail: u32 = 0,
    kind: u8 = 0,
};

pub const Summary = extern struct {
    born_minute: u64 = 0,
    died_minute: u64 = 0,
    years: u16 = 0,
    homes: u16 = 0,
    occupations: u16 = 0,
    children: u16 = 0,
    graduations: u16 = 0,
    relationships: u16 = 0,
    hardships_entered: u16 = 0,
    times_started_over: u16 = 0,
    achievements: u16 = 0,
    chapter_moments: u16 = 0,
};

pub const Relationship = extern struct {
    other: u64 = 0,
    closeness: i32 = 0,
    trust: i32 = 0,
    affection: i32 = 0,
    attraction: i32 = 0,
    tension: i32 = 0,
    obligation: i32 = 0,
    kind: u8 = 0,
    present: u8 = 0,
};

pub const HouseholdView = extern struct {
    id: u32 = 0,
    income_cents: u32 = 0,
    housing_cost_cents: u32 = 0,
    housing_burden: i32 = 0,
    attention: i32 = 0,
    region: u16 = 0,
    member_count: u8 = 0,
    adults: u8 = 0,
    children: u8 = 0,
    tenure: u8 = 0,
};

pub const Decision = extern struct {
    tick: u64 = 0,
    minute: u64 = 0,
    detail: u32 = 0,
    age_years: u16 = 0,
    taken: u8 = 0,
    option_count: u8 = 0,
    options: [timeline_mod.max_options]u32 = @splat(0),
};

pub const Record = extern struct {
    tick: u64 = 0,
    minute: u64 = 0,
    person: u64 = 0,
    other: u64 = 0,
    place: u32 = 0,
    detail: u32 = 0,
    media: u32 = 0,
    age_years: u16 = 0,
    region: u16 = 0,
    kind: u8 = 0,
    stage: u8 = 0,
};

/// The budget, as a host draws it. Every figure is whole cents.
pub const MoneyView = extern struct {
    liquid_cents: i64 = 0,
    debt_cents: i64 = 0,
    net_worth_cents: i64 = 0,
    month_income_cents: i64 = 0,
    month_expense_cents: i64 = 0,
    lifetime_income_cents: i64 = 0,
    lifetime_expense_cents: i64 = 0,
    /// By the categories a budget groups into, in the order
    /// life_account_label reports for a category index.
    by_category_cents: [ledger.Category.count]i64 = @splat(0),
    credit_score: u16 = 0,
    credit_band: u8 = 0,
    delinquency: u8 = 0,
    coverage: u8 = 0,
};

pub const WorkView = extern struct {
    monthly_wage_cents: i64 = 0,
    occupation_id: u16 = 0,
    months_in_role: u16 = 0,
    total_experience_months: u16 = 0,
    hours_per_week: u8 = 0,
    performance: i32 = 0,
    manager_opinion: i32 = 0,
    attendance_occurrences: u8 = 0,
    discipline: u8 = 0,
    separation: u8 = 0,
    searching: u8 = 0,
    months_searching: u16 = 0,
    shift: u8 = 0,
    family: u8 = 0,
};

pub const EducationView = extern struct {
    credential: u8 = 0,
    enrolled: u8 = 0,
    institution_kind: u8 = 0,
    toward: u8 = 0,
    part_time: u8 = 0,
    left_early: u8 = 0,
    progress_bps: i32 = 0,
    credits_earned: u16 = 0,
    gpa_centis: u16 = 0,
    courses_taken: u16 = 0,
    failures: u16 = 0,
    months_out: u16 = 0,
    /// Every credential ever earned, as a bitmask by credential index.
    earned_mask: u16 = 0,
    licences_mask: u32 = 0,
};

pub const HealthView = extern struct {
    /// Active and treated conditions, as bitmasks by condition index.
    active_mask: u32 = 0,
    treated_mask: u32 = 0,
    chronic_load: i32 = 0,
    capacity_penalty: i32 = 0,
    mood: i32 = 0,
    stress: i32 = 0,
    dependency: i32 = 0,
    conditions_had: u16 = 0,
    relapses: u16 = 0,
    clean_months: u16 = 0,
    in_treatment: u8 = 0,
    avoided_visits: u16 = 0,
};

pub const HardshipView = extern struct {
    hardship: u8 = 0,
    months_in: u16 = 0,
    /// The exit being worked, plus one. Zero means none chosen yet.
    working_exit: u8 = 0,
    months_toward_exit: u16 = 0,
    exits_taken: u16 = 0,
    /// Zero when it is already compounding, and 0xffff when it never will.
    months_until_compounding: u16 = 0,
    /// The pressures currently on this person, by pressure index.
    pressures_mask: u32 = 0,
    /// Up to six ways out, as exit indices.
    exits: [hardship_mod.max_exits]u8 = @splat(0),
    exit_count: u8 = 0,
};

/// One reachable route on the Life Map, with what it costs this person.
pub const RouteView = extern struct {
    total_money_cents: i64 = 0,
    forgone_income_cents: i64 = 0,
    total_months: u16 = 0,
    risk_bps: i32 = 0,
    destination: u8 = 0,
    obstacle: u8 = 0,
    step_count: u8 = 0,
    /// The states each step passes through.
    steps: [4]u8 = @splat(0),
};

pub const TopicView = extern struct {
    weight: i32 = 0,
    topic: u8 = 0,
    /// The line address the engine selected. The engine's own words for it are
    /// read with life_line_text; a host with its own authored bundle can key
    /// that bundle on this instead.
    line_id: u32 = 0,
};

/// Who somebody is with, who they are responsible for, and what outlived the
/// marriage. Every figure is whole cents.
pub const FamilyView = extern struct {
    spouse: u64 = 0,
    child_support_cents: i64 = 0,
    spousal_support_cents: i64 = 0,
    arrears_cents: i64 = 0,
    legal_cost_cents: i64 = 0,
    began_minute: u64 = 0,
    ended_minute: u64 = 0,
    years_married: u16 = 0,
    spousal_support_months_left: u16 = 0,
    children_under_eighteen: u8 = 0,
    children_total: u8 = 0,
    status: u8 = 0,  // life_marital_label names it
    grounds: u8 = 0,  // life_grounds_label names it
    stage: u8 = 0,
    custody: u8 = 0,  // life_custody_label names it
    contested: u8 = 0,
    enforced: u8 = 0,
    /// Where they met, carried for the life of the relationship.
    met_at: u8 = 0,
};

/// Where a childhood is being spent when it is not at home, and what leaving
/// care looks like from here.
pub const PlacementView = extern struct {
    household: u32 = 0,
    months_here: u16 = 0,
    months_in_care: u16 = 0,
    plan_months_done: u16 = 0,
    plan_months_needed: u16 = 0,
    kind: u8 = 0,  // life_placement_label names it
    reason: u8 = 0,  // life_care_reason_label names it
    placements: u8 = 0,
    siblings_together: u8 = 0,
    rights_terminated: u8 = 0,
    extended_support: u8 = 0,
    in_care: u8 = 0,
    instability: i32 = 0,
    /// The outlook on leaving, in basis points, which is a probability and not
    /// a verdict.
    homeless_within_a_year_bps: i32 = 0,
    has_credential_bps: i32 = 0,
    engaged_at_21_bps: i32 = 0,
    has_a_lasting_adult: u8 = 0,
    /// What they can reach for, as support indices.
    supports: [8]u8 = @splat(0),
    support_count: u8 = 0,
};

/// How somebody is spoken of, circle by circle. They do not average: a person
/// can be respected at work and finished at church.
pub const StandingView = extern struct {
    value: [reputation_mod.Circle.count]i32 = @splat(fixed.half),
    quiet_months: [reputation_mod.Circle.count]u16 = @splat(0),
    /// Plus one, so zero means nowhere in particular.
    best_circle: u8 = 0,
    worst_circle: u8 = 0,
    dating_pool: i32 = 0,
};

/// Who is permitted to be here, on what terms and for how long. For most of
/// the country this says citizen by birth and is never read again.
pub const PapersView = extern struct {
    status: u8 = 0,  // life_status_label names it
    origin: u8 = 0,  // life_origin_label names it
    sponsor: u8 = 0,  // life_sponsor_label names it
    proceedings: u8 = 0,  // life_proceedings_label names it
    relief_used: u8 = 0,  // life_relief_label names it
    after_leaving: u8 = 0,  // life_after_leaving_label names it
    may_work: u8 = 0,
    tied_to_one_employer: u8 = 0,
    works_without_permission: u8 = 0,
    permanent: u8 = 0,
    precarious: u8 = 0,
    departed: u8 = 0,
    arrived: u8 = 0,
    credential_unrecognised: u8 = 0,
    renewal_refused: u8 = 0,
    bar_years: u8 = 0,
    hours_cap: u8 = 0,
    renewals: u16 = 0,
    months_present: u32 = 0,
    months_in_queue: u32 = 0,
    /// Months still to wait in the queue, or the sentinel when nobody is
    /// sponsoring and there is no queue to stand in.
    queue_months_remaining: u32 = 0,
    months_in_proceedings: u16 = 0,
    arrives_at_age_years: u8 = 0,
    naturalisation_reason: u8 = 0,
    naturalisation_eligible: u8 = 0,
    expires_minute: u64 = 0,
    renewal_cost_cents: i64 = 0,
    fees_paid_cents: i64 = 0,
    naturalisation_cost_cents: i64 = 0,
};

/// Everything available to somebody facing removal, with what arguing each one
/// costs. Never empty while anything applies, and plainly empty when nothing
/// does.
pub const ReliefView = extern struct {
    available: [immigration_mod.Relief.count]u8 = @splat(0),
    cost_cents: [immigration_mod.Relief.count]i64 = @splat(0),
    odds_bps: [immigration_mod.Relief.count]i32 = @splat(0),
    count: u8 = 0,
    represented: u8 = 0,
    years_present: u16 = 0,
};

pub const DateParts = extern struct {
    year: i32 = 0,
    month: u8 = 0,
    day: u8 = 0,
    hour: u8 = 0,
    minute: u8 = 0,
    weekday: u8 = 0,
    in_school_session: u8 = 0,
    holiday: u8 = 0,
};

pub export fn life_abi_version() u32 {
    return (abi_major << 16) | abi_minor;
}

pub export fn life_abi_struct_count() u32 {
    return abi_surface_types.len;
}

pub export fn life_abi_struct_name(index: u32) ?[*:0]const u8 {
    if (index >= abi_surface_types.len) return null;
    inline for (abi_surface_types, 0..) |T, i| {
        if (i == index) return @typeName(T);
    }
    return null;
}

pub export fn life_abi_struct_bytes(index: u32) u32 {
    if (index >= abi_surface_types.len) return 0;
    inline for (abi_surface_types, 0..) |T, i| {
        if (i == index) return @sizeOf(T);
    }
    return 0;
}

pub export fn life_world_create(desc: ?*const WorldDesc, out: ?**World) Status {
    const slot = out orelse return .invalid;
    const d = desc orelse return .invalid;
    const calendar = @import("../time/calendar.zig");
    // A zero means the documented default, not the smallest legal value. C has
    // no default initialisers, so a host that memsets its description and sets
    // only a seed is the common case, and it has to get a usable world rather
    // than one that is full on the second person.
    const fallback: WorldDesc = .{};
    const config: world_mod.Config = .{
        .seed = d.seed,
        .start_minute = if (d.start_minute == 0) calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 }) else d.start_minute,
        .people = @max(if (d.people == 0) fallback.people else d.people, 8),
        .edges = @max(if (d.edges == 0) fallback.edges else d.edges, 16),
        .max_degree = @max(if (d.max_degree == 0) fallback.max_degree else d.max_degree, 4),
        .episodes = @max(if (d.episodes == 0) fallback.episodes else d.episodes, 16),
        .episodes_per_person = @max(if (d.episodes_per_person == 0) fallback.episodes_per_person else d.episodes_per_person, 4),
        .households = @max(if (d.households == 0) fallback.households else d.households, 2),
        .timeline = @max(if (d.timeline == 0) fallback.timeline else d.timeline, 16),
        .events = @max(if (d.events == 0) fallback.events else d.events, 8),
        .input_log = @max(if (d.input_log == 0) fallback.input_log else d.input_log, 8),
        .step_budget_ns = if (d.step_budget_ns == 0) fallback.step_budget_ns else d.step_budget_ns,
    };
    const world = World.create(allocator(), config) catch |err| return statusOf(err);
    slot.* = world;
    return .ok;
}

pub export fn life_world_destroy(world: ?*World) void {
    if (world) |w| w.destroy();
}

pub export fn life_world_begin_life(world: ?*World, desc: ?*const BirthDesc, out: ?*u64) Status {
    const w = world orelse return .invalid;
    const d = desc orelse return .invalid;
    const slot = out orelse return .invalid;
    const person = w.beginLife(.{
        .region = d.region,
        .household_income_cents = d.household_income_cents,
        .tenure = @enumFromInt(d.tenure),
        .mother = d.mother,
        .father = d.father,
        .household = d.household,
        .synthesise_parents = d.synthesise_parents != 0,
        .arrival = if (d.begins_outside != 0) .{
            .status = @enumFromInt(@min(d.arrival_status, immigration_mod.Status.count - 1)),
            .origin = @enumFromInt(@min(d.arrival_origin, immigration_mod.Origin.count - 1)),
            .sponsor = @enumFromInt(@min(d.arrival_sponsor, immigration_mod.Sponsor.count - 1)),
            .age_years = d.arrival_age_years,
            .fears_return = d.arrival_fears_return != 0,
        } else null,
    }) catch |err| return statusOf(err);
    slot.* = person;
    return .ok;
}

pub export fn life_world_advance(world: ?*World, minutes: u64, out: ?*TickReport) Status {
    const w = world orelse return .invalid;
    const report = living.advance(w, minutes);
    if (out) |slot| {
        slot.* = .{
            .minutes = report.minutes,
            .days = report.days,
            .months = report.months,
            .fine_people = report.fine_people,
            .coarse_people = report.coarse_people,
            .deaths = report.deaths,
            .births = report.births,
            .events_dropped = report.events_dropped,
            .degrade = @intFromEnum(report.degrade),
        };
    }
    return .ok;
}

pub export fn life_world_report_step(world: ?*World, step_ns: u64) void {
    if (world) |w| w.reportStep(step_ns);
}

pub export fn life_world_now(world: ?*const World) u64 {
    const w = world orelse return 0;
    return w.now();
}

pub export fn life_world_date(world: ?*const World, out: ?*DateParts) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const calendar = @import("../time/calendar.zig");
    const minute = w.now();
    const date = calendar.dateOfMinute(minute);
    slot.* = .{
        .year = date.year,
        .month = date.month,
        .day = date.day,
        .hour = calendar.hourOfMinute(minute),
        .minute = @intCast(calendar.minuteOfDay(minute) % 60),
        .weekday = @intFromEnum(calendar.weekdayOfMinute(minute)),
        .in_school_session = @intFromBool(calendar.inSchoolSession(date)),
        .holiday = if (calendar.holidayOn(date)) |h| @as(u8, @intFromEnum(h)) + 1 else 0,
    };
    return .ok;
}

pub export fn life_world_set_focus(world: ?*World, person: u64) Status {
    const w = world orelse return .invalid;
    if (w.people.resolve(person) == null) return .not_found;
    w.focus = person;
    return .ok;
}

pub export fn life_world_focus(world: ?*const World) u64 {
    const w = world orelse return 0;
    return w.focus;
}

/// How far a person is from the player, in the host's own terms. Zero never
/// thins, which is the one guarantee the cadence ladder makes.
pub export fn life_world_set_distance(world: ?*World, person: u64, distance: u8) Status {
    const w = world orelse return .invalid;
    if (w.people.resolve(person) == null) return .not_found;
    w.setDistance(person, distance);
    return .ok;
}

pub export fn life_person_sheet(world: ?*const World, person: u64, out: ?*Sheet) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const card = w.sheet(person) orelse return .not_found;
    slot.* = .{
        .person = card.person,
        .household = card.household,
        .age_months = card.age_months,
        .milestones = card.milestones,
        .age_years = card.age_years,
        .region = card.region,
        .given_name = card.given_name,
        .family_name = card.family_name,
        .relationships = card.relationships,
        .memories = card.memories,
        .alive = @intFromBool(card.alive),
        .stage = @intFromEnum(card.stage),
        .sex = @intFromEnum(card.sex),
        .needs_pressing = card.needs_pressing,
        .death_cause = @intFromEnum(card.death_cause),
        .traits = card.traits,
        .aptitudes = card.aptitudes,
        .needs = card.needs,
        .performance_penalty = card.performance_penalty,
        .mood = card.mood,
        .stress = card.stress,
        .chronic = card.chronic,
        .isolation = card.isolation,
    };
    return .ok;
}

pub export fn life_person_act(world: ?*World, person: u64, action: ?*const Action) Status {
    const w = world orelse return .invalid;
    const a = action orelse return .invalid;
    w.act(person, .{
        .kind = @enumFromInt(a.kind),
        .target = a.target,
        .place = a.place,
        .detail = a.detail,
    }) catch |err| return statusOf(err);
    return .ok;
}

pub export fn life_person_alive(world: ?*const World, person: u64) bool {
    const w = world orelse return false;
    return w.people.isAlive(person);
}

pub export fn life_person_summary(world: ?*const World, person: u64, out: ?*Summary) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    if (w.people.resolve(person) == null) return .not_found;
    const s = w.summary(person);
    slot.* = .{
        .born_minute = s.born_minute,
        .died_minute = s.died_minute,
        .years = s.years,
        .homes = s.homes,
        .occupations = s.occupations,
        .children = s.children,
        .graduations = s.graduations,
        .relationships = s.relationships,
        .hardships_entered = s.hardships_entered,
        .times_started_over = s.times_started_over,
        .achievements = s.achievements,
        .chapter_moments = s.chapter_moments,
    };
    return .ok;
}

pub export fn life_world_record_decision(
    world: ?*World,
    person: u64,
    taken: u8,
    options: ?[*]const u32,
    option_count: u32,
    detail: u32,
) Status {
    const w = world orelse return .invalid;
    const n = @min(option_count, timeline_mod.max_options);
    const slice: []const u32 = if (options) |ptr| ptr[0..n] else &[_]u32{};
    _ = w.recordDecision(person, taken, slice, detail) catch |err| return statusOf(err);
    return .ok;
}

pub export fn life_world_branch_points(world: ?*const World, person: u64, out: ?[*]Decision, capacity: u32) u32 {
    const w = world orelse return 0;
    const buf = out orelse return 0;
    var scratch: [64]timeline_mod.Record = undefined;
    const n = w.records.branchPoints(person, scratch[0..@min(capacity, scratch.len)]);
    for (scratch[0..n], 0..) |record, i| {
        buf[i] = .{
            .tick = record.tick,
            .minute = record.minute,
            .detail = record.detail,
            .age_years = record.age_years,
            .taken = record.taken,
            .option_count = record.option_count,
            .options = record.options,
        };
    }
    return @intCast(n);
}

pub export fn life_world_timeline_count(world: ?*const World) u32 {
    const w = world orelse return 0;
    return w.records.len;
}

pub export fn life_world_timeline_at(world: ?*const World, index: u32, out: ?*Record) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const record = w.records.at(index) orelse return .not_found;
    slot.* = .{
        .tick = record.tick,
        .minute = record.minute,
        .person = record.person,
        .other = record.other,
        .place = record.place,
        .detail = record.detail,
        .media = record.media,
        .age_years = record.age_years,
        .region = record.region,
        .kind = @intFromEnum(record.kind),
        .stage = @intFromEnum(record.stage),
    };
    return .ok;
}

pub export fn life_world_drain_events(world: ?*World, out: ?[*]Event, capacity: u32, dropped: ?*u32) u32 {
    const w = world orelse return 0;
    const buf = out orelse return 0;
    var scratch: [128]world_mod.Event = undefined;
    const want = @min(capacity, scratch.len);
    var lost: u32 = 0;
    const n = w.drainEvents(scratch[0..want], &lost);
    if (dropped) |slot| slot.* = lost;
    for (scratch[0..n], 0..) |event, i| {
        buf[i] = .{
            .minute = event.minute,
            .person = event.person,
            .other = event.other,
            .detail = event.detail,
            .kind = @intFromEnum(event.kind),
        };
    }
    return n;
}

/// Writes the save into the caller's buffer. The engine does no file IO, so
/// the host owns the file. Answers `again` with the needed size when the
/// buffer is short, so a caller sizes once rather than guessing.
pub export fn life_world_snapshot(world: ?*const World, out: ?[*]u8, capacity: usize, out_len: ?*usize) Status {
    const w = world orelse return .invalid;
    const len_slot = out_len orelse return .invalid;
    const bytes = snapshot.write(w, allocator()) catch |err| return statusOf(err);
    defer allocator().free(bytes);
    len_slot.* = bytes.len;
    if (out == null or capacity < bytes.len) return .again;
    @memcpy(out.?[0..bytes.len], bytes);
    return .ok;
}

pub export fn life_world_restore(bytes: ?[*]const u8, len: usize, out: ?**World) Status {
    const src = bytes orelse return .invalid;
    const slot = out orelse return .invalid;
    const world = snapshot.read(allocator(), src[0..len]) catch |err| return statusOf(err);
    slot.* = world;
    return .ok;
}

pub export fn life_world_hash(world: ?*const World, out: ?*u64) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    slot.* = snapshot.hash(w, allocator()) catch |err| return statusOf(err);
    return .ok;
}

pub export fn life_kinship(world: ?*const World, a: u64, b: u64) u8 {
    const w = world orelse return 0;
    return @intFromEnum(w.kinship(a, b));
}

pub export fn life_person_relationship(world: ?*const World, from: u64, to: u64, out: ?*Relationship) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const edge = w.edges.get(&w.people, from, to, w.today()) orelse {
        slot.* = .{ .other = to, .present = 0 };
        return .not_found;
    };
    slot.* = .{
        .other = to,
        .closeness = edge.closeness,
        .trust = edge.trust,
        .affection = edge.affection,
        .attraction = edge.attraction,
        .tension = edge.tension,
        .obligation = edge.obligation,
        .kind = @intFromEnum(edge.kind),
        .present = 1,
    };
    return .ok;
}

pub export fn life_person_household(world: ?*const World, person: u64, out: ?*HouseholdView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const h = w.households.get(w.people.household[idx]) orelse return .not_found;
    slot.* = .{
        .id = h.id,
        .income_cents = h.income_cents,
        .housing_cost_cents = h.housing_cost_cents,
        .housing_burden = h.housingBurden(),
        .attention = h.attention,
        .region = h.region,
        .member_count = h.member_count,
        .adults = h.adults(),
        .children = h.childrenCount(),
        .tenure = @intFromEnum(h.tenure),
    };
    return .ok;
}

/// The ids of everyone in this person's household and what each of them is to
/// it. A host rendering a house needs the ids before it can place anyone;
/// life_person_household returns counts only, and life_kinship needs both ids
/// before it can answer. The person asked about is included in the list.
/// Writes up to capacity entries and returns the member count, which may be
/// larger than what was written.
pub export fn life_household_members(world: ?*const World, person: u64, out_people: ?[*]u64, out_roles: ?[*]u8, capacity: u32) u32 {
    const w = world orelse return 0;
    const idx = w.people.resolve(person) orelse return 0;
    const h = w.households.get(w.people.household[idx]) orelse return 0;
    const room = @min(@as(usize, capacity), h.member_count);
    if (out_people) |people| {
        for (0..room) |i| people[i] = h.members[i];
    }
    if (out_roles) |roles| {
        for (0..room) |i| roles[i] = @intFromEnum(h.roles[i]);
    }
    return h.member_count;
}

/// Names a Role value from life_household_members.
pub export fn life_role_label(role: u8) [*:0]const u8 {
    if (role > @intFromEnum(household_mod.Role.relative)) return cstr("unknown");
    return cstr(household_mod.Role.label(@enumFromInt(role)));
}

pub export fn life_given_name(packed_name: u16) [*:0]const u8 {
    return cstr(namestab.givenName(packed_name));
}

pub export fn life_family_name(index: u16) [*:0]const u8 {
    return cstr(namestab.familyName(index));
}

/// Every label the engine can hand out is a static string, so nothing crosses
/// the boundary that the caller has to free.
fn cstr(text: []const u8) [*:0]const u8 {
    // Every table in the engine is a string literal, which is already
    // sentinel terminated; this re-states that for the C side.
    return @ptrCast(text.ptr);
}

pub export fn life_stage_label(stage: u8) [*:0]const u8 {
    if (stage > @intFromEnum(store_mod.Stage.ended)) return cstr("unknown");
    return cstr(aging.stageLabel(@enumFromInt(stage)));
}

pub export fn life_trait_label(trait: u8) [*:0]const u8 {
    if (trait >= traits_mod.Trait.count) return cstr("unknown");
    return cstr(traits_mod.label(@enumFromInt(trait)));
}

pub export fn life_aptitude_label(aptitude: u8) [*:0]const u8 {
    if (aptitude >= traits_mod.Aptitude.count) return cstr("unknown");
    return cstr(traits_mod.labelApt(@enumFromInt(aptitude)));
}

pub export fn life_need_label(need: u8) [*:0]const u8 {
    if (need >= needs_mod.Need.count) return cstr("unknown");
    return cstr(needs_mod.label(@enumFromInt(need)));
}

pub export fn life_milestone_label(milestone: u8) [*:0]const u8 {
    if (milestone >= aging.Milestone.count) return cstr("unknown");
    return cstr(aging.milestoneLabel(@enumFromInt(milestone)));
}

pub export fn life_cause_label(cause: u8) [*:0]const u8 {
    if (cause >= mortality.Cause.count) return cstr("unknown");
    return cstr(mortality.causeLabel(@enumFromInt(cause)));
}

pub export fn life_action_label(action: u8) [*:0]const u8 {
    if (action > @intFromEnum(world_mod.ActionKind.rest)) return cstr("unknown");
    return cstr(world_mod.ActionKind.label(@enumFromInt(action)));
}

pub export fn life_kinship_label(kinship: u8) [*:0]const u8 {
    if (kinship > @intFromEnum(family.Kinship.in_law)) return cstr("unknown");
    return cstr(family.Kinship.label(@enumFromInt(kinship)));
}

pub export fn life_tenure_label(tenure: u8) [*:0]const u8 {
    if (tenure > @intFromEnum(household_mod.Tenure.unsheltered)) return cstr("unknown");
    return cstr(household_mod.Tenure.label(@enumFromInt(tenure)));
}

pub export fn life_person_family(world: ?*const World, person: u64, out: ?*FamilyView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const record_of = w.marriage[idx];

    var under: u8 = 0;
    var total: u8 = 0;
    var it = w.people.children(person);
    while (it.next()) |child| {
        total +|= 1;
        if (w.people.resolve(child)) |child_idx| {
            if (aging.ageYears(w.people.born_minute[child_idx], w.clock.now) < 18) under +|= 1;
        }
    }

    const edge = if (record_of.spouse != store_mod.nobody)
        w.edges.get(&w.people, person, record_of.spouse, w.today())
    else
        null;

    slot.* = .{
        .spouse = record_of.spouse,
        .child_support_cents = record_of.child_support_cents,
        .spousal_support_cents = record_of.spousal_support_cents,
        .arrears_cents = record_of.arrears_cents,
        .legal_cost_cents = record_of.legal_cost_cents,
        .began_minute = record_of.began_minute,
        .ended_minute = record_of.ended_minute,
        .years_married = @intCast(@min(record_of.yearsMarried(w.clock.now), 1000)),
        .spousal_support_months_left = record_of.spousal_support_months_left,
        .children_under_eighteen = under,
        .children_total = total,
        .status = @intFromEnum(record_of.status),
        .grounds = @intFromEnum(record_of.grounds),
        .stage = @intFromEnum(record_of.stage),
        .custody = @intFromEnum(record_of.custody),
        .contested = @intFromBool(record_of.contested),
        .enforced = @intFromBool(record_of.enforced),
        .met_at = if (edge) |e| @intFromEnum(e.met_at) else 0,
    };
    return .ok;
}

pub export fn life_person_placement(world: ?*const World, person: u64, out: ?*PlacementView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const placement = w.placement[idx];
    const lasting_adult = w.edges.closest(&w.people, person, w.today()) != null;
    const outlook = placement_mod.agingOutOutlook(placement, lasting_adult, w.config.seed, person);

    var view: PlacementView = .{
        .household = placement.household,
        .months_here = placement.months_here,
        .months_in_care = placement.months_in_care,
        .plan_months_done = placement.plan_months_done,
        .plan_months_needed = placement.reason.planMonths(),
        .kind = @intFromEnum(placement.kind),
        .reason = @intFromEnum(placement.reason),
        .placements = placement.placements,
        .siblings_together = @intFromBool(placement.siblings_together),
        .rights_terminated = @intFromBool(placement.rights_terminated),
        .extended_support = @intFromBool(placement.extended_support),
        .in_care = @intFromBool(placement.kind.inCare()),
        .instability = placement.instability(),
        .homeless_within_a_year_bps = @intCast(outlook.homeless_within_a_year_bps),
        .has_credential_bps = @intCast(outlook.has_credential_bps),
        .engaged_at_21_bps = @intCast(outlook.engaged_at_21_bps),
        .has_a_lasting_adult = @intFromBool(outlook.has_a_lasting_adult),
    };
    var supports: [placement_mod.Support.count]placement_mod.Support = undefined;
    const n = placement_mod.supportsFor(placement, &supports);
    for (supports[0..@min(n, view.supports.len)], 0..) |support, i| view.supports[i] = @intFromEnum(support);
    view.support_count = @intCast(@min(n, view.supports.len));
    slot.* = view;
    return .ok;
}

pub export fn life_person_papers(world: ?*const World, person: u64, out: ?*PapersView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const papers = w.papers[idx];
    const circumstances = living.circumstancesOf(w, person, idx);
    const naturalisation = immigration_mod.naturalisationEligible(papers, circumstances);

    slot.* = .{
        .status = @intFromEnum(papers.status),
        .origin = @intFromEnum(papers.origin),
        .sponsor = @intFromEnum(papers.sponsor),
        .proceedings = @intFromEnum(papers.proceedings),
        .relief_used = @intFromEnum(papers.relief_used),
        .after_leaving = @intFromEnum(papers.after),
        .may_work = @intFromBool(papers.status.mayWork()),
        .tied_to_one_employer = @intFromBool(papers.status.tiedToOneEmployer()),
        .works_without_permission = @intFromBool(papers.status.worksWithoutPermission()),
        .permanent = @intFromBool(papers.status.permanent()),
        .precarious = @intFromBool(papers.precarious()),
        .departed = @intFromBool(papers.departed),
        .arrived = @intFromBool(papers.arrived),
        .credential_unrecognised = @intFromBool(papers.credential_unrecognised),
        .renewal_refused = @intFromBool(papers.renewal_refused),
        .bar_years = papers.bar_years,
        .hours_cap = papers.status.hoursCap(),
        .renewals = papers.renewals,
        .months_present = papers.months_present,
        .months_in_queue = papers.months_in_queue,
        .queue_months_remaining = immigration_mod.queueMonthsRemaining(papers),
        .months_in_proceedings = papers.months_in_proceedings,
        .arrives_at_age_years = papers.arrives_at_age_years,
        .naturalisation_reason = @intFromEnum(naturalisation.reason),
        .naturalisation_eligible = @intFromBool(naturalisation.eligible),
        .expires_minute = papers.expires_minute,
        .renewal_cost_cents = papers.status.renewalCostCents(),
        .fees_paid_cents = papers.fees_paid_cents,
        .naturalisation_cost_cents = naturalisation.cost_cents,
    };
    return .ok;
}

pub export fn life_person_relief(world: ?*const World, person: u64, out: ?*ReliefView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const circumstances = living.circumstancesOf(w, person, idx);

    var options: [immigration_mod.Relief.count]immigration_mod.Relief = undefined;
    const n = immigration_mod.reliefAvailable(w.papers[idx], circumstances, &options);
    var view: ReliefView = .{
        .count = @intCast(n),
        .represented = @intFromBool(circumstances.represented),
        .years_present = circumstances.years_present,
    };
    for (options[0..n], 0..) |relief, i| {
        view.available[i] = @intFromEnum(relief);
        view.cost_cents[i] = relief.legalCostCents();
        view.odds_bps[i] = @intCast(relief.successBps());
    }
    slot.* = view;
    return .ok;
}

/// Leaving, either way. A host calls this when a player decides to go rather
/// than wait for an order, which is a real decision with a real consequence:
/// no bar, and a life that carries on somewhere else.
pub export fn life_person_depart(world: ?*World, person: u64, voluntary: u8) Status {
    const w = world orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    if (w.papers[idx].departed) return .invalid;
    living.depart(w, person, idx, if (voluntary != 0) .departed_voluntarily else .removed);
    return .ok;
}

pub export fn life_status_label(status: u8) [*:0]const u8 {
    if (status >= immigration_mod.Status.count) return cstr("unknown");
    return cstr(immigration_mod.Status.label(@enumFromInt(status)));
}

pub export fn life_origin_label(origin: u8) [*:0]const u8 {
    if (origin >= immigration_mod.Origin.count) return cstr("unknown");
    return cstr(immigration_mod.Origin.label(@enumFromInt(origin)));
}

pub export fn life_sponsor_label(sponsor: u8) [*:0]const u8 {
    if (sponsor >= immigration_mod.Sponsor.count) return cstr("unknown");
    return cstr(immigration_mod.Sponsor.label(@enumFromInt(sponsor)));
}

pub export fn life_proceedings_label(stage: u8) [*:0]const u8 {
    if (stage >= immigration_mod.Proceedings.count) return cstr("unknown");
    return cstr(immigration_mod.Proceedings.label(@enumFromInt(stage)));
}

pub export fn life_relief_label(relief: u8) [*:0]const u8 {
    if (relief >= immigration_mod.Relief.count) return cstr("unknown");
    return cstr(immigration_mod.Relief.label(@enumFromInt(relief)));
}

pub export fn life_status_loss_label(reason: u8) [*:0]const u8 {
    if (reason >= immigration_mod.LossReason.count) return cstr("unknown");
    return cstr(immigration_mod.LossReason.label(@enumFromInt(reason)));
}

pub export fn life_after_leaving_label(after: u8) [*:0]const u8 {
    if (after >= immigration_mod.AfterLeaving.count) return cstr("unknown");
    return cstr(immigration_mod.AfterLeaving.label(@enumFromInt(after)));
}

pub export fn life_person_standing(world: ?*const World, person: u64, out: ?*StandingView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const standing = w.standing[idx];

    slot.* = .{
        .value = standing.value,
        .quiet_months = standing.quiet_months,
        .best_circle = if (standing.bestCircle()) |circle| @as(u8, @intFromEnum(circle)) + 1 else 0,
        .worst_circle = if (standing.worstCircle()) |circle| @as(u8, @intFromEnum(circle)) + 1 else 0,
        .dating_pool = reputation_mod.datingPool(standing),
    };
    return .ok;
}

pub export fn life_marital_label(status: u8) [*:0]const u8 {
    if (status >= marriage_mod.Status.count) return cstr("unknown");
    return cstr(marriage_mod.Status.label(@enumFromInt(status)));
}

pub export fn life_custody_label(custody: u8) [*:0]const u8 {
    if (custody >= marriage_mod.Custody.count) return cstr("unknown");
    return cstr(marriage_mod.Custody.label(@enumFromInt(custody)));
}

pub export fn life_grounds_label(grounds: u8) [*:0]const u8 {
    if (grounds >= marriage_mod.Grounds.count) return cstr("unknown");
    return cstr(marriage_mod.Grounds.label(@enumFromInt(grounds)));
}

pub export fn life_placement_label(kind: u8) [*:0]const u8 {
    if (kind >= placement_mod.Kind.count) return cstr("unknown");
    return cstr(placement_mod.Kind.label(@enumFromInt(kind)));
}

pub export fn life_care_reason_label(reason: u8) [*:0]const u8 {
    if (reason >= placement_mod.Reason.count) return cstr("unknown");
    return cstr(placement_mod.Reason.label(@enumFromInt(reason)));
}

pub export fn life_care_support_label(support: u8) [*:0]const u8 {
    if (support >= placement_mod.Support.count) return cstr("unknown");
    return cstr(placement_mod.Support.label(@enumFromInt(support)));
}

pub export fn life_circle_label(circle: u8) [*:0]const u8 {
    if (circle >= reputation_mod.Circle.count) return cstr("unknown");
    return cstr(reputation_mod.Circle.label(@enumFromInt(circle)));
}

pub export fn life_meeting_label(meeting: u8) [*:0]const u8 {
    if (meeting >= relation_mod.Meeting.count) return cstr("unknown");
    return cstr(relation_mod.Meeting.label(@enumFromInt(meeting)));
}

pub export fn life_chore_label(chore: u8) [*:0]const u8 {
    if (chore >= chores_mod.Chore.count) return cstr("unknown");
    return cstr(chores_mod.Chore.label(@enumFromInt(chore)));
}

pub export fn life_parenthood_label(path: u8) [*:0]const u8 {
    if (path >= parenthood_mod.Path.count) return cstr("unknown");
    return cstr(parenthood_mod.Path.label(@enumFromInt(path)));
}

pub export fn life_person_money(world: ?*const World, person: u64, out: ?*MoneyView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;

    const month = w.book.month[idx];
    const finance = w.finance[idx];
    const revolving = -w.book.balance(idx, .credit_card);
    const score = credit_mod.score(finance.file, revolving, 200_000, @import("../time/calendar.zig").dateOfMinute(w.clock.now).year);

    slot.* = .{
        .liquid_cents = w.book.liquid(idx),
        .debt_cents = w.book.totalDebt(idx),
        .net_worth_cents = w.book.netWorth(idx),
        .month_income_cents = month.income_cents,
        .month_expense_cents = month.expense_cents,
        .lifetime_income_cents = w.book.lifetime_income[idx],
        .lifetime_expense_cents = w.book.lifetime_expense[idx],
        .by_category_cents = month.by_category,
        .credit_score = score,
        .credit_band = @intFromEnum(credit_mod.bandOf(score)),
        .delinquency = @intFromEnum(finance.file.delinquency),
        .coverage = @intFromEnum(finance.coverage),
    };
    return .ok;
}

pub export fn life_person_work(world: ?*const World, person: u64, out: ?*WorkView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const employment = w.employment[idx];
    const occupation = career.byId(employment.occupation_id);

    slot.* = .{
        .monthly_wage_cents = employment.monthly_wage_cents,
        .occupation_id = employment.occupation_id,
        .months_in_role = employment.months_in_role,
        .total_experience_months = employment.total_experience_months,
        .hours_per_week = employment.hours_per_week,
        .performance = employment.performance,
        .manager_opinion = employment.manager_opinion,
        .attendance_occurrences = w.attendance[idx].occurrences,
        .discipline = @intFromEnum(employment.discipline),
        .separation = @intFromEnum(employment.separation),
        .searching = @intFromBool(employment.searching),
        .months_searching = employment.months_searching,
        .shift = if (occupation) |o| @intFromEnum(o.shift) else 0,
        .family = if (occupation) |o| @intFromEnum(o.family) else 0,
    };
    return .ok;
}

pub export fn life_person_education(world: ?*const World, person: u64, out: ?*EducationView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const education = w.education[idx];

    slot.* = .{
        .credential = @intFromEnum(education.holdings.credential),
        .enrolled = @intFromBool(education.enrolment.active),
        .institution_kind = @intFromEnum(education.enrolment.institution_kind),
        .toward = @intFromEnum(education.enrolment.toward),
        .part_time = @intFromBool(education.enrolment.part_time),
        .left_early = @intFromBool(education.enrolment.left_early),
        .progress_bps = @intCast(education.enrolment.progressBps()),
        .credits_earned = education.transcript.credits_earned,
        .gpa_centis = education.transcript.gpaCentis(),
        .courses_taken = education.transcript.courses_taken,
        .failures = education.transcript.failures,
        .months_out = education.months_out,
        .earned_mask = education.holdings.earned,
        .licences_mask = education.holdings.licences,
    };
    return .ok;
}

pub export fn life_person_health(world: ?*const World, person: u64, out: ?*HealthView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;

    slot.* = .{
        .active_mask = w.health[idx].active,
        .treated_mask = w.health[idx].treated,
        .chronic_load = w.health[idx].chronic_load,
        .capacity_penalty = w.health[idx].capacityPenalty(),
        .mood = w.mind[idx].mood,
        .stress = w.mind[idx].stress,
        .dependency = w.mind[idx].dependency,
        .conditions_had = w.health[idx].conditions_had,
        .relapses = w.mind[idx].relapses,
        .clean_months = w.mind[idx].clean_months,
        .in_treatment = @intFromBool(w.mind[idx].in_treatment),
        .avoided_visits = w.finance[idx].care.avoided_visits,
    };
    return .ok;
}

pub export fn life_person_hardship(world: ?*const World, person: u64, out: ?*HardshipView) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const idx = w.people.resolve(person) orelse return .not_found;
    const progress = w.progress[idx];

    var view: HardshipView = .{
        .hardship = @intFromEnum(progress.hardship),
        .months_in = progress.months_in,
        .working_exit = if (progress.working) |exit| @as(u8, @intFromEnum(exit)) + 1 else 0,
        .months_toward_exit = progress.months_toward_exit,
        .exits_taken = progress.exits_taken,
        .months_until_compounding = progress.monthsUntilCompounding() orelse 0xffff,
        .pressures_mask = w.pressures[idx].bits,
    };
    var exits: [hardship_mod.max_exits]hardship_mod.Exit = undefined;
    const n = hardship_mod.exitsFor(progress.hardship, &exits);
    for (exits[0..n], 0..) |exit, i| view.exits[i] = @intFromEnum(exit);
    view.exit_count = @intCast(n);
    slot.* = view;
    return .ok;
}

/// The Life Map: what is reachable from where this person is, with the cost,
/// the time and the honest obstacle attached to each route.
pub export fn life_world_life_map(world: ?*const World, person: u64, out: ?[*]RouteView, capacity: u32) u32 {
    const w = world orelse return 0;
    const buf = out orelse return 0;
    const idx = w.people.resolve(person) orelse return 0;

    const education = w.education[idx];
    const employment = w.employment[idx];
    const household = w.households.get(w.people.household[idx]);

    // Which life state the person is standing in, from what they are doing.
    const state: lifemap.State = if (education.enrolment.active) switch (education.enrolment.institution_kind) {
        .high => .in_high_school,
        .community_college => .in_community_college,
        .trade_school => .in_trade_school,
        .apprenticeship => .in_apprenticeship,
        .university => .in_university,
        .graduate, .medical, .law => .in_graduate_school,
        else => .school_age,
    } else if (w.progress[idx].hardship == .unsheltered)
        .unsheltered
    else if (w.progress[idx].hardship == .housing_instability)
        .housing_unstable
    else if (w.progress[idx].hardship == .incarceration)
        .inside
    else if (employment.employed()) blk: {
        const occupation = career.byId(employment.occupation_id).?;
        break :blk if (occupation.reports > 50)
            .managing
        else if (occupation.reports > 0)
            .supervising
        else if (occupation.credential == .bachelor or occupation.credential == .professional)
            .working_professional
        else if (occupation.credential != .none)
            .working_skilled
        else
            .working_entry;
    } else if (education.holdings.credential == .none)
        .left_school_early
    else
        .out_of_work;

    const position: lifemap.Position = .{
        .state = state,
        .age_years = @intCast(@min(@import("../person/aging.zig").ageYears(w.people.born_minute[idx], w.clock.now), 1000)),
        .credential = education.holdings.credential,
        .liquid_cents = w.book.liquid(idx),
        .monthly_income_cents = employment.monthly_wage_cents,
        .has_record = w.record[idx].shows(),
        .has_dependants = if (household) |h| h.childrenCount() > 0 else false,
        .region_id = w.people.region[idx],
        .capability = fixed.unit(fixed.one - w.health[idx].capacityPenalty()),
    };

    var routes: [48]lifemap.Route = undefined;
    const n = lifemap.project(position, routes[0..@min(capacity, routes.len)]);
    for (routes[0..n], 0..) |route, i| {
        var view: RouteView = .{
            .total_money_cents = route.total_money_cents,
            .forgone_income_cents = route.forgone_income_cents,
            .total_months = route.total_months,
            .risk_bps = @intCast(route.risk_bps),
            .destination = @intFromEnum(route.destination),
            .obstacle = @intFromEnum(route.obstacle),
            .step_count = route.step_count,
        };
        for (route.steps[0..route.step_count], 0..) |step, k| view.steps[k] = @intFromEnum(step.to);
        buf[i] = view;
    }
    return @intCast(n);
}

/// What If. Branches the world at a recorded decision and answers with a new
/// world the caller owns and destroys. The original is untouched.
pub export fn life_world_branch(
    world: ?*const World,
    person: u64,
    at_tick: u64,
    take_option: u8,
    run_years: u16,
    out: ?**World,
) Status {
    const w = world orelse return .invalid;
    const slot = out orelse return .invalid;
    const outcome = branch_mod.branch(allocator(), w, .{
        .person = person,
        .at_tick = at_tick,
        .take_option = take_option,
        .mode = if (run_years == 0) .play else .run,
        .run_years = run_years,
    }) catch |err| return statusOf(err);
    slot.* = outcome.world;
    return .ok;
}

/// What these two have to talk about, strongest first, with the line address
/// the engine selected for each.
pub export fn life_person_topics(
    world: ?*const World,
    speaker: u64,
    listener: u64,
    place_kind: u8,
    out: ?[*]TopicView,
    capacity: u32,
) u32 {
    const w = world orelse return 0;
    const buf = out orelse return 0;
    // Nobody talks to themselves, and a host asking is a host with a bug.
    if (speaker == listener) return 0;
    const speaker_idx = w.people.resolve(speaker) orelse return 0;
    const listener_idx = w.people.resolve(listener) orelse return 0;

    const context: topic_mod.Context = .{
        .edge = w.edges.get(&w.people, speaker, listener, w.today()),
        .kinship = w.kinship(speaker, listener),
        .speaker_stage = w.people.stage[speaker_idx],
        .listener_stage = w.people.stage[listener_idx],
        .strongest_memory = w.memories.strongest(&w.people, speaker, .{ .subject = listener }, w.clock.tick),
        .sentiment = w.memories.sentiment(&w.people, speaker, listener, w.clock.tick),
        .place_kind = if (place_kind <= @intFromEnum(topic_mod.Context.PlaceKind.airport)) @enumFromInt(place_kind) else .home,
        .coworkers = w.employment[speaker_idx].occupation_id != 0 and
            w.employment[speaker_idx].occupation_id == w.employment[listener_idx].occupation_id,
    };

    var weighted: [topic_mod.max_topics]topic_mod.Weighted = undefined;
    const n = topic_mod.topicsFor(context, &weighted);
    const wanted = @min(n, capacity);

    const speaker_view: select_mod.Speaker = .{
        .traits = w.sheet(speaker).?.traits,
        .mood = w.mind[speaker_idx].mood,
        .stress = w.mind[speaker_idx].stress,
        .stage = w.people.stage[speaker_idx],
        .region_id = w.people.region[speaker_idx],
        .closeness = if (context.edge) |edge| edge.closeness else 0,
        .tension = if (context.edge) |edge| edge.tension else 0,
    };

    for (weighted[0..wanted], 0..) |entry, i| {
        const line = select_mod.select(speaker_view, entry.topic, 4, w.config.seed, speaker, w.clock.tick + i);
        buf[i] = .{ .weight = entry.weight, .topic = @intFromEnum(entry.topic), .line_id = line.id() };
    }
    return @intCast(wanted);
}

/// What somebody actually says, written into the caller's buffer and
/// terminated. The engine ships its own words: a host that wants different
/// ones keys its bundle on the same line id and ignores this.
pub export fn life_line_text(line_id: u32, out: ?[*]u8, capacity: u32) u32 {
    const buf = out orelse return 0;
    if (capacity == 0) return 0;
    var scratch: [lines_mod.max_bytes]u8 = undefined;
    const text = lines_mod.render(select_mod.Line.fromId(line_id), &scratch);
    const room = @min(@as(usize, capacity) - 1, text.len);
    @memcpy(buf[0..room], text[0..room]);
    buf[room] = 0;
    return @intCast(room);
}

/// The buffer size that is always enough, so a host sizes one once.
pub export fn life_line_max_bytes() u32 {
    return @intCast(lines_mod.max_bytes + 1);
}

pub export fn life_occupation_title(occupation_id: u16) [*:0]const u8 {
    if (career.byId(occupation_id)) |occupation| return cstr(occupation.title);
    return cstr("not an occupation");
}

pub export fn life_credential_label(credential: u8) [*:0]const u8 {
    if (credential >= credential_mod.Credential.count) return cstr("unknown");
    return cstr(credential_mod.Credential.label(@enumFromInt(credential)));
}

pub export fn life_condition_label(condition: u8) [*:0]const u8 {
    if (condition >= health_mod.Condition.count) return cstr("unknown");
    return cstr(health_mod.Condition.label(@enumFromInt(condition)));
}

pub export fn life_hardship_label(hardship: u8) [*:0]const u8 {
    if (hardship >= hardship_mod.Hardship.count) return cstr("unknown");
    return cstr(hardship_mod.Hardship.label(@enumFromInt(hardship)));
}

pub export fn life_exit_label(exit: u8) [*:0]const u8 {
    if (exit >= hardship_mod.Exit.count) return cstr("unknown");
    return cstr(hardship_mod.Exit.label(@enumFromInt(exit)));
}

pub export fn life_topic_label(topic: u8) [*:0]const u8 {
    if (topic >= topic_mod.Topic.count) return cstr("unknown");
    return cstr(topic_mod.Topic.label(@enumFromInt(topic)));
}

pub export fn life_life_state_label(state: u8) [*:0]const u8 {
    if (state >= lifemap.State.count) return cstr("unknown");
    return cstr(lifemap.State.label(@enumFromInt(state)));
}

pub export fn life_account_label(category: u8) [*:0]const u8 {
    if (category >= ledger.Category.count) return cstr("unknown");
    return cstr(ledger.Category.label(@enumFromInt(category)));
}

pub export fn life_record_label(kind: u8) [*:0]const u8 {
    if (kind > @intFromEnum(timeline_mod.Kind.died)) return cstr("unknown");
    return cstr(timeline_mod.Kind.label(@enumFromInt(kind)));
}

const testing = std.testing;

test "the surface structs have the layout the header documents" {
    // Every surface type is extern and its size is stated in the header. A
    // change here is an ABI change and the minor number has to move with it.
    inline for (abi_surface_types) |T| {
        try testing.expect(@sizeOf(T) > 0);
        try testing.expect(@typeInfo(T).@"struct".layout == .@"extern");
    }
}

test "the version carries the major in the high half" {
    const version = life_abi_version();
    try testing.expectEqual(abi_major, version >> 16);
    try testing.expectEqual(abi_minor, version & 0xffff);
}

test "the struct table answers for every index and refuses the rest" {
    try testing.expectEqual(@as(u32, abi_surface_types.len), life_abi_struct_count());
    var i: u32 = 0;
    while (i < life_abi_struct_count()) : (i += 1) {
        try testing.expect(life_abi_struct_name(i) != null);
        try testing.expect(life_abi_struct_bytes(i) > 0);
    }
    try testing.expect(life_abi_struct_name(9999) == null);
    try testing.expectEqual(@as(u32, 0), life_abi_struct_bytes(9999));
}

test "a null handle is refused rather than crashed on" {
    var sheet: Sheet = .{};
    try testing.expectEqual(Status.invalid, life_person_sheet(null, 1, &sheet));
    try testing.expectEqual(Status.invalid, life_world_advance(null, 10, null));
    try testing.expectEqual(@as(u64, 0), life_world_now(null));
    try testing.expectEqual(false, life_person_alive(null, 1));
    life_world_destroy(null);
    var out: *World = undefined;
    try testing.expectEqual(Status.invalid, life_world_create(null, &out));
}

test "a life runs end to end across the boundary" {
    var desc: WorldDesc = .{ .seed = 404, .people = 64, .edges = 256, .episodes = 256, .households = 8, .timeline = 512 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);

    var person: u64 = 0;
    var birth: BirthDesc = .{};
    try testing.expectEqual(Status.ok, life_world_begin_life(world, &birth, &person));
    try testing.expect(person != 0);
    try testing.expect(life_person_alive(world, person));

    var report: TickReport = .{};
    var day: u32 = 0;
    while (day < 400) : (day += 1) {
        try testing.expectEqual(Status.ok, life_world_advance(world, 1440, &report));
    }

    var sheet: Sheet = .{};
    try testing.expectEqual(Status.ok, life_person_sheet(world, person, &sheet));
    try testing.expect(sheet.age_years >= 1);
    try testing.expectEqual(@as(u8, 1), sheet.alive);

    var date: DateParts = .{};
    try testing.expectEqual(Status.ok, life_world_date(world, &date));
    try testing.expect(date.year >= 2027);

    var events: [16]Event = undefined;
    var dropped: u32 = 0;
    _ = life_world_drain_events(world, &events, events.len, &dropped);

    var action: Action = .{ .kind = @intFromEnum(world_mod.ActionKind.eat) };
    try testing.expectEqual(Status.ok, life_person_act(world, person, &action));
    try testing.expectEqual(Status.not_found, life_person_act(world, 999_999, &action));
}

test "a snapshot sizes itself then fills the buffer" {
    var desc: WorldDesc = .{ .seed = 505, .people = 32, .edges = 128, .episodes = 128, .households = 8, .timeline = 128 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);
    var person: u64 = 0;
    var birth: BirthDesc = .{};
    try testing.expectEqual(Status.ok, life_world_begin_life(world, &birth, &person));

    var needed: usize = 0;
    try testing.expectEqual(Status.again, life_world_snapshot(world, null, 0, &needed));
    try testing.expect(needed > 0);

    const buf = try testing.allocator.alloc(u8, needed);
    defer testing.allocator.free(buf);
    var written: usize = 0;
    try testing.expectEqual(Status.ok, life_world_snapshot(world, buf.ptr, buf.len, &written));
    try testing.expectEqual(needed, written);

    var restored: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_restore(buf.ptr, written, &restored));
    defer life_world_destroy(restored);

    var a: u64 = 0;
    var b: u64 = 0;
    try testing.expectEqual(Status.ok, life_world_hash(world, &a));
    try testing.expectEqual(Status.ok, life_world_hash(restored, &b));
    try testing.expectEqual(a, b);

    try testing.expectEqual(Status.invalid, life_world_restore(buf.ptr, 3, &restored));
}

test "labels answer for every value and refuse the rest" {
    try testing.expectEqualStrings("toddler", std.mem.span(life_stage_label(1)));
    try testing.expectEqualStrings("unknown", std.mem.span(life_stage_label(200)));
    try testing.expectEqualStrings("warmth", std.mem.span(life_trait_label(1)));
    try testing.expectEqualStrings("hunger", std.mem.span(life_need_label(1)));
    try testing.expectEqualStrings("first steps", std.mem.span(life_milestone_label(1)));
    try testing.expectEqualStrings("unknown", std.mem.span(life_cause_label(250)));
    try testing.expect(std.mem.span(life_kinship_label(4)).len > 0);
    try testing.expect(std.mem.span(life_tenure_label(0)).len > 0);
    try testing.expect(std.mem.span(life_record_label(0)).len > 0);
    try testing.expect(std.mem.span(life_given_name(0)).len > 0);
    try testing.expect(std.mem.span(life_family_name(0)).len > 0);
}

test "the relationship and household views read across the boundary" {
    var desc: WorldDesc = .{ .seed = 606, .people = 32, .edges = 128, .episodes = 128, .households = 8, .timeline = 128 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);
    var person: u64 = 0;
    var birth: BirthDesc = .{};
    try testing.expectEqual(Status.ok, life_world_begin_life(world, &birth, &person));

    const mother = world.people.mother[world.people.resolve(person).?];
    var link: Relationship = .{};
    try testing.expectEqual(Status.ok, life_person_relationship(world, person, mother, &link));
    try testing.expectEqual(@as(u8, 1), link.present);
    try testing.expect(link.closeness > 0);
    try testing.expectEqual(Status.not_found, life_person_relationship(world, person, 987_654, &link));

    var house: HouseholdView = .{};
    try testing.expectEqual(Status.ok, life_person_household(world, person, &house));
    try testing.expect(house.member_count >= 3);
    try testing.expect(house.income_cents > 0);

    try testing.expectEqual(@as(u8, @intFromEnum(family.Kinship.parent)), life_kinship(world, person, mother));
}

test "life_household_members returns every member and role" {
    var desc: WorldDesc = .{ .seed = 1861, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);
    var person: u64 = 0;
    var birth: BirthDesc = .{ .synthesise_parents = 1 };
    try testing.expectEqual(Status.ok, life_world_begin_life(world, &birth, &person));

    var people: [16]u64 = @splat(0);
    var roles: [16]u8 = @splat(0);
    const count = life_household_members(world, person, &people, &roles, people.len);
    try testing.expect(count >= 3);

    // The list includes the person asked about, and every id resolves.
    var found_self = false;
    var parents: u8 = 0;
    for (0..count) |i| {
        try testing.expect(people[i] != 0);
        if (people[i] == person) found_self = true;
        if (life_kinship(world, person, people[i]) == @intFromEnum(family.Kinship.parent)) parents += 1;
    }
    try testing.expect(found_self);
    try testing.expectEqual(@as(u8, 2), parents);

    // Either array may be null, and the count returned is the member count
    // whatever capacity was given, so a caller can size a buffer first.
    try testing.expectEqual(count, life_household_members(world, person, null, null, 0));
    try testing.expectEqual(count, life_household_members(world, person, &people, null, 1));

    // Every role in range has a label; anything past the last one reads unknown.
    try testing.expect(!std.mem.eql(u8, std.mem.span(life_role_label(0)), "unknown"));
    try testing.expect(std.mem.eql(u8, std.mem.span(life_role_label(200)), "unknown"));

    // An unknown person id resolves to nothing.
    try testing.expectEqual(@as(u32, 0), life_household_members(world, 987_654, &people, &roles, people.len));
}


test "a life advanced in host-sized steps still goes to school and to work" {
    // A host pumps a frame at a time, which is minutes, not days. Everything
    // the day and month passes do has to happen on the day the clock crosses,
    // whatever size the call that crossed it was.
    var desc: WorldDesc = .{ .seed = 4242, .people = 256, .edges = 2048, .episodes = 2048, .households = 64, .timeline = 8192 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);
    var person: u64 = 0;
    var birth: BirthDesc = .{ .synthesise_parents = 1, .household_income_cents = 320_000, .region = 1 };
    try testing.expectEqual(Status.ok, life_world_begin_life(world, &birth, &person));

    // 146 minutes is what a 60 fps frame is worth at a year a minute.
    var sheet: Sheet = .{};
    var steps: u32 = 0;
    while (steps < 200_000) : (steps += 1) {
        _ = life_world_advance(world, 146, null);
        try testing.expectEqual(Status.ok, life_person_sheet(world, person, &sheet));
        if (sheet.age_years >= 30 or sheet.alive == 0) break;
    }
    try testing.expect(sheet.alive != 0);
    try testing.expect(sheet.age_years >= 30);

    var education: EducationView = .{};
    try testing.expectEqual(Status.ok, life_person_education(world, person, &education));
    try testing.expect(education.courses_taken > 0);

    var money: MoneyView = .{};
    try testing.expectEqual(Status.ok, life_person_money(world, person, &money));
    try testing.expect(money.lifetime_income_cents > 0);

    try testing.expect(life_world_timeline_count(world) > 1);
}

test "the things people see move a reputation" {
    // Every Event the reputation table weights has to be reachable. These are
    // the ones a life produces without a host reporting anything.
    var desc: WorldDesc = .{ .seed = 77, .people = 512, .edges = 4096, .episodes = 4096, .households = 128, .timeline = 16384 };
    var world: *World = undefined;
    try testing.expectEqual(Status.ok, life_world_create(&desc, &world));
    defer life_world_destroy(world);

    // A corpus rather than one life: a single character need not be bankrupt,
    // evicted, sacked and graduated.
    var moved: [8]bool = @splat(false);
    var seeded: u32 = 0;
    while (seeded < 48) : (seeded += 1) {
        var person: u64 = 0;
        var birth: BirthDesc = .{ .synthesise_parents = 1, .region = @intCast(1 + seeded % 4), .household_income_cents = 90_000 + seeded * 7_000 };
        if (life_world_begin_life(world, &birth, &person) != .ok) break;
        const idx = world.people.resolve(person) orelse continue;
        var years: u32 = 0;
        while (years < 70) : (years += 1) {
            var day: u32 = 0;
            while (day < 365) : (day += 1) _ = life_world_advance(world, 1440, null);
            if (!life_person_alive(world, person)) break;
        }
        for (0..8) |circle| {
            if (world.standing[idx].value[circle] != fixed.half) moved[circle] = true;
        }
    }

    // The family and the neighbourhood are where most of what people see
    // lands, so a corpus this size has to have moved both.
    try testing.expect(moved[@intFromEnum(reputation_mod.Circle.family)]);
    try testing.expect(moved[@intFromEnum(reputation_mod.Circle.neighbourhood)]);
}
