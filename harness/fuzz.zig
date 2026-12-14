//! The lifetime fuzzer. Random lifetimes across every starting bucket, with
//! the invariants asserted and the outcome spread reported. The report is the
//! gate and the design document at once: it says what the simulation actually
//! is rather than what it was hoped to be.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;
const fixed = life.fixed;
const Id = life.store.Id;

/// What drives the decisions. Each policy catches a different class of defect.
pub const Policy = enum {
    /// Acts at random, which is what finds panics and unreachable states.
    random,
    /// Never chooses anything, which has to still be a coherent life.
    passive,
    /// Looks after itself as well as it can, which is the control.
    diligent,
    /// Tries to break the simulation on purpose.
    adversarial,

    pub fn label(p: Policy) []const u8 {
        return switch (p) {
            .random => "random",
            .passive => "passive",
            .diligent => "diligent",
            .adversarial => "adversarial",
        };
    }
};

/// The starting circumstances every outcome is measured against, because the
/// claim that nothing is predetermined is only worth what its measurement is.
const Bucket = struct {
    region: u16,
    income_cents: u32,
    tenure: life.household.Tenure,
};

const buckets = [_]Bucket{
    .{ .region = 0, .income_cents = 1_200_000, .tenure = .owned_mortgaged },
    .{ .region = 0, .income_cents = 240_000, .tenure = .renting },
    .{ .region = 1, .income_cents = 700_000, .tenure = .owned_mortgaged },
    .{ .region = 1, .income_cents = 280_000, .tenure = .renting },
    .{ .region = 2, .income_cents = 420_000, .tenure = .owned_outright },
    .{ .region = 2, .income_cents = 180_000, .tenure = .subsidised },
    .{ .region = 3, .income_cents = 300_000, .tenure = .owned_outright },
    .{ .region = 3, .income_cents = 150_000, .tenure = .unstable },
};

pub const Invariant = enum {
    needs_in_range,
    traits_in_range,
    age_monotone,
    stage_monotone,
    household_single,
    parents_consistent,
    children_consistent,
    death_attributable,
    edges_bounded,
    memories_bounded,
    timeline_monotone,
    present_consistent,
    dead_stay_dead,

    pub const count: usize = 13;

    pub fn label(i: Invariant) []const u8 {
        return switch (i) {
            .needs_in_range => "needs stay in the unit interval",
            .traits_in_range => "traits stay in the unit interval",
            .age_monotone => "age never goes backwards",
            .stage_monotone => "a stage never regresses",
            .household_single => "a person is in exactly one household",
            .parents_consistent => "a parent link has a child link",
            .children_consistent => "a child list holds only real people",
            .death_attributable => "every death carries a cause",
            .edges_bounded => "no relationship degree exceeds its bound",
            .memories_bounded => "no memory exceeds its bound",
            .timeline_monotone => "timeline ticks never go backwards",
            .present_consistent => "the present list holds only living people at distance zero",
            .dead_stay_dead => "the dead are not simulated",
        };
    }
};

pub const Report = struct {
    lifetimes: u32 = 0,
    years_total: u64 = 0,
    years_min: u32 = std.math.maxInt(u32),
    years_max: u32 = 0,
    deaths: u32 = 0,
    violations: [Invariant.count]u32 = @splat(0),
    cause_counts: [life.mortality.Cause.count]u32 = @splat(0),
    bucket_years: [buckets.len]u64 = @splat(0),
    bucket_runs: [buckets.len]u32 = @splat(0),
    bucket_milestones: [buckets.len]u32 = @splat(0),
    milestones_total: u64 = 0,
    memories_total: u64 = 0,
    relationships_total: u64 = 0,

    pub fn violationTotal(r: Report) u32 {
        var total: u32 = 0;
        for (r.violations) |v| total += v;
        return total;
    }
};

fn note(report: *Report, which: Invariant) void {
    report.violations[@intFromEnum(which)] +|= 1;
}

/// Checks every invariant that holds at any point in any life. Run every year
/// rather than at the end, so a violation is caught where it happened.
fn check(world: *const World, report: *Report, last_age: *u32, last_stage: *u8, person: Id) void {
    const st = &world.people;

    if (st.resolve(person)) |idx| {
        const age = life.aging.ageYears(st.born_minute[idx], world.now());
        if (age < last_age.*) note(report, .age_monotone);
        last_age.* = age;
        const stage = @intFromEnum(st.stage[idx]);
        if (stage < last_stage.* and st.state[idx] == .alive) note(report, .stage_monotone);
        last_stage.* = stage;
    }

    var it = st.iterate();
    while (it.next()) |idx| {
        for (st.needsOf(idx)) |v| {
            if (v < 0 or v > fixed.one) note(report, .needs_in_range);
        }
        for (st.traitsOf(idx)) |v| {
            if (v < 0 or v > fixed.one) note(report, .traits_in_range);
        }
        for (st.aptitudesOf(idx)) |v| {
            if (v < 0 or v > fixed.one) note(report, .traits_in_range);
        }

        const id = st.idOf(idx);
        const house = st.household[idx];
        if (house != life.household.no_household) {
            if (world.households.get(house)) |h| {
                if (h.indexOfMember(id) == null) note(report, .household_single);
            } else {
                note(report, .household_single);
            }
        }

        // A parent link has to be matched by a place in that parent's child
        // list, or a family tree is lying in one direction.
        for ([_]Id{ st.mother[idx], st.father[idx] }) |parent| {
            if (parent == life.store.nobody) continue;
            if (st.resolve(parent) == null) {
                note(report, .parents_consistent);
                continue;
            }
            var found = false;
            var kids = st.children(parent);
            while (kids.next()) |child| {
                if (child == id) found = true;
            }
            if (!found) note(report, .parents_consistent);
        }

        var kids = st.children(id);
        var seen: u32 = 0;
        while (kids.next()) |child| {
            if (st.resolve(child) == null) note(report, .children_consistent);
            seen += 1;
            if (seen > 64) break;
        }

        if (st.state[idx] == .dead) {
            if (st.death_cause[idx] == 0) note(report, .death_attributable);
            if (st.stage[idx] != .ended) note(report, .dead_stay_dead);
            if (world.present_at[idx] != life.store.no_slot) note(report, .present_consistent);
        }

        if (world.edges.degree[idx] > world.config.max_degree) note(report, .edges_bounded);
        if (world.memories.count[idx] > world.config.episodes_per_person) note(report, .memories_bounded);
    }

    var i: u32 = 0;
    while (i < world.present_len) : (i += 1) {
        const idx = world.present[i];
        if (st.state[idx] != .alive) note(report, .present_consistent);
        if (st.distance[idx] != 0) note(report, .present_consistent);
    }

    var previous: u64 = 0;
    for (world.records.slice()) |record| {
        if (record.tick < previous) note(report, .timeline_monotone);
        previous = record.tick;
    }
}

fn actUnder(world: *World, person: Id, policy: Policy, seed: u64) void {
    const tick = world.clock.tick;
    switch (policy) {
        .passive => {},
        .diligent => {
            world.act(person, .{ .kind = .sleep }) catch {};
            world.act(person, .{ .kind = .eat }) catch {};
            world.act(person, .{ .kind = .wash }) catch {};
            world.act(person, .{ .kind = .relieve }) catch {};
        },
        .random => {
            const h = life.rng.derive(seed, person, tick, .schedule_jitter);
            const kind: life.world.ActionKind = @enumFromInt(life.rng.below(h, 13));
            var mates: [12]Id = undefined;
            const n = world.households.housemates(&world.people, person, &mates);
            const target = if (n > 0) mates[@intCast(life.rng.below(life.rng.stream(h, 1), n))] else life.store.nobody;
            world.act(person, .{ .kind = kind, .target = target }) catch {};
        },
        .adversarial => {
            // Everything a host should not do: act on the dead, act on
            // nobody, argue with a parent every day, and ask for romance where
            // the rules refuse it.
            world.act(person, .{ .kind = .argue, .target = life.store.nobody }) catch {};
            world.act(person, .{ .kind = .talk, .target = 0xdead_beef }) catch {};
            const idx = world.people.resolve(person) orelse return;
            const mother = world.people.mother[idx];
            world.act(person, .{ .kind = .argue, .target = mother }) catch {};
            world.setDistance(person, @intCast(life.rng.below(life.rng.derive(seed, person, tick, .mood), 5)));
        },
    }
    world.input_len = 0;
}

pub fn run(gpa: std.mem.Allocator, lifetimes: u32, base_seed: u64) !Report {
    var report: Report = .{};

    var run_index: u32 = 0;
    while (run_index < lifetimes) : (run_index += 1) {
        const bucket_index = run_index % buckets.len;
        const bucket = buckets[bucket_index];
        const policy: Policy = @enumFromInt((run_index / buckets.len) % 4);
        const seed = base_seed +% run_index;

        const world = try World.create(gpa, .{
            .seed = seed,
            .people = 128,
            .edges = 2048,
            .episodes = 4096,
            .episodes_per_person = 48,
            .households = 32,
            .timeline = 8192,
            .events = 64,
            .input_log = 512,
        });
        defer world.destroy();

        const person = try world.beginLife(.{
            .region = bucket.region,
            .household_income_cents = bucket.income_cents,
            .tenure = bucket.tenure,
        });

        var last_age: u32 = 0;
        var last_stage: u8 = 0;
        var year: u32 = 0;
        while (year < 120 and world.people.isAlive(person)) : (year += 1) {
            var day: u32 = 0;
            while (day < 365 and world.people.isAlive(person)) : (day += 1) {
                _ = life.living.advance(world, calendar.minutes_per_day);
                if (world.people.isAlive(person)) actUnder(world, person, policy, seed);
            }
            check(world, &report, &last_age, &last_stage, person);
        }
        check(world, &report, &last_age, &last_stage, person);

        const summary = world.summary(person);
        const card = world.sheet(person).?;
        report.lifetimes += 1;
        report.years_total += summary.years;
        report.years_min = @min(report.years_min, summary.years);
        report.years_max = @max(report.years_max, summary.years);
        report.bucket_years[bucket_index] += summary.years;
        report.bucket_runs[bucket_index] += 1;
        report.milestones_total += @popCount(card.milestones);
        report.bucket_milestones[bucket_index] += @popCount(card.milestones);
        report.memories_total += card.memories;
        report.relationships_total += card.relationships;

        const idx = world.people.resolve(person).?;
        if (world.people.state[idx] == .dead) {
            report.deaths += 1;
            report.cause_counts[world.people.death_cause[idx]] +|= 1;
        }
    }

    return report;
}

pub fn print(report: Report) void {
    std.debug.print("\nfuzz: {d} lifetimes\n", .{report.lifetimes});
    if (report.lifetimes == 0) return;

    std.debug.print("  years      mean {d}, min {d}, max {d}\n", .{
        report.years_total / report.lifetimes,
        report.years_min,
        report.years_max,
    });
    std.debug.print("  died       {d} of {d}\n", .{ report.deaths, report.lifetimes });
    std.debug.print("  milestones mean {d} of {d}\n", .{
        report.milestones_total / report.lifetimes,
        life.aging.Milestone.count,
    });
    std.debug.print("  memories   mean {d}\n", .{report.memories_total / report.lifetimes});
    std.debug.print("  relations  mean {d}\n", .{report.relationships_total / report.lifetimes});

    std.debug.print("  by starting circumstance\n", .{});
    for (buckets, 0..) |bucket, i| {
        if (report.bucket_runs[i] == 0) continue;
        std.debug.print("    {s:<12} ${d:>5}/mo  {d:>3} years  {d:>2} milestones\n", .{
            life.region.byId(bucket.region).kind.label(),
            bucket.income_cents / 100,
            report.bucket_years[i] / report.bucket_runs[i],
            report.bucket_milestones[i] / report.bucket_runs[i],
        });
    }

    std.debug.print("  causes\n", .{});
    for (report.cause_counts, 0..) |count, i| {
        if (count == 0) continue;
        std.debug.print("    {s:<34} {d}\n", .{ life.mortality.causeLabel(@enumFromInt(i)), count });
    }

    const total = report.violationTotal();
    std.debug.print("  invariants {d} violations\n", .{total});
    for (report.violations, 0..) |count, i| {
        if (count == 0) continue;
        std.debug.print("    {s}: {d}\n", .{ Invariant.label(@enumFromInt(i)), count });
    }
}

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) {
            std.debug.print("fuzz: leaked\n", .{});
            std.process.exit(1);
        }
    }

    const report = try run(debug.allocator(), 64, 20261211);
    print(report);
    if (report.violationTotal() != 0) std.process.exit(1);
    if (report.lifetimes == 0) std.process.exit(1);
}
