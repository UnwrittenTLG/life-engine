//! Traits and aptitudes. Both are Q16.16 in the unit interval, both are
//! deliberately small enough that a player can understand their own character,
//! and neither sets a ceiling on any outcome.
const std = @import("std");
const fixed = @import("../fixed.zig");
const Fx = fixed.Fx;

pub const Trait = enum(u8) {
    conscientiousness = 0,
    warmth,
    boldness,
    temper,
    curiosity,
    resilience,
    impulsivity,
    ambition,

    pub const count: usize = 8;
};

pub const Aptitude = enum(u8) {
    verbal = 0,
    quantitative,
    spatial,
    manual,
    physical,
    social,
    artistic,

    pub const count: usize = 7;
};

pub const Traits = [Trait.count]Fx;
pub const Aptitudes = [Aptitude.count]Fx;

pub fn get(v: *const Traits, t: Trait) Fx {
    return v[@intFromEnum(t)];
}

pub fn set(v: *Traits, t: Trait, value: Fx) void {
    v[@intFromEnum(t)] = fixed.unit(value);
}

pub fn getApt(v: *const Aptitudes, a: Aptitude) Fx {
    return v[@intFromEnum(a)];
}

pub fn setApt(v: *Aptitudes, a: Aptitude, value: Fx) void {
    v[@intFromEnum(a)] = fixed.unit(value);
}

/// The most a trait may move in one whole life stage. A trait that can swing
/// in a week is not a trait, it is a mood, and the engine has a separate
/// number for that.
pub const stage_drift_cap: Fx = fixed.one / 5;

/// Nudges a trait toward a target, bounded so no single event rewrites a
/// person. `weight` is the share of the remaining distance, in the unit
/// interval, and is small for ordinary events.
pub fn drift(current: Fx, toward: Fx, weight: Fx) Fx {
    const delta = fixed.mul(toward - current, fixed.unit(weight));
    const bounded = fixed.clamp(delta, -stage_drift_cap, stage_drift_cap);
    return fixed.unit(current + bounded);
}

/// How much a person holds together under load. Read by work, school and
/// health, so it lives here rather than being recomputed in three places.
pub fn composure(v: *const Traits) Fx {
    const r = get(v, .resilience);
    const c = get(v, .conscientiousness);
    const t = get(v, .temper);
    return fixed.unit(fixed.div(r + c + (fixed.one - t), fixed.fromInt(3)));
}

/// How readily a person acts without weighing it. Read by every risk event.
pub fn recklessness(v: *const Traits) Fx {
    const i = get(v, .impulsivity);
    const b = get(v, .boldness);
    const c = get(v, .conscientiousness);
    const raw = fixed.div(i + b + (fixed.one - c), fixed.fromInt(3));
    return fixed.unit(raw);
}

/// How much a person reaches for people. Read by relationships and by the
/// isolation that makes every hardship worse.
pub fn sociability(v: *const Traits) Fx {
    const w = get(v, .warmth);
    const b = get(v, .boldness);
    return fixed.unit(fixed.div(w + b, fixed.fromInt(2)));
}

pub fn label(t: Trait) []const u8 {
    return switch (t) {
        .conscientiousness => "conscientiousness",
        .warmth => "warmth",
        .boldness => "boldness",
        .temper => "temper",
        .curiosity => "curiosity",
        .resilience => "resilience",
        .impulsivity => "impulsivity",
        .ambition => "ambition",
    };
}

pub fn labelApt(a: Aptitude) []const u8 {
    return switch (a) {
        .verbal => "verbal",
        .quantitative => "quantitative",
        .spatial => "spatial",
        .manual => "manual",
        .physical => "physical",
        .social => "social",
        .artistic => "artistic",
    };
}

test "traits clamp into the unit interval on write" {
    var v: Traits = @splat(fixed.half);
    set(&v, .warmth, fixed.one * 3);
    try std.testing.expectEqual(fixed.one, get(&v, .warmth));
    set(&v, .temper, -fixed.one);
    try std.testing.expectEqual(@as(Fx, 0), get(&v, .temper));
}

test "drift moves toward a target and is capped per step" {
    const start = fixed.fromBps(2000);
    const moved = drift(start, fixed.one, fixed.fromBps(5000));
    try std.testing.expect(moved > start);
    try std.testing.expect(moved - start <= stage_drift_cap);
    const far = drift(start, fixed.one, fixed.one);
    try std.testing.expectEqual(start + stage_drift_cap, far);
}

test "drift never leaves the unit interval" {
    try std.testing.expectEqual(fixed.one, drift(fixed.one, fixed.one, fixed.one));
    try std.testing.expectEqual(@as(Fx, 0), drift(0, 0, fixed.one));
}

test "the derived reads are bounded and ordered sensibly" {
    var calm: Traits = @splat(fixed.half);
    set(&calm, .resilience, fixed.one);
    set(&calm, .conscientiousness, fixed.one);
    set(&calm, .temper, 0);

    var volatile_traits: Traits = @splat(fixed.half);
    set(&volatile_traits, .resilience, 0);
    set(&volatile_traits, .conscientiousness, 0);
    set(&volatile_traits, .temper, fixed.one);

    try std.testing.expect(composure(&calm) > composure(&volatile_traits));
    try std.testing.expectEqual(fixed.one, composure(&calm));
    try std.testing.expectEqual(@as(Fx, 0), composure(&volatile_traits));
}
