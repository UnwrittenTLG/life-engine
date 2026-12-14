//! Health on three axes: acute conditions, chronic load, and the mind. Every
//! modelled condition has a treatment, and the engine never depicts a
//! condition as a character flaw.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;

pub const Condition = enum(u8) {
    none = 0,
    // Acute: arrive from events and behaviours, resolve with care or time.
    infection,
    injury_minor,
    injury_major,
    concussion,
    pregnancy_complication,
    appendicitis,
    cardiac_event,
    stroke,
    // Chronic: accumulate and stay.
    hypertension,
    diabetes,
    asthma,
    arthritis,
    chronic_pain,
    copd,
    cancer,
    kidney_disease,
    // Mind: their own dynamics, their own treatments.
    depression,
    anxiety,
    dependency,
    grief,
    // Lasting difference rather than illness.
    mobility_impairment,
    sensory_impairment,
    cognitive_impairment,

    pub const count: usize = 24;

    pub fn label(c: Condition) []const u8 {
        return switch (c) {
            .none => "nothing",
            .infection => "an infection",
            .injury_minor => "a minor injury",
            .injury_major => "a serious injury",
            .concussion => "a concussion",
            .pregnancy_complication => "a complication in pregnancy",
            .appendicitis => "appendicitis",
            .cardiac_event => "a cardiac event",
            .stroke => "a stroke",
            .hypertension => "high blood pressure",
            .diabetes => "diabetes",
            .asthma => "asthma",
            .arthritis => "arthritis",
            .chronic_pain => "chronic pain",
            .copd => "a chronic lung condition",
            .cancer => "cancer",
            .kidney_disease => "kidney disease",
            .depression => "depression",
            .anxiety => "anxiety",
            .dependency => "a dependency",
            .grief => "grief",
            .mobility_impairment => "a mobility impairment",
            .sensory_impairment => "a sensory impairment",
            .cognitive_impairment => "a cognitive impairment",
        };
    }

    pub fn isAcute(c: Condition) bool {
        const i = @intFromEnum(c);
        return i >= @intFromEnum(Condition.infection) and i <= @intFromEnum(Condition.stroke);
    }

    pub fn isChronic(c: Condition) bool {
        const i = @intFromEnum(c);
        return i >= @intFromEnum(Condition.hypertension) and i <= @intFromEnum(Condition.kidney_disease);
    }

    pub fn isMind(c: Condition) bool {
        const i = @intFromEnum(c);
        return i >= @intFromEnum(Condition.depression) and i <= @intFromEnum(Condition.grief);
    }

    /// A lasting difference rather than something to be cured. Modelled with
    /// accommodation and access, never as a deficit in the person.
    pub fn isDisability(c: Condition) bool {
        const i = @intFromEnum(c);
        return i >= @intFromEnum(Condition.mobility_impairment);
    }

    /// How urgent it is, which decides whether care can wait for an
    /// appointment or goes to an emergency room at four times the price.
    pub fn acuity(c: Condition) Fx {
        return switch (c) {
            .none => 0,
            .stroke, .cardiac_event, .appendicitis, .injury_major => fixed.one,
            .pregnancy_complication, .concussion => fixed.fromBps(8000),
            .cancer, .kidney_disease => fixed.fromBps(7000),
            .infection, .injury_minor, .copd => fixed.fromBps(4000),
            .depression, .anxiety, .dependency => fixed.fromBps(3500),
            else => fixed.fromBps(2000),
        };
    }

    /// What it adds to the mortality hazard while it is untreated.
    pub fn hazardWeight(c: Condition) Fx {
        return switch (c) {
            .none => 0,
            .stroke, .cardiac_event => fixed.fromBps(9000),
            .cancer => fixed.fromBps(8000),
            .kidney_disease, .copd => fixed.fromBps(6000),
            .appendicitis, .injury_major => fixed.fromBps(5500),
            .diabetes, .hypertension => fixed.fromBps(3000),
            .dependency => fixed.fromBps(4000),
            .depression => fixed.fromBps(2500),
            .infection, .concussion, .pregnancy_complication => fixed.fromBps(3500),
            else => fixed.fromBps(1200),
        };
    }

    /// Every condition has a treatment. There is no row here with none.
    pub fn treatment(c: Condition) Treatment {
        return switch (c) {
            .none => .none,
            .infection => .medication,
            .injury_minor => .rest_and_time,
            .injury_major, .appendicitis => .surgery,
            .concussion => .rest_and_time,
            .pregnancy_complication => .specialist_care,
            .cardiac_event, .stroke => .emergency_care,
            .hypertension, .diabetes, .asthma, .copd, .kidney_disease => .ongoing_management,
            .arthritis, .chronic_pain => .ongoing_management,
            .cancer => .specialist_care,
            .depression, .anxiety => .therapy_and_medication,
            .dependency => .treatment_programme,
            .grief => .support_and_time,
            .mobility_impairment, .sensory_impairment, .cognitive_impairment => .accommodation,
        };
    }

    /// How much it costs a person's capacity day to day while it is active.
    pub fn capacityCost(c: Condition) Fx {
        return switch (c) {
            .none => 0,
            .stroke, .injury_major, .cancer => fixed.fromBps(7000),
            .depression, .dependency, .chronic_pain, .copd => fixed.fromBps(4500),
            .anxiety, .grief, .arthritis, .concussion => fixed.fromBps(3000),
            .mobility_impairment, .sensory_impairment, .cognitive_impairment => fixed.fromBps(2500),
            else => fixed.fromBps(1500),
        };
    }
};

pub const Treatment = enum(u8) {
    none = 0,
    rest_and_time,
    medication,
    therapy_and_medication,
    ongoing_management,
    surgery,
    specialist_care,
    emergency_care,
    treatment_programme,
    support_and_time,
    accommodation,

    pub fn label(t: Treatment) []const u8 {
        return switch (t) {
            .none => "nothing needed",
            .rest_and_time => "rest and time",
            .medication => "medication",
            .therapy_and_medication => "therapy, medication, or both",
            .ongoing_management => "ongoing management",
            .surgery => "surgery",
            .specialist_care => "specialist care",
            .emergency_care => "emergency care",
            .treatment_programme => "a treatment programme",
            .support_and_time => "support and time",
            .accommodation => "accommodation and access",
        };
    }

    /// How effective it is when it is actually received, in the unit interval.
    pub fn efficacy(t: Treatment) Fx {
        return switch (t) {
            .none => 0,
            .rest_and_time => fixed.fromBps(8000),
            .medication => fixed.fromBps(8500),
            .therapy_and_medication => fixed.fromBps(7000),
            .ongoing_management => fixed.fromBps(6500),
            .surgery => fixed.fromBps(9000),
            .specialist_care => fixed.fromBps(6000),
            .emergency_care => fixed.fromBps(8000),
            .treatment_programme => fixed.fromBps(5500),
            .support_and_time => fixed.fromBps(6000),
            .accommodation => fixed.fromBps(8000),
        };
    }
};

/// What a person is carrying. Bitmask for the set, plus the three scalars the
/// rest of the simulation reads.
pub const State = struct {
    active: u32 = 0,
    treated: u32 = 0,
    chronic_load: Fx = 0,
    /// Days the current acute condition has run, which is how time heals.
    acute_days: u16 = 0,
    /// Lifetime count, which the end of life record reads.
    conditions_had: u16 = 0,

    pub fn has(s: State, c: Condition) bool {
        return s.active & (@as(u32, 1) << @intCast(@intFromEnum(c))) != 0;
    }

    pub fn isTreated(s: State, c: Condition) bool {
        return s.treated & (@as(u32, 1) << @intCast(@intFromEnum(c))) != 0;
    }

    pub fn add(s: *State, c: Condition) void {
        if (c == .none or s.has(c)) return;
        s.active |= @as(u32, 1) << @intCast(@intFromEnum(c));
        s.conditions_had +|= 1;
        if (c.isChronic()) s.chronic_load = fixed.unit(s.chronic_load + fixed.mul(c.hazardWeight(), fixed.fromBps(3000)));
        if (c.isAcute()) s.acute_days = 0;
    }

    pub fn beginTreatment(s: *State, c: Condition) void {
        if (!s.has(c)) return;
        s.treated |= @as(u32, 1) << @intCast(@intFromEnum(c));
    }

    pub fn resolve(s: *State, c: Condition) void {
        const bit = @as(u32, 1) << @intCast(@intFromEnum(c));
        s.active &= ~bit;
        s.treated &= ~bit;
        // A resolved acute condition can leave a chronic residue, which is why
        // an untreated infection at thirty matters at sixty.
        if (c.isAcute() and !c.isDisability()) {
            s.chronic_load = fixed.unit(s.chronic_load + fixed.mul(c.hazardWeight(), fixed.fromBps(400)));
        }
    }

    /// The share of a person's capacity their conditions take.
    pub fn capacityPenalty(s: State) Fx {
        var worst: Fx = 0;
        var total: Fx = 0;
        inline for (0..Condition.count) |i| {
            const c: Condition = @enumFromInt(i);
            if (s.has(c)) {
                var cost = c.capacityCost();
                if (s.isTreated(c)) cost = fixed.mul(cost, fixed.one - c.treatment().efficacy());
                worst = @max(worst, cost);
                total += cost;
            }
        }
        return fixed.unit(worst + fixed.mul(total - worst, fixed.fromBps(3000)));
    }

    /// What the conditions add to the mortality hazard, with treatment
    /// counted. This is the number that makes access to care matter.
    pub fn hazardAddition(s: State) Fx {
        var total: Fx = 0;
        inline for (0..Condition.count) |i| {
            const c: Condition = @enumFromInt(i);
            if (s.has(c)) {
                var weight = c.hazardWeight();
                if (s.isTreated(c)) weight = fixed.mul(weight, fixed.one - c.treatment().efficacy());
                total += weight;
            }
        }
        return fixed.unit(total);
    }

    pub fn activeCount(s: State) u8 {
        return @popCount(s.active);
    }
};

/// Onset: a seeded roll per coarse tick against age, inherited risk,
/// behaviour, occupational exposure and what is already carried. Pure.
pub const Risk = struct {
    age_years: u16 = 0,
    inherited_cardiac: Fx = 0,
    inherited_metabolic: Fx = 0,
    inherited_mood: Fx = 0,
    inherited_dependency: Fx = 0,
    occupational_exposure: Fx = 0,
    injury_rate: Fx = 0,
    stress: Fx = 0,
    isolation: Fx = 0,
    /// Needs below threshold for a sustained period, which is what makes
    /// poverty a health input rather than a mood.
    deprivation: Fx = 0,
};

pub fn rollOnset(state: State, risk: Risk, seed: u64, subject: u64, tick: u64) Condition {
    const h = rng.derive(seed, subject, tick, .illness_onset);

    // The age curve: almost nothing in childhood, rising steeply after fifty.
    const age_term: Fx = switch (risk.age_years) {
        0...12 => fixed.fromBps(200),
        13...29 => fixed.fromBps(250),
        30...44 => fixed.fromBps(500),
        45...59 => fixed.fromBps(1100),
        60...74 => fixed.fromBps(2000),
        else => fixed.fromBps(3200),
    };

    const pressure = fixed.unit(
        age_term +
            fixed.mul(risk.occupational_exposure, fixed.fromBps(900)) +
            fixed.mul(risk.stress, fixed.fromBps(700)) +
            fixed.mul(risk.deprivation, fixed.fromBps(900)) +
            fixed.mul(state.chronic_load, fixed.fromBps(800)),
    );

    if (!rng.chance(h, fixed.mul(pressure, fixed.fromBps(400)))) return .none;

    // Which one, weighted by what this person is actually exposed to.
    const pick = rng.below(rng.stream(h, 1), 100);
    const elderly = risk.age_years >= 60;

    return switch (pick) {
        0...14 => .infection,
        15...26 => if (risk.injury_rate > fixed.fromBps(2500)) .injury_minor else .infection,
        27...33 => if (risk.injury_rate > fixed.fromBps(3500)) .injury_major else .injury_minor,
        34...41 => if (risk.inherited_metabolic > fixed.fromBps(4000) or elderly) .diabetes else .asthma,
        42...50 => if (risk.inherited_cardiac > fixed.fromBps(4000) or elderly) .hypertension else .anxiety,
        51...57 => if (risk.inherited_mood > fixed.fromBps(3000) and risk.isolation > fixed.fromBps(5000)) .depression else .anxiety,
        58...63 => if (risk.inherited_dependency > fixed.fromBps(4000) and risk.stress > fixed.fromBps(6000)) .dependency else .depression,
        64...70 => if (elderly) .arthritis else .chronic_pain,
        71...76 => if (risk.occupational_exposure > fixed.fromBps(5000)) .copd else .asthma,
        77...82 => if (elderly and risk.inherited_cardiac > fixed.fromBps(3000)) .cardiac_event else .hypertension,
        83...87 => if (elderly) .stroke else .concussion,
        88...92 => if (elderly or risk.occupational_exposure > fixed.fromBps(6000)) .cancer else .infection,
        93...96 => if (elderly) .kidney_disease else .appendicitis,
        else => .infection,
    };
}

/// Recovery: time, treatment and whether the person is actually able to rest.
/// Relapse is part of recovery rather than a failure of it, which is the only
/// honest way to model dependency.
pub fn rollRecovery(
    state: State,
    condition: Condition,
    treated: bool,
    rest_available: Fx,
    support: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (!state.has(condition)) return false;
    if (condition.isChronic() or condition.isDisability()) return false;

    const h = rng.derive(seed, subject, tick, .recovery);
    const base = if (treated) condition.treatment().efficacy() else fixed.fromBps(2000);
    const days = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(state.acute_days, 90))), fixed.fromInt(90)));
    const odds = fixed.unit(
        fixed.mul(base, fixed.fromBps(5000)) +
            fixed.mul(days, fixed.fromBps(3000)) +
            fixed.mul(rest_available, fixed.fromBps(1200)) +
            fixed.mul(support, fixed.fromBps(800)),
    );
    return rng.chance(h, fixed.mul(odds, fixed.fromBps(1500)));
}

const testing = std.testing;

test "every condition has a treatment and a name" {
    inline for (0..Condition.count) |i| {
        const c: Condition = @enumFromInt(i);
        try testing.expect(c.label().len > 0);
        if (c != .none) {
            try testing.expect(c.treatment() != .none);
            try testing.expect(c.treatment().efficacy() > 0);
        }
    }
}

test "the condition groups partition the list" {
    inline for (1..Condition.count) |i| {
        const c: Condition = @enumFromInt(i);
        var groups: u32 = 0;
        if (c.isAcute()) groups += 1;
        if (c.isChronic()) groups += 1;
        if (c.isMind()) groups += 1;
        if (c.isDisability()) groups += 1;
        try testing.expectEqual(@as(u32, 1), groups);
    }
}

test "treatment reduces both the hazard and the capacity cost" {
    var state: State = .{};
    state.add(.diabetes);
    const untreated_hazard = state.hazardAddition();
    const untreated_capacity = state.capacityPenalty();

    state.beginTreatment(.diabetes);
    try testing.expect(state.hazardAddition() < untreated_hazard);
    try testing.expect(state.capacityPenalty() < untreated_capacity);
    try testing.expect(state.isTreated(.diabetes));
}

test "a chronic condition stays and an acute one leaves a residue" {
    var state: State = .{};
    state.add(.hypertension);
    try testing.expect(state.chronic_load > 0);
    try testing.expect(state.has(.hypertension));

    var acute: State = .{};
    acute.add(.infection);
    const before = acute.chronic_load;
    acute.resolve(.infection);
    try testing.expect(!acute.has(.infection));
    try testing.expect(acute.chronic_load > before);
    try testing.expectEqual(@as(u16, 1), acute.conditions_had);
}

test "a child is almost never ill and an eighty year old often is" {
    var young: u32 = 0;
    var old: u32 = 0;
    var trial: u64 = 0;
    while (trial < 4000) : (trial += 1) {
        if (rollOnset(.{}, .{ .age_years = 8 }, 1, trial, 1) != .none) young += 1;
        if (rollOnset(.{}, .{ .age_years = 80 }, 1, trial, 1) != .none) old += 1;
    }
    try testing.expect(old > young * 4);
    try testing.expect(young < 200);
}

test "occupational exposure and deprivation raise onset" {
    var safe: u32 = 0;
    var exposed: u32 = 0;
    var trial: u64 = 0;
    while (trial < 4000) : (trial += 1) {
        if (rollOnset(.{}, .{ .age_years = 40 }, 3, trial, 1) != .none) safe += 1;
        if (rollOnset(.{}, .{ .age_years = 40, .occupational_exposure = fixed.one, .deprivation = fixed.one }, 3, trial, 1) != .none) exposed += 1;
    }
    try testing.expect(exposed > safe);
}

test "an inherited risk only matters in combination" {
    // A predisposition alone does not decide anything; it changes which
    // condition arrives when one does.
    var with_risk: u32 = 0;
    var without: u32 = 0;
    var trial: u64 = 0;
    while (trial < 4000) : (trial += 1) {
        const a = rollOnset(.{}, .{ .age_years = 55, .inherited_metabolic = fixed.one }, 5, trial, 1);
        const b = rollOnset(.{}, .{ .age_years = 55 }, 5, trial, 1);
        if (a == .diabetes) with_risk += 1;
        if (b == .diabetes) without += 1;
    }
    try testing.expect(with_risk > without);
}

test "treatment and rest speed recovery and time alone eventually works" {
    var state: State = .{ .acute_days = 30 };
    state.add(.infection);
    state.acute_days = 30;

    var treated_recoveries: u32 = 0;
    var untreated_recoveries: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        if (rollRecovery(state, .infection, true, fixed.one, fixed.one, 7, trial, 1)) treated_recoveries += 1;
        if (rollRecovery(state, .infection, false, 0, 0, 7, trial, 1)) untreated_recoveries += 1;
    }
    try testing.expect(treated_recoveries > untreated_recoveries);
    try testing.expect(untreated_recoveries > 0);
}

test "a chronic condition and a disability do not resolve by rolling" {
    var state: State = .{};
    state.add(.diabetes);
    state.add(.mobility_impairment);
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        try testing.expect(!rollRecovery(state, .diabetes, true, fixed.one, fixed.one, 1, trial, 1));
        try testing.expect(!rollRecovery(state, .mobility_impairment, true, fixed.one, fixed.one, 1, trial, 1));
    }
}

test "several mild conditions do not read as a crisis" {
    var state: State = .{};
    state.add(.asthma);
    state.add(.arthritis);
    state.add(.anxiety);
    try testing.expectEqual(@as(u8, 3), state.activeCount());
    try testing.expect(state.capacityPenalty() < fixed.fromBps(5000));

    var severe: State = .{};
    severe.add(.stroke);
    try testing.expect(severe.capacityPenalty() > state.capacityPenalty());
}
