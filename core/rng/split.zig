//! Counter based randomness. A roll is a pure function of
//! (seed, subject, tick, channel), so no call order anywhere in the engine can
//! change a result and a branched timeline re-rolls nothing it did not intend to.
const std = @import("std");
const fixed = @import("../fixed.zig");

/// What a roll is for. Two draws in the same tick for the same person never
/// collide because they name different channels.
pub const Channel = enum(u16) {
    genetics_appearance = 1,
    genetics_aptitude = 2,
    genetics_risk = 3,
    genetics_trait = 6,
    birth_sex = 4,
    birth_order = 5,
    need_decay = 10,
    mood = 11,
    milestone = 20,
    development = 21,
    mortality_roll = 30,
    mortality_cause = 31,
    illness_onset = 32,
    recovery = 33,
    relation_meet = 40,
    relation_response = 41,
    memory_salience = 42,
    household_event = 50,
    legal_process = 51,
    name_given = 60,
    name_family = 61,
    region_draw = 70,
    schedule_jitter = 80,
    _,
};

fn mix(x: u64) u64 {
    var z = x;
    z ^= z >> 33;
    z *%= 0xff51afd7ed558ccd;
    z ^= z >> 33;
    z *%= 0xc4ceb9fe1a85ec53;
    z ^= z >> 33;
    return z;
}

/// The whole generator. No state, no sequence, no clock.
pub fn derive(seed: u64, subject: u64, tick: u64, channel: Channel) u64 {
    const c = @as(u64, @intFromEnum(channel));
    var h = mix(seed ^ 0x9e3779b97f4a7c15);
    h = mix(h ^ (subject *% 0xbf58476d1ce4e5b9));
    h = mix(h ^ (tick *% 0x94d049bb133111eb));
    return mix(h ^ (c *% 0xd6e8feb86659fd93));
}

/// A second draw from one derivation, for the cases that genuinely need a pair.
pub fn stream(base: u64, index: u32) u64 {
    return mix(base ^ (@as(u64, index) *% 0x9e3779b97f4a7c15));
}

/// Uniform in the unit interval, as Q16.16.
pub fn unitOf(h: u64) fixed.Fx {
    return @intCast((h >> 48) & 0xffff);
}

/// Uniform in [0, n), unbiased by rejection over the full 64 bit draw.
pub fn below(h: u64, n: u64) u64 {
    if (n <= 1) return 0;
    const limit = std.math.maxInt(u64) - (std.math.maxInt(u64) % n);
    var x = h;
    var guard: u8 = 0;
    while (x > limit and guard < 8) : (guard += 1) x = mix(x);
    return x % n;
}

/// True with probability p, where p is Q16.16 in the unit interval.
pub fn chance(h: u64, p: fixed.Fx) bool {
    return unitOf(h) < fixed.unit(p);
}

/// A roll clustered toward the middle, for anything inherited or measured.
/// Four draws averaged, which is cheap and has no floating point in it.
pub fn centred(h: u64) fixed.Fx {
    var sum: i64 = 0;
    var i: u32 = 0;
    while (i < 4) : (i += 1) sum += unitOf(stream(h, i));
    return @intCast(@divTrunc(sum, 4));
}

/// A signed nudge in [-span, span].
pub fn nudge(h: u64, span: fixed.Fx) fixed.Fx {
    const u = unitOf(h);
    return fixed.mul(span, (u - fixed.half) * 2);
}

test "a derivation depends on every input" {
    const a = derive(1, 2, 3, .mood);
    try std.testing.expect(a != derive(2, 2, 3, .mood));
    try std.testing.expect(a != derive(1, 3, 3, .mood));
    try std.testing.expect(a != derive(1, 2, 4, .mood));
    try std.testing.expect(a != derive(1, 2, 3, .milestone));
    try std.testing.expectEqual(a, derive(1, 2, 3, .mood));
}

test "unit draws stay inside the unit interval" {
    var i: u64 = 0;
    while (i < 4096) : (i += 1) {
        const u = unitOf(derive(7, i, i * 3, .need_decay));
        try std.testing.expect(u >= 0 and u <= fixed.one);
    }
}

test "below is in range and covers its range" {
    var seen: [6]bool = @splat(false);
    var i: u64 = 0;
    while (i < 2048) : (i += 1) {
        const v = below(derive(11, i, 0, .birth_order), 6);
        try std.testing.expect(v < 6);
        seen[@intCast(v)] = true;
    }
    for (seen) |s| try std.testing.expect(s);
}

test "chance tracks its probability" {
    var hits: u32 = 0;
    var i: u64 = 0;
    while (i < 10_000) : (i += 1) {
        if (chance(derive(5, i, 0, .mortality_roll), fixed.fromBps(2500))) hits += 1;
    }
    try std.testing.expect(hits > 2200 and hits < 2800);
}

test "centred clusters toward the middle" {
    var inner: u32 = 0;
    var i: u64 = 0;
    while (i < 4000) : (i += 1) {
        const v = centred(derive(3, i, 0, .genetics_aptitude));
        if (v > fixed.fromBps(2500) and v < fixed.fromBps(7500)) inner += 1;
    }
    try std.testing.expect(inner > 2800);
}

test "nudge is bounded by its span" {
    const span = fixed.fromBps(1000);
    var i: u64 = 0;
    while (i < 2048) : (i += 1) {
        const v = nudge(derive(9, i, 0, .mood), span);
        try std.testing.expect(v >= -span - 2 and v <= span + 2);
    }
}
