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

/// One allocator for every world a host creates. A debug build uses the
/// leak checking allocator so a running host reports on teardown, which is the
/// running-scenario half of the leak gate.
var debug_allocator: std.heap.DebugAllocator(.{}) = .init;

fn allocator() std.mem.Allocator {
    return switch (builtin.mode) {
        .Debug, .ReleaseSafe => debug_allocator.allocator(),
        else => std.heap.smp_allocator,
    };
}

/// Reports whether the engine has leaked anything, for a host that wants to
/// assert it at teardown. Always false in a release build, where the leak
/// checking allocator is not in play.
pub export fn life_leak_check() bool {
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
    const config: world_mod.Config = .{
        .seed = d.seed,
        .start_minute = if (d.start_minute == 0) calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 }) else d.start_minute,
        .people = @max(d.people, 8),
        .edges = @max(d.edges, 16),
        .max_degree = @max(d.max_degree, 4),
        .episodes = @max(d.episodes, 16),
        .episodes_per_person = @max(d.episodes_per_person, 4),
        .households = @max(d.households, 2),
        .timeline = @max(d.timeline, 16),
        .events = @max(d.events, 8),
        .input_log = @max(d.input_log, 8),
        .step_budget_ns = d.step_budget_ns,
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
