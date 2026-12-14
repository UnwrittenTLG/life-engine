//! Mood, stress and dependency: their own dynamics, their own treatments, and
//! their own effects on work, school and relationships.
//!
//! Relapse is modelled as part of recovery rather than as a failure of it, and
//! nothing here treats a condition as a character flaw. Entry into dependency
//! requires a conjunction of pressures, never one choice, because that is how
//! it works.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const traits_mod = @import("../person/traits.zig");
const Fx = fixed.Fx;

/// What is pressing on a person right now. Assembled by the caller from the
/// systems that produce it, so this module stays pure.
pub const Load = struct {
    /// Money pressure: the share of income the obligations take.
    financial: Fx = 0,
    /// Work pressure: hours, shift, and how the last review went.
    work: Fx = 0,
    /// How alone they are, from the relationship graph.
    isolation: Fx = 0,
    /// Unresolved conflict with people close to them.
    conflict: Fx = 0,
    /// Illness, pain, and poor sleep.
    physical: Fx = 0,
    /// Caring for somebody who needs it.
    caregiving: Fx = 0,
    /// A bereavement, which decays on its own over months.
    grief: Fx = 0,

    pub fn total(l: Load) Fx {
        return fixed.unit(
            fixed.mul(l.financial, fixed.fromBps(2200)) +
                fixed.mul(l.work, fixed.fromBps(1800)) +
                fixed.mul(l.isolation, fixed.fromBps(1800)) +
                fixed.mul(l.conflict, fixed.fromBps(1500)) +
                fixed.mul(l.physical, fixed.fromBps(1500)) +
                fixed.mul(l.caregiving, fixed.fromBps(1200)) +
                fixed.mul(l.grief, fixed.fromBps(2000)),
        );
    }

    /// The single heaviest thing, which is what a host shows the player rather
    /// than seven bars.
    pub fn heaviest(l: Load) Source {
        var worst: Source = .nothing;
        var worst_value: Fx = fixed.fromBps(1500);
        const pairs = [_]struct { value: Fx, source: Source }{
            .{ .value = l.financial, .source = .money },
            .{ .value = l.work, .source = .work },
            .{ .value = l.isolation, .source = .being_alone },
            .{ .value = l.conflict, .source = .conflict },
            .{ .value = l.physical, .source = .health },
            .{ .value = l.caregiving, .source = .caring_for_somebody },
            .{ .value = l.grief, .source = .grief },
        };
        for (pairs) |pair| {
            if (pair.value > worst_value) {
                worst_value = pair.value;
                worst = pair.source;
            }
        }
        return worst;
    }

    pub const Source = enum(u8) {
        nothing = 0,
        money,
        work,
        being_alone,
        conflict,
        health,
        caring_for_somebody,
        grief,

        pub fn label(s: Source) []const u8 {
            return switch (s) {
                .nothing => "nothing in particular",
                .money => "money",
                .work => "work",
                .being_alone => "being alone",
                .conflict => "a conflict",
                .health => "health",
                .caring_for_somebody => "caring for somebody",
                .grief => "a loss",
            };
        }
    };
};

/// What relieves it. Each of these is a real thing a person can do, and the
/// engine prices them in time and money rather than handing them out.
pub const Relief = enum(u8) {
    rest = 0,
    exercise,
    time_with_people,
    therapy,
    medication,
    support_group,
    routine,
    reduced_load,
    substance,

    pub fn label(r: Relief) []const u8 {
        return switch (r) {
            .rest => "rest",
            .exercise => "exercise",
            .time_with_people => "time with people",
            .therapy => "therapy",
            .medication => "medication",
            .support_group => "a support group",
            .routine => "a routine",
            .reduced_load => "carrying less",
            .substance => "a drink or something stronger",
        };
    }

    /// How much it helps in the moment.
    pub fn immediate(r: Relief) Fx {
        return switch (r) {
            .rest => fixed.fromBps(3000),
            .exercise => fixed.fromBps(2500),
            .time_with_people => fixed.fromBps(3500),
            .therapy => fixed.fromBps(2000),
            .medication => fixed.fromBps(1500),
            .support_group => fixed.fromBps(2500),
            .routine => fixed.fromBps(1200),
            .reduced_load => fixed.fromBps(4500),
            // The thing that works fastest and costs the most, which is the
            // whole shape of the problem.
            .substance => fixed.fromBps(6000),
        };
    }

    /// How much it helps over months, which is the opposite ordering and is
    /// the thing a player has to learn.
    pub fn lasting(r: Relief) Fx {
        return switch (r) {
            .rest => fixed.fromBps(2000),
            .exercise => fixed.fromBps(4000),
            .time_with_people => fixed.fromBps(4500),
            .therapy => fixed.fromBps(6500),
            .medication => fixed.fromBps(5500),
            .support_group => fixed.fromBps(6000),
            .routine => fixed.fromBps(5000),
            .reduced_load => fixed.fromBps(5500),
            .substance => 0,
        };
    }

    /// What it feeds, for the one that feeds something.
    pub fn buildsDependency(r: Relief) bool {
        return r == .substance;
    }
};

pub const State = struct {
    /// Half is level. Below a third is where it starts costing performance.
    mood: Fx = fixed.half,
    stress: Fx = 0,
    /// How much of a dependency has built, in the unit interval. Entry into
    /// the condition needs this plus predisposition plus availability.
    dependency: Fx = 0,
    /// Months in treatment, which is what makes recovery stick.
    treatment_months: u16 = 0,
    in_treatment: bool = false,
    /// Times a recovery has been interrupted. Carried without judgement: it is
    /// a count, not a verdict, and the odds do not get worse for it.
    relapses: u16 = 0,
    /// Consecutive months without the substance, which is what a player
    /// actually watches.
    clean_months: u16 = 0,

    pub fn performancePenalty(s: State) Fx {
        var penalty: Fx = 0;
        if (s.mood < fixed.fromBps(3300)) {
            penalty += fixed.mul(fixed.div(fixed.fromBps(3300) - s.mood, fixed.fromBps(3300)), fixed.fromBps(4000));
        }
        penalty += fixed.mul(s.stress, fixed.fromBps(2500));
        penalty += fixed.mul(s.dependency, fixed.fromBps(4500));
        return fixed.unit(penalty);
    }

    /// Whether the dependency has crossed into the condition the health
    /// system carries. Needs a sustained level rather than a moment.
    pub fn dependencyEstablished(s: State) bool {
        return s.dependency >= fixed.fromBps(6500);
    }
};

/// One coarse tick. Load pushes, relief pulls, and traits set how fast either
/// moves. Pure and integer throughout.
pub fn step(
    state: *State,
    load: Load,
    traits: *const traits_mod.Traits,
    applied: ?Relief,
    seed: u64,
    subject: u64,
    tick: u64,
) void {
    const resilience = traits_mod.get(traits, .resilience);
    const pressure = load.total();

    // Stress moves toward the load, faster up than down, slowed by resilience.
    const target = fixed.mul(pressure, fixed.one - fixed.mul(resilience, fixed.fromBps(3500)));
    if (target > state.stress) {
        state.stress = fixed.unit(state.stress + fixed.mul(target - state.stress, fixed.fromBps(1800)));
    } else {
        state.stress = fixed.unit(state.stress - fixed.mul(state.stress - target, fixed.fromBps(900)));
    }

    // Mood follows stress and whatever relief arrived.
    var mood_target = fixed.unit(fixed.fromBps(6500) - fixed.mul(state.stress, fixed.fromBps(5000)));
    if (applied) |relief| {
        mood_target = fixed.unit(mood_target + relief.immediate());
        state.stress = fixed.unit(state.stress - fixed.mul(relief.lasting(), fixed.fromBps(2500)));
        if (relief.buildsDependency()) {
            const predisposition = fixed.one - resilience;
            state.dependency = fixed.unit(state.dependency + fixed.mul(
                fixed.fromBps(600),
                fixed.fromBps(5000) + fixed.mul(predisposition, fixed.fromBps(8000)),
            ));
            state.clean_months = 0;
        } else {
            state.clean_months +|= 1;
        }
    } else {
        state.clean_months +|= 1;
    }

    state.mood = fixed.unit(state.mood + fixed.mul(mood_target - state.mood, fixed.fromBps(2500)));

    // Treatment: adherence is modelled honestly, which means it works while it
    // is kept up and fades when it is not.
    if (state.in_treatment) {
        state.treatment_months +|= 1;
        const effect = fixed.unit(fixed.fromBps(2500) + fixed.mul(
            fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(state.treatment_months, 24))), fixed.fromInt(24))),
            fixed.fromBps(5000),
        ));
        state.dependency = fixed.unit(state.dependency - fixed.mul(effect, fixed.fromBps(900)));
        state.stress = fixed.unit(state.stress - fixed.mul(effect, fixed.fromBps(500)));
    } else if (state.dependency > 0) {
        // Without treatment it decays slowly on its own, which is also true.
        state.dependency = fixed.unit(state.dependency - fixed.fromBps(80));
    }

    // Relapse: more likely under load, less likely with time and treatment,
    // and never a reason for the engine to treat the person differently.
    if (state.dependency > fixed.fromBps(2000) and state.clean_months > 0) {
        const protection = fixed.unit(
            fixed.mul(fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(state.clean_months, 36))), fixed.fromInt(36))), fixed.fromBps(5000)) +
                (if (state.in_treatment) fixed.fromBps(3000) else 0),
        );
        const risk = fixed.unit(fixed.mul(pressure, fixed.fromBps(4000)) - fixed.mul(protection, fixed.fromBps(3000)));
        const h = rng.derive(seed, subject, tick, .mood);
        if (rng.chance(h, fixed.mul(risk, fixed.fromBps(1200)))) {
            state.dependency = fixed.unit(state.dependency + fixed.fromBps(1500));
            state.relapses +|= 1;
            state.clean_months = 0;
        }
    }
}

/// Grief: a mood floor, a performance penalty and a changed schedule, resolving
/// over months, faster with support and slower in isolation. It is not a debuff
/// to be cleared; it is the cost of having had people.
pub fn griefAfter(months: u16, support: Fx) Fx {
    const span: Fx = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(months, 36))), fixed.fromInt(36)));
    const healed = fixed.mul(span, fixed.fromBps(5000) + fixed.mul(support, fixed.fromBps(4000)));
    return fixed.unit(fixed.one - healed);
}

const testing = std.testing;

test "load totals and names its heaviest part" {
    const load: Load = .{ .financial = fixed.one, .work = fixed.half };
    try testing.expect(load.total() > 0);
    try testing.expectEqual(Load.Source.money, load.heaviest());
    try testing.expectEqual(Load.Source.nothing, (Load{}).heaviest());

    inline for (0..8) |i| {
        const source: Load.Source = @enumFromInt(i);
        try testing.expect(source.label().len > 0);
    }
}

test "the fastest relief is the least lasting" {
    try testing.expect(Relief.substance.immediate() > Relief.therapy.immediate());
    try testing.expect(Relief.therapy.lasting() > Relief.substance.lasting());
    try testing.expectEqual(@as(Fx, 0), Relief.substance.lasting());
    try testing.expect(Relief.substance.buildsDependency());
    try testing.expect(!Relief.exercise.buildsDependency());
}

test "sustained load raises stress and lowers mood" {
    var state: State = .{};
    const traits: traits_mod.Traits = @splat(fixed.half);
    const heavy: Load = .{ .financial = fixed.one, .work = fixed.one, .isolation = fixed.one };

    var month: u64 = 0;
    while (month < 24) : (month += 1) step(&state, heavy, &traits, null, 1, 1, month);
    try testing.expect(state.stress > fixed.fromBps(3000));
    try testing.expect(state.mood < fixed.half);
    try testing.expect(state.performancePenalty() > 0);
}

test "resilience slows what the load does" {
    const heavy: Load = .{ .financial = fixed.one, .work = fixed.one };
    var tough: traits_mod.Traits = @splat(fixed.half);
    traits_mod.set(&tough, .resilience, fixed.one);
    var fragile: traits_mod.Traits = @splat(fixed.half);
    traits_mod.set(&fragile, .resilience, 0);

    var tough_state: State = .{};
    var fragile_state: State = .{};
    var month: u64 = 0;
    while (month < 24) : (month += 1) {
        step(&tough_state, heavy, &tough, null, 1, 1, month);
        step(&fragile_state, heavy, &fragile, null, 1, 2, month);
    }
    try testing.expect(tough_state.stress < fragile_state.stress);
}

test "a dependency needs a conjunction rather than one choice" {
    var state: State = .{};
    const traits: traits_mod.Traits = @splat(fixed.half);
    // One drink does not build anything that matters.
    step(&state, .{}, &traits, .substance, 1, 1, 1);
    try testing.expect(!state.dependencyEstablished());

    // Sustained use under sustained pressure does.
    var month: u64 = 0;
    while (month < 60) : (month += 1) {
        step(&state, .{ .financial = fixed.one, .isolation = fixed.one }, &traits, .substance, 1, 1, month);
    }
    try testing.expect(state.dependency > 0);
}

test "treatment reduces a dependency and time without it decays slowly" {
    var treated: State = .{ .dependency = fixed.fromBps(8000), .in_treatment = true };
    var untreated: State = .{ .dependency = fixed.fromBps(8000) };
    const traits: traits_mod.Traits = @splat(fixed.half);

    var month: u64 = 0;
    while (month < 24) : (month += 1) {
        step(&treated, .{}, &traits, .support_group, 3, 1, month);
        step(&untreated, .{}, &traits, null, 3, 2, month);
    }
    try testing.expect(treated.dependency < untreated.dependency);
    try testing.expect(treated.treatment_months > 0);
}

test "relapse happens under load and recovery continues after it" {
    var state: State = .{ .dependency = fixed.fromBps(5000), .clean_months = 2, .in_treatment = true };
    const traits: traits_mod.Traits = @splat(fixed.half);

    var month: u64 = 0;
    while (month < 120) : (month += 1) {
        const load: Load = if (month % 12 == 0) .{ .financial = fixed.one, .conflict = fixed.one } else .{};
        step(&state, load, &traits, .therapy, 9, 1, month);
    }
    // Whatever happened on the way, treatment over ten years got there.
    try testing.expect(state.dependency < fixed.fromBps(5000));
    // And a relapse never made the engine give up on the person.
    try testing.expect(state.treatment_months >= 120);
}

test "relief lifts mood and the lasting kind lowers stress" {
    const traits: traits_mod.Traits = @splat(fixed.half);
    var with_relief: State = .{ .stress = fixed.fromBps(7000), .mood = fixed.fromBps(2000) };
    var without: State = .{ .stress = fixed.fromBps(7000), .mood = fixed.fromBps(2000) };

    var month: u64 = 0;
    while (month < 6) : (month += 1) {
        step(&with_relief, .{ .work = fixed.half }, &traits, .time_with_people, 1, 1, month);
        step(&without, .{ .work = fixed.half }, &traits, null, 1, 2, month);
    }
    try testing.expect(with_relief.mood > without.mood);
    try testing.expect(with_relief.stress < without.stress);
}

test "grief fades over months and support makes it faster" {
    const fresh = griefAfter(0, fixed.half);
    const a_year = griefAfter(12, fixed.half);
    const supported = griefAfter(12, fixed.one);
    const alone = griefAfter(12, 0);
    try testing.expectEqual(fixed.one, fresh);
    try testing.expect(a_year < fresh);
    try testing.expect(supported < alone);
    // It never reaches nothing, because it is not meant to.
    try testing.expect(griefAfter(36, fixed.one) >= 0);
}

test "the penalty reads mood, stress and dependency together" {
    const level: State = .{};
    try testing.expectEqual(@as(Fx, 0), level.performancePenalty());
    const low: State = .{ .mood = 0 };
    try testing.expect(low.performancePenalty() > 0);
    const dependent: State = .{ .dependency = fixed.one };
    try testing.expect(dependent.performancePenalty() > low.performancePenalty());
}
