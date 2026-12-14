//! The nine needs. A need below its threshold never produces a cartoon
//! failure; it produces a modifier on performance, mood and health, which is
//! what missing a week of sleep actually costs a person.
const std = @import("std");
const fixed = @import("../fixed.zig");
const traits = @import("traits.zig");
const Fx = fixed.Fx;

pub const Need = enum(u8) {
    energy = 0,
    hunger,
    hygiene,
    bladder,
    social,
    esteem,
    stimulation,
    safety,
    comfort,

    pub const count: usize = 9;
};

pub const Needs = [Need.count]Fx;

/// Full is one, empty is zero. A newborn starts satisfied and is then at the
/// mercy of whoever is caring for them.
pub fn full() Needs {
    return @splat(fixed.one);
}

pub fn get(v: *const Needs, n: Need) Fx {
    return v[@intFromEnum(n)];
}

pub fn set(v: *Needs, n: Need, value: Fx) void {
    v[@intFromEnum(n)] = fixed.unit(value);
}

/// Decay per in-game day at rest, before trait and stage modifiers. Energy
/// empties over about a day and a half awake, hunger over most of a day,
/// bladder fast, esteem and safety slowly, because losing either takes weeks.
fn baseDailyDecay(n: Need) Fx {
    return switch (n) {
        .energy => fixed.fromBps(6600),
        .hunger => fixed.fromBps(9000),
        .hygiene => fixed.fromBps(4000),
        .bladder => fixed.fromBps(20000),
        .social => fixed.fromBps(2200),
        .esteem => fixed.fromBps(900),
        .stimulation => fixed.fromBps(3000),
        .safety => fixed.fromBps(600),
        .comfort => fixed.fromBps(2500),
    };
}

/// Below this, a need starts costing the person something measurable.
pub fn threshold(n: Need) Fx {
    return switch (n) {
        .bladder => fixed.fromBps(1500),
        .energy, .hunger => fixed.fromBps(2500),
        else => fixed.fromBps(2000),
    };
}

/// How a person's own make-up changes what they burn through.
fn traitModifier(n: Need, t: *const traits.Traits) Fx {
    const unit_one = fixed.one;
    return switch (n) {
        .social => fixed.unit(fixed.fromBps(6000) + fixed.mul(traits.sociability(t), fixed.fromBps(8000))),
        .stimulation => fixed.unit(fixed.fromBps(6000) + fixed.mul(traits.get(t, .curiosity), fixed.fromBps(8000))),
        .esteem => fixed.unit(unit_one + fixed.mul(fixed.one - traits.get(t, .resilience), fixed.fromBps(5000)) - fixed.fromBps(2500)),
        .energy => fixed.unit(fixed.fromBps(8000) + fixed.mul(traits.get(t, .ambition), fixed.fromBps(4000))),
        else => unit_one,
    };
}

/// Decays every need by one coarse tick's worth. One pass, no branches on cold
/// data, no allocation. `activity` scales the whole day: a worked double
/// burns more than a day asleep.
pub fn decayDay(v: *Needs, t: *const traits.Traits, activity: Fx) void {
    inline for (0..Need.count) |i| {
        const n: Need = @enumFromInt(i);
        const base = baseDailyDecay(n);
        const scaled = fixed.mul(fixed.mul(base, traitModifier(n, t)), activity);
        v[i] = fixed.unit(v[i] - scaled);
    }
}

/// Decays by a span of minutes, for the fine cadence. The same rates, so a day
/// lived minute by minute and a day rolled at once land in the same place.
pub fn decayMinutes(v: *Needs, t: *const traits.Traits, activity: Fx, minutes: u64) void {
    if (minutes == 0) return;
    const share = fixed.div(fixed.fromInt(@intCast(@min(minutes, 1440))), fixed.fromInt(1440));
    decayDay(v, t, fixed.mul(activity, share));
}

/// Satisfies one need, which is what every interaction with a place or a
/// person ultimately does.
pub fn satisfy(v: *Needs, n: Need, amount: Fx) void {
    set(v, n, get(v, n) + amount);
}

/// How much the current need state costs a person at work or at school, in the
/// unit interval, where zero is no penalty. Energy and hunger dominate because
/// they are what actually stops a person functioning.
pub fn performancePenalty(v: *const Needs) Fx {
    var worst: Fx = 0;
    var total: Fx = 0;
    inline for (0..Need.count) |i| {
        const n: Need = @enumFromInt(i);
        const th = threshold(n);
        if (v[i] < th) {
            const depth = fixed.div(th - v[i], th);
            const weight: Fx = switch (n) {
                .energy, .hunger => fixed.one,
                .safety, .esteem => fixed.fromBps(7000),
                else => fixed.fromBps(4000),
            };
            const cost = fixed.mul(depth, weight);
            worst = @max(worst, cost);
            total += cost;
        }
    }
    // The worst need dominates, with the rest adding a quarter of their weight,
    // so three mild shortfalls never read as a crisis.
    return fixed.unit(worst + fixed.mul(total - worst, fixed.fromBps(2500)));
}

/// How many needs are currently under their threshold, which is what a sheet
/// shows the player rather than nine bars.
pub fn pressing(v: *const Needs) u8 {
    var n: u8 = 0;
    inline for (0..Need.count) |i| {
        if (v[i] < threshold(@enumFromInt(i))) n += 1;
    }
    return n;
}

pub fn label(n: Need) []const u8 {
    return switch (n) {
        .energy => "energy",
        .hunger => "hunger",
        .hygiene => "hygiene",
        .bladder => "bladder",
        .social => "social",
        .esteem => "esteem",
        .stimulation => "stimulation",
        .safety => "safety",
        .comfort => "comfort",
    };
}

test "a full day of decay never leaves the unit interval" {
    var v = full();
    const t: traits.Traits = @splat(fixed.half);
    var day: u32 = 0;
    while (day < 30) : (day += 1) {
        decayDay(&v, &t, fixed.one);
        inline for (0..Need.count) |i| {
            try std.testing.expect(v[i] >= 0 and v[i] <= fixed.one);
        }
    }
}

test "minute by minute and all at once land in the same place" {
    const t: traits.Traits = @splat(fixed.half);
    var a = full();
    var b = full();
    decayDay(&a, &t, fixed.one);
    var minute: u32 = 0;
    while (minute < 1440) : (minute += 60) decayMinutes(&b, &t, fixed.one, 60);
    inline for (0..Need.count) |i| {
        const diff = @abs(a[i] - b[i]);
        try std.testing.expect(diff < fixed.fromBps(200));
    }
}

test "satisfying a need raises it and clamps at full" {
    var v = full();
    set(&v, .hunger, fixed.fromBps(1000));
    satisfy(&v, .hunger, fixed.fromBps(5000));
    try std.testing.expectEqual(fixed.fromBps(6000), get(&v, .hunger));
    satisfy(&v, .hunger, fixed.one);
    try std.testing.expectEqual(fixed.one, get(&v, .hunger));
}

test "the penalty is zero when nothing is pressing and rises when energy goes" {
    var v = full();
    try std.testing.expectEqual(@as(Fx, 0), performancePenalty(&v));
    try std.testing.expectEqual(@as(u8, 0), pressing(&v));
    set(&v, .energy, 0);
    try std.testing.expect(performancePenalty(&v) > fixed.fromBps(9000));
    try std.testing.expectEqual(@as(u8, 1), pressing(&v));
}

test "three mild shortfalls do not read as a crisis" {
    var v = full();
    set(&v, .social, threshold(.social) - fixed.fromBps(100));
    set(&v, .comfort, threshold(.comfort) - fixed.fromBps(100));
    set(&v, .stimulation, threshold(.stimulation) - fixed.fromBps(100));
    try std.testing.expectEqual(@as(u8, 3), pressing(&v));
    try std.testing.expect(performancePenalty(&v) < fixed.fromBps(1500));
}

test "an ambitious person burns more energy than a placid one" {
    var driven: traits.Traits = @splat(fixed.half);
    traits.set(&driven, .ambition, fixed.one);
    var placid: traits.Traits = @splat(fixed.half);
    traits.set(&placid, .ambition, 0);

    var a = full();
    var b = full();
    decayDay(&a, &driven, fixed.one);
    decayDay(&b, &placid, fixed.one);
    try std.testing.expect(get(&a, .energy) < get(&b, .energy));
}
