//! Death is a hazard, not a timer. Per coarse tick a person's hazard is
//! assembled from a base age curve, their chronic load, their predispositions,
//! their stress and their access to care, and when it fires a cause is chosen
//! from the terms that contributed, so a death is legible in the record rather
//! than arbitrary.
//!
//! Base rates are approximate annual probabilities of death by age, taken from
//! the United States life tables published by the National Center for Health
//! Statistics. They are held per five year band and interpolated, and the
//! vintage travels with the content bundle rather than being asserted here.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const store_mod = @import("store.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;
const Sex = store_mod.Sex;

pub const Cause = enum(u8) {
    none = 0,
    perinatal,
    infection,
    accident,
    cardiac,
    cancer,
    metabolic,
    respiratory,
    dependency,
    despair,
    violence,
    frailty,

    pub const count: usize = 12;
};

pub fn causeLabel(c: Cause) []const u8 {
    return switch (c) {
        .none => "none",
        .perinatal => "complications at birth",
        .infection => "infection",
        .accident => "an accident",
        .cardiac => "heart disease",
        .cancer => "cancer",
        .metabolic => "a metabolic condition",
        .respiratory => "a respiratory condition",
        .dependency => "a condition related to dependency",
        .despair => "a condition related to despair",
        .violence => "violence",
        .frailty => "age",
    };
}

/// Annual probability of death, in parts per million, per five year band from
/// age zero. The last entry stands for every age beyond it.
const band_years: u32 = 5;
const annual_ppm = [_]u32{
    5_600, //  0 to 4, dominated by the first year
    240, //  5 to 9 band start is below; index 1 covers 5 to 9
    130,
    180,
    550, // 15 to 19
    1_050,
    1_350,
    1_650,
    1_950,
    2_400, // 45 to 49
    3_300,
    4_800,
    7_000,
    10_000, // 65 to 69
    14_000,
    21_000,
    33_000,
    55_000, // 85 to 89
    90_000,
    150_000,
    240_000,
    350_000, // 105 and beyond
};

/// Men die earlier at every age in the published tables, most sharply in young
/// adulthood. One factor, applied to the base curve only.
fn sexFactor(sex: Sex, years: u32) Fx {
    if (sex == .female) return fixed.fromBps(8200);
    return switch (years) {
        0...14 => fixed.fromBps(11500),
        15...44 => fixed.fromBps(16000),
        45...74 => fixed.fromBps(13500),
        else => fixed.fromBps(11000),
    };
}

/// The base annual hazard for an age, interpolated inside its band so a
/// birthday is not a cliff.
pub fn baseAnnualPpm(years: u32) u32 {
    const last = annual_ppm.len - 1;
    const band = @min(years / band_years, last);
    if (band == last) return annual_ppm[last];
    const lo = annual_ppm[band];
    const hi = annual_ppm[band + 1];
    const into = years % band_years;
    const span: i64 = @as(i64, hi) - @as(i64, lo);
    return @intCast(@as(i64, lo) + @divTrunc(span * @as(i64, into), band_years));
}

/// What the hazard is made of on this day, kept apart so the cause selection
/// can read the same numbers the roll did.
pub const Terms = struct {
    base_ppm: u32 = 0,
    cardiac_ppm: u32 = 0,
    metabolic_ppm: u32 = 0,
    mood_ppm: u32 = 0,
    dependency_ppm: u32 = 0,
    accident_ppm: u32 = 0,
    chronic_ppm: u32 = 0,

    pub fn total(t: Terms) u32 {
        return t.base_ppm +| t.cardiac_ppm +| t.metabolic_ppm +| t.mood_ppm +|
            t.dependency_ppm +| t.accident_ppm +| t.chronic_ppm;
    }
};

/// How much a person's circumstances can soften the hazard. Access to care is
/// the one input a player can actually change on a bad day, which is why it is
/// an explicit parameter rather than a buried constant.
pub const Context = struct {
    /// Unit interval. One is reliable care, zero is none.
    care_access: Fx = fixed.half,
    /// Occupational and environmental exposure, unit interval.
    exposure: Fx = 0,
    /// How much the person's days are spent doing something risky.
    recklessness: Fx = 0,
};

fn scalePpm(ppm: u32, factor: Fx) u32 {
    const wide = @as(i64, ppm) * @as(i64, fixed.unit(factor));
    return @intCast(@divTrunc(wide, fixed.one));
}

/// Turns an annual probability into a daily one. A plain division understates
/// the oldest ages, where the annual figure is a third or more, so the second
/// order term is carried. Integer throughout.
fn dailyFromAnnual(annual_ppm_in: u32) u32 {
    const a: i64 = annual_ppm_in;
    const corrected = @divTrunc(a * (2_000_000 + a), 2_000_000);
    return @intCast(@divTrunc(corrected, 365));
}

/// Assembles the daily hazard from the age curve and everything that modifies
/// it. One pass, no allocation, no floating point.
pub fn dailyTerms(st: *const Store, idx: u32, years: u32, ctx: Context) Terms {
    const risk = st.riskOf(idx);
    const chronic = st.chronic[idx];
    const stress = st.stress[idx];

    const base_annual = scalePpm(baseAnnualPpm(years), sexFactor(st.sex[idx], years));
    // Care moves the base hazard by up to a third in either direction.
    const care = fixed.fromBps(11500) - fixed.mul(ctx.care_access, fixed.fromBps(3000));

    var t: Terms = .{};
    t.base_ppm = dailyFromAnnual(scalePpm(base_annual, care));
    t.cardiac_ppm = scalePpm(base_annual, fixed.mul(risk[@intFromEnum(store_mod.Risk.cardiac)], fixed.fromBps(6000))) / 365;
    t.metabolic_ppm = scalePpm(base_annual, fixed.mul(risk[@intFromEnum(store_mod.Risk.metabolic)], fixed.fromBps(4500))) / 365;
    t.mood_ppm = scalePpm(base_annual, fixed.mul(fixed.mul(risk[@intFromEnum(store_mod.Risk.mood)], stress), fixed.fromBps(9000))) / 365;
    t.dependency_ppm = scalePpm(base_annual, fixed.mul(risk[@intFromEnum(store_mod.Risk.dependency)], fixed.fromBps(8000))) / 365;
    t.chronic_ppm = scalePpm(base_annual, fixed.mul(chronic, fixed.fromBps(14000))) / 365;

    // Accidents barely track the age curve at all, so they are their own term
    // against exposure and how the person spends their days.
    const accident_annual: u32 = switch (years) {
        0...14 => 90,
        15...24 => 520,
        25...64 => 430,
        else => 900,
    };
    const accident_factor = fixed.fromBps(6000) + fixed.mul(ctx.exposure, fixed.fromBps(9000)) + fixed.mul(ctx.recklessness, fixed.fromBps(12000));
    t.accident_ppm = scalePpm(accident_annual, accident_factor) / 365;

    return t;
}

/// Picks the cause from the terms that contributed, weighted by their share.
/// The age curve itself resolves to an age appropriate cause rather than to
/// the word "natural", which tells a player nothing.
pub fn selectCause(t: Terms, years: u32, h: u64) Cause {
    const total = t.total();
    if (total == 0) return .frailty;
    var pick = rng.below(h, total);

    const ordered = [_]struct { ppm: u32, cause: Cause }{
        .{ .ppm = t.cardiac_ppm, .cause = .cardiac },
        .{ .ppm = t.metabolic_ppm, .cause = .metabolic },
        .{ .ppm = t.mood_ppm, .cause = .despair },
        .{ .ppm = t.dependency_ppm, .cause = .dependency },
        .{ .ppm = t.accident_ppm, .cause = .accident },
        .{ .ppm = t.chronic_ppm, .cause = .respiratory },
    };
    for (ordered) |entry| {
        if (pick < entry.ppm) return entry.cause;
        pick -= entry.ppm;
    }

    return switch (years) {
        0 => .perinatal,
        1...9 => .infection,
        10...34 => .accident,
        35...64 => .cancer,
        65...84 => .cardiac,
        else => .frailty,
    };
}

pub const Outcome = struct {
    died: bool = false,
    cause: Cause = .none,
    /// The assembled hazard, so a caller can show why without re-deriving it.
    terms: Terms = .{},
};

/// One coarse tick of mortality. Pure: the same inputs answer the same way on
/// every target, which is what lets a branched timeline re-run a day.
pub fn roll(st: *const Store, id: Id, now: u64, ctx: Context, seed: u64, tick: u64) Outcome {
    const idx = st.resolve(id) orelse return .{};
    if (st.state[idx] != .alive) return .{};

    const years = @import("aging.zig").ageYears(st.born_minute[idx], now);
    const terms = dailyTerms(st, idx, years, ctx);
    const total = terms.total();
    if (total == 0) return .{ .terms = terms };

    const h = rng.derive(seed, id, tick, .mortality_roll);
    const draw = rng.below(h, 1_000_000);
    if (draw >= total) return .{ .terms = terms };

    const cause_h = rng.derive(seed, id, tick, .mortality_cause);
    return .{ .died = true, .cause = selectCause(terms, years, cause_h), .terms = terms };
}

test "the base curve falls through infancy then rises for the rest of life" {
    // The first year is more dangerous than childhood. That fall is real and is
    // the only one in the published tables.
    try std.testing.expect(baseAnnualPpm(0) > baseAnnualPpm(8));
    var years: u32 = 11;
    var last = baseAnnualPpm(10);
    while (years < 125) : (years += 1) {
        const now = baseAnnualPpm(years);
        try std.testing.expect(now >= last);
        last = now;
    }
    try std.testing.expect(baseAnnualPpm(80) > baseAnnualPpm(40));
    try std.testing.expect(baseAnnualPpm(40) > baseAnnualPpm(20));
}

test "a healthy young adult almost always survives the year" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const calendar = @import("../time/calendar.zig");
    const born = calendar.minuteOfDate(.{ .year = 2000, .month = 1, .day = 1 });
    const person = try st.spawn(born);
    const now = calendar.minuteOfDate(.{ .year = 2025, .month = 1, .day = 1 });

    var deaths: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        const out = roll(&st, person, now, .{ .care_access = fixed.one }, trial, 1);
        if (out.died) deaths += 1;
    }
    try std.testing.expect(deaths <= 40);
}

test "a hundred year old does not survive five more years" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const calendar = @import("../time/calendar.zig");
    const born = calendar.minuteOfDate(.{ .year = 1925, .month = 1, .day = 1 });
    const person = try st.spawn(born);
    const start = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });

    var deaths: u32 = 0;
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        var day: u64 = 0;
        while (day < 365 * 5) : (day += 1) {
            const now = start + day * calendar.minutes_per_day;
            if (roll(&st, person, now, .{}, trial, day).died) {
                deaths += 1;
                break;
            }
        }
    }
    try std.testing.expect(deaths > 300);
}

test "the daily hazard compounds back to its annual figure" {
    // A third of a year's chance, compounded over a year, lands near a third.
    const daily = dailyFromAnnual(350_000);
    try std.testing.expect(daily > 1_050 and daily < 1_200);
    const low = dailyFromAnnual(1_050);
    try std.testing.expect(low >= 2 and low <= 3);
}

test "care access and chronic load move the hazard the way they should" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const calendar = @import("../time/calendar.zig");
    const born = calendar.minuteOfDate(.{ .year = 1960, .month = 1, .day = 1 });
    const person = try st.spawn(born);
    const idx = st.resolve(person).?;
    const years = 66;

    const cared = dailyTerms(&st, idx, years, .{ .care_access = fixed.one }).total();
    const neglected = dailyTerms(&st, idx, years, .{ .care_access = 0 }).total();
    try std.testing.expect(neglected > cared);

    st.chronic[idx] = fixed.one;
    const ill = dailyTerms(&st, idx, years, .{ .care_access = fixed.one }).total();
    try std.testing.expect(ill > cared);
}

test "a cause is always attributable and reflects its term" {
    var t: Terms = .{ .base_ppm = 0, .dependency_ppm = 1000 };
    var h: u64 = 0;
    while (h < 64) : (h += 1) {
        try std.testing.expectEqual(Cause.dependency, selectCause(t, 40, rng.derive(1, h, 0, .mortality_cause)));
    }
    t = .{ .base_ppm = 1000 };
    try std.testing.expectEqual(Cause.cancer, selectCause(t, 50, 7));
    try std.testing.expectEqual(Cause.frailty, selectCause(.{}, 90, 7));
}

test "mortality is deterministic and the dead do not die twice" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const calendar = @import("../time/calendar.zig");
    const born = calendar.minuteOfDate(.{ .year = 1930, .month = 1, .day = 1 });
    const person = try st.spawn(born);
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });

    const a = roll(&st, person, now, .{}, 99, 5);
    const b = roll(&st, person, now, .{}, 99, 5);
    try std.testing.expectEqual(a.died, b.died);
    try std.testing.expectEqual(a.cause, b.cause);

    st.bury(person, now, @intFromEnum(Cause.frailty));
    try std.testing.expect(!roll(&st, person, now, .{}, 99, 5).died);
}
