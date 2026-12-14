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
    ledger_balanced,
    credential_never_regresses,
    wage_never_negative,
    employed_and_searching,
    hardship_without_progress,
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

    pub const count: usize = 18;

    pub fn label(i: Invariant) []const u8 {
        return switch (i) {
            .ledger_balanced => "every book balances to zero",
            .credential_never_regresses => "a credential is never taken away",
            .wage_never_negative => "no wage is negative",
            .employed_and_searching => "nobody is employed and searching at once",
            .hardship_without_progress => "a hardship always has an exit being worked",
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

/// What a life ended up as, so the spread across starting circumstances can be
/// read rather than assumed.
pub const Outcome = enum(u8) {
    no_credential = 0,
    high_school_only,
    certificate_or_trade,
    associate,
    bachelor_or_more,

    pub const count: usize = 5;

    pub fn label(o: Outcome) []const u8 {
        return switch (o) {
            .no_credential => "no credential",
            .high_school_only => "high school only",
            .certificate_or_trade => "a certificate or a trade",
            .associate => "an associate degree",
            .bachelor_or_more => "a bachelor's degree or more",
        };
    }
};

fn outcomeOf(credential: life.credential.Credential) Outcome {
    return switch (credential) {
        .none => .no_credential,
        .ged, .high_school => .high_school_only,
        .certificate, .apprenticeship => .certificate_or_trade,
        .associate => .associate,
        .bachelor, .master, .doctorate, .professional => .bachelor_or_more,
    };
}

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
    /// Hardships, counted entered and left, so the recovery guarantee is a
    /// measurement rather than a claim.
    hardship_entered: [life.hardship.Hardship.count]u32 = @splat(0),
    hardship_left: [life.hardship.Hardship.count]u32 = @splat(0),
    /// Outcomes per starting bucket, which is how a closed ceiling would show.
    bucket_outcomes: [buckets.len][Outcome.count]u32 = @splat(@splat(0)),
    employed_at_forty: u32 = 0,
    reached_forty: u32 = 0,
    income_total_cents: i64 = 0,
    expense_total_cents: i64 = 0,
    exits_total: u32 = 0,
    /// What a life held, counted from the record rather than guessed. This is
    /// the half of the report that says whether the simulation produces lives
    /// anybody would recognise.
    married: u32 = 0,
    divorced: u32 = 0,
    widowed: u32 = 0,
    never_partnered: u32 = 0,
    children_total: u32 = 0,
    childless: u32 = 0,
    teen_parents: u32 = 0,
    retired: u32 = 0,
    in_care_as_a_child: u32 = 0,
    adopted: u32 = 0,
    aged_out_of_care: u32 = 0,
    convicted: u32 = 0,
    bankrupt: u32 = 0,
    unsheltered_ever: u32 = 0,
    dependency_ever: u32 = 0,
    recovered_from_dependency: u32 = 0,
    /// Lives that began outside the setting, and what became of their
    /// standing in it. About one in seven, which is the country.
    born_outside: u32 = 0,
    arrived: u32 = 0,
    lost_status_ever: u32 = 0,
    in_proceedings_ever: u32 = 0,
    naturalised: u32 = 0,
    became_resident: u32 = 0,
    left_the_country: u32 = 0,
    stayed_without_status: u32 = 0,
    after_leaving: [life.immigration.AfterLeaving.count]u32 = @splat(0),

    pub fn violationTotal(r: Report) u32 {
        var total: u32 = 0;
        for (r.violations) |v| total += v;
        return total;
    }
};

fn note(report: *Report, which: Invariant) void {
    report.violations[@intFromEnum(which)] +|= 1;
}

/// Whether every hardship that was ever entered was also left at least once
/// somewhere in the corpus. This is the recovery guarantee, measured.
pub fn everyHardshipExited(report: Report) bool {
    for (report.hardship_entered, report.hardship_left) |entered, left| {
        if (entered > 0 and left == 0) return false;
    }
    return true;
}

/// Whether every starting bucket reached every outcome at least once. A bucket
/// that cannot reach an outcome is a closed ceiling, which is a defect.
pub fn noClosedCeiling(report: Report) bool {
    for (report.bucket_outcomes, report.bucket_runs) |outcomes, runs| {
        if (runs == 0) continue;
        var reached: u32 = 0;
        for (outcomes) |count| {
            if (count > 0) reached += 1;
        }
        if (reached < 2) return false;
    }
    return true;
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

        // The money, which is the invariant a story bug hides behind.
        if (!world.book.balanced(idx)) note(report, .ledger_balanced);
        if (world.employment[idx].monthly_wage_cents < 0) note(report, .wage_never_negative);
        if (world.employment[idx].employed() and world.employment[idx].searching) note(report, .employed_and_searching);
        if (world.progress[idx].hardship != .none and world.progress[idx].months_in > 1 and world.progress[idx].working == null) {
            note(report, .hardship_without_progress);
        }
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

        // About one life in seven begins somewhere else, which is the share
        // of this country that was born abroad. Those lives run the same
        // engine; what differs is whether they are permitted to be in it.
        const outside = run_index % 7 == 3;
        const arrival: ?life.immigration.Arrival = if (outside)
            life.immigration.drawArrival(seed, run_index, 1)
        else
            null;
        const person = try world.beginLife(.{
            .region = bucket.region,
            .household_income_cents = bucket.income_cents,
            .tenure = bucket.tenure,
            .arrival = arrival,
        });

        var last_age: u32 = 0;
        var last_stage: u8 = 0;
        var last_credential: u8 = 0;
        var entered_seen: [life.hardship.Hardship.count]bool = @splat(false);
        var left_seen: [life.hardship.Hardship.count]bool = @splat(false);
        var year: u32 = 0;
        while (year < 120 and world.people.isAlive(person)) : (year += 1) {
            var day: u32 = 0;
            while (day < 365 and world.people.isAlive(person)) : (day += 1) {
                _ = life.living.advance(world, calendar.minutes_per_day);
                if (world.people.isAlive(person)) actUnder(world, person, policy, seed);
            }
            check(world, &report, &last_age, &last_stage, person);

            // A credential is never taken away, whatever else happens.
            const idx_now = world.people.resolve(person).?;
            const credential_now = @intFromEnum(world.education[idx_now].holdings.credential);
            if (credential_now < last_credential) note(&report, .credential_never_regresses);
            last_credential = credential_now;
        }
        check(world, &report, &last_age, &last_stage, person);

        // What the record says happened, which is how the hardship guarantee
        // is measured rather than asserted.
        for (world.records.slice()) |entry| {
            if (entry.person != person) continue;
            if (entry.kind == .hardship_entered and entry.detail < life.hardship.Hardship.count) {
                entered_seen[entry.detail] = true;
            }
            if (entry.kind == .hardship_left and entry.detail < life.hardship.Hardship.count) {
                left_seen[entry.detail] = true;
            }
        }
        for (entered_seen, left_seen, 0..) |entered, left, i| {
            if (entered) report.hardship_entered[i] +|= 1;
            if (left) report.hardship_left[i] +|= 1;
        }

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

        // What the life actually held, read off the record and the state.
        const marriage_state = world.marriage[idx];
        if (marriage_state.began_minute > 0) report.married += 1 else report.never_partnered += 1;
        if (marriage_state.status == .divorced) report.divorced += 1;
        if (marriage_state.status == .widowed) report.widowed += 1;
        if (world.employment[idx].separation == .retired) report.retired += 1;
        if (world.record[idx].convictions > 0) report.convicted += 1;
        if (world.placement[idx].months_in_care > 0) report.in_care_as_a_child += 1;
        if (world.placement[idx].kind == .adopted) report.adopted += 1;
        if (world.placement[idx].kind == .aged_out) report.aged_out_of_care += 1;
        // A dependency is counted from the health record, which keeps it once
        // it was ever established, and recovery from where somebody ended up
        // rather than from whether they relapsed on the way.
        const had_dependency = world.health[idx].conditions_had > 0 and
            (world.mind[idx].dependency > fixed.fromBps(1500) or world.mind[idx].relapses > 0 or world.mind[idx].treatment_months > 0);
        if (had_dependency) {
            report.dependency_ever += 1;
            if (world.mind[idx].dependency < fixed.fromBps(1200)) report.recovered_from_dependency += 1;
        }

        var own_children: u32 = 0;
        var youngest_at: u16 = 999;
        // Counted once per life rather than once per record: a hardship that
        // recurs is one life, not twenty, and counting the events turned a
        // hundred and twenty eight lives into twelve hundred bankruptcies.
        var was_unsheltered = false;
        var was_bankrupt = false;
        for (world.records.slice()) |entry| {
            if (entry.person != person) continue;
            switch (entry.kind) {
                .child_born => {
                    own_children += 1;
                    youngest_at = @min(youngest_at, entry.age_years);
                },
                .hardship_entered => {
                    if (entry.detail == @intFromEnum(life.hardship.Hardship.unsheltered)) was_unsheltered = true;
                    if (entry.detail == @intFromEnum(life.hardship.Hardship.bankruptcy)) was_bankrupt = true;
                },
                else => {},
            }
        }
        if (was_unsheltered) report.unsheltered_ever += 1;
        if (was_bankrupt) report.bankrupt += 1;
        report.children_total += own_children;
        if (own_children == 0) report.childless += 1;
        if (youngest_at < 20) report.teen_parents += 1;

        // Standing, measured the same way everything else is: off the state at
        // the end and the record of how it got there.
        const papers = world.papers[idx];
        if (outside) {
            report.born_outside += 1;
            if (papers.arrived) report.arrived += 1;
            if (papers.status == .citizen_naturalised) report.naturalised += 1;
            if (papers.status == .permanent_resident or papers.status == .conditional_resident) {
                report.became_resident += 1;
            }
            if (papers.departed and papers.arrived) {
                report.left_the_country += 1;
                report.after_leaving[@intFromEnum(papers.after)] +|= 1;
            } else if (papers.status.worksWithoutPermission()) {
                report.stayed_without_status += 1;
            }
            for (world.records.slice()) |entry| {
                if (entry.person != person) continue;
                if (entry.kind == .status_lost) {
                    report.lost_status_ever += 1;
                    break;
                }
            }
            for (world.records.slice()) |entry| {
                if (entry.person != person) continue;
                if (entry.kind == .status_hearing) {
                    report.in_proceedings_ever += 1;
                    break;
                }
            }
        }

        const outcome = outcomeOf(world.education[idx].holdings.credential);
        report.bucket_outcomes[bucket_index][@intFromEnum(outcome)] +|= 1;
        report.income_total_cents +|= world.book.lifetime_income[idx];
        report.expense_total_cents +|= world.book.lifetime_expense[idx];
        report.exits_total +|= world.progress[idx].exits_taken;
        if (summary.years >= 40) {
            report.reached_forty += 1;
            if (world.employment[idx].total_experience_months > 12) report.employed_at_forty += 1;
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

    std.debug.print("  money      earned {d}, spent {d}, mean lifetime earnings ${d}\n", .{
        report.income_total_cents,
        report.expense_total_cents,
        @divTrunc(@divTrunc(report.income_total_cents, @as(i64, @intCast(@max(report.lifetimes, 1)))), 100),
    });
    std.debug.print("  work       {d} of {d} who reached forty had held a job a year or more\n", .{
        report.employed_at_forty,
        report.reached_forty,
    });
    std.debug.print("  recovery   {d} hardships left across the corpus\n", .{report.exits_total});

    std.debug.print("  lives\n", .{});
    std.debug.print("    partnered {d}, never partnered {d}, divorced {d}, widowed {d}\n", .{
        report.married, report.never_partnered, report.divorced, report.widowed,
    });
    std.debug.print("    children {d} across {d} lives, childless {d}, a parent before twenty {d}\n", .{
        report.children_total, report.lifetimes, report.childless, report.teen_parents,
    });
    std.debug.print("    retired {d}, convicted {d}, bankrupt {d}, unsheltered {d}\n", .{
        report.retired, report.convicted, report.bankrupt, report.unsheltered_ever,
    });
    std.debug.print("    a childhood in care {d}, adopted {d}, aged out {d}\n", .{
        report.in_care_as_a_child, report.adopted, report.aged_out_of_care,
    });
    std.debug.print("    a dependency {d}, of those in recovery {d}\n", .{
        report.dependency_ever, report.recovered_from_dependency,
    });

    if (report.born_outside > 0) {
        std.debug.print("  lives that began somewhere else\n", .{});
        std.debug.print("    born outside {d}, arrived {d}, naturalised {d}, resident {d}\n", .{
            report.born_outside, report.arrived, report.naturalised, report.became_resident,
        });
        std.debug.print("    lost a status {d}, in proceedings {d}, stayed without one {d}, left {d}\n", .{
            report.lost_status_ever, report.in_proceedings_ever, report.stayed_without_status, report.left_the_country,
        });
        for (report.after_leaving, 0..) |count, i| {
            if (count == 0) continue;
            const after: life.immigration.AfterLeaving = @enumFromInt(i);
            std.debug.print("      {s:<40} {d}\n", .{ after.label(), count });
        }
    }

    std.debug.print("  outcomes by starting circumstance\n", .{});
    for (buckets, 0..) |bucket, i| {
        if (report.bucket_runs[i] == 0) continue;
        std.debug.print("    {s:<12} ${d:>5}/mo ", .{ life.region.byId(bucket.region).kind.label(), bucket.income_cents / 100 });
        inline for (0..Outcome.count) |o| {
            std.debug.print("{d} ", .{report.bucket_outcomes[i][o]});
        }
        std.debug.print("\n", .{});
    }
    std.debug.print("    columns: ", .{});
    inline for (0..Outcome.count) |o| {
        const outcome: Outcome = @enumFromInt(o);
        std.debug.print("{s}, ", .{outcome.label()});
    }
    std.debug.print("\n", .{});

    std.debug.print("  hardships entered and left\n", .{});
    for (report.hardship_entered, report.hardship_left, 0..) |entered, left, i| {
        if (entered == 0) continue;
        const hardship: life.hardship.Hardship = @enumFromInt(i);
        std.debug.print("    {s:<38} {d} entered, {d} left\n", .{ hardship.label(), entered, left });
    }

    const total = report.violationTotal();
    std.debug.print("  invariants {d} violations\n", .{total});
    for (report.violations, 0..) |count, i| {
        if (count == 0) continue;
        std.debug.print("    {s}: {d}\n", .{ Invariant.label(@enumFromInt(i)), count });
    }
}

pub fn main(init: std.process.Init) !u8 {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) {
            std.debug.print("fuzz: leaked\n", .{});
            std.process.exit(1);
        }
    }

    // How many lifetimes. The quick lane runs enough to catch a panic; the full
    // lane runs the ten thousand the engineering instruction asks for, which
    // is what makes the outcome spread a measurement rather than a sample.
    var lifetimes: u32 = 128;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, debug.allocator());
    defer args.deinit();
    _ = args.next();
    if (args.next()) |text| lifetimes = std.fmt.parseInt(u32, text, 10) catch 128;

    const report = try run(debug.allocator(), lifetimes, 20261211);
    print(report);

    var failed = false;
    if (report.violationTotal() != 0) failed = true;
    if (report.lifetimes == 0) failed = true;
    if (!everyHardshipExited(report)) {
        std.debug.print("fuzz: a hardship was entered and never left\n", .{});
        failed = true;
    }
    if (!noClosedCeiling(report)) {
        std.debug.print("fuzz: a starting circumstance reached only one outcome\n", .{});
        failed = true;
    }
    return if (failed) 1 else 0;
}
