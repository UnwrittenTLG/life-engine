//! The local labour market: openings per occupation, who fills them, and what
//! that does to wages. Filling an opening is a lookup against a per-occupation
//! priority structure rather than a scan of the population, which is what keeps
//! it inside the bulk cadence's budget at national scale.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const career = @import("../work/career.zig");
const region_mod = @import("region.zig");
const ledger = @import("../money/ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

/// How a region's labour market is doing. One number per family rather than
/// per occupation, because that is the resolution anybody can perceive and it
/// keeps the table small.
pub const Market = struct {
    region_id: u16 = 1,
    /// Openings per thousand working age people, per family.
    openings: [career.Family.count]u16 = @splat(0),
    /// How many people are chasing each opening, which is what actually
    /// decides whether an application is answered.
    applicants_per_opening: [career.Family.count]u16 = @splat(1),
    /// Unemployment, in basis points.
    unemployment_bps: i64 = 400,
    /// A shock, which decays. A plant closing is this, and so is a boom.
    shock: Fx = 0,
    shock_months_remaining: u16 = 0,

    pub fn openingsFor(market: Market, family: career.Family) u16 {
        return market.openings[@intFromEnum(family)];
    }

    pub fn competitionFor(market: Market, family: career.Family) u16 {
        return market.applicants_per_opening[@intFromEnum(family)];
    }
};

/// Which families a region actually has work in. A rural region has
/// agriculture and almost no technology, which is the single most important
/// fact about where somebody is born.
fn baseOpeningsFor(kind: region_mod.Kind, family: career.Family) u16 {
    const urban: u16 = switch (family) {
        .retail => 48,
        .hospitality, .food => 42,
        .technology => 36,
        .medicine, .allied_health => 34,
        .construction, .trades => 26,
        .transportation, .logistics => 30,
        .manufacturing => 14,
        .automotive => 12,
        .military => 4,
        .emergency, .law_enforcement, .corrections => 12,
        .legal => 16,
        .education => 24,
        .finance => 22,
        .insurance_real_estate => 14,
        .agriculture => 1,
        .entertainment => 12,
        .sport => 4,
        .digital => 10,
        .journalism => 6,
        .government => 20,
        .elected_office => 1,
        .entrepreneurship => 16,
        .science => 10,
        .nonprofit => 12,
        .informal => 40,
    };

    const scale: u32 = switch (kind) {
        .urban_core => 100,
        .suburb => 72,
        .small_town => 44,
        .rural => 26,
    };

    // The families that do not scale with density, or that invert.
    const adjusted: u32 = switch (family) {
        .agriculture => switch (kind) {
            .urban_core => 1,
            .suburb => 6,
            .small_town => 40,
            .rural => 160,
        },
        .technology, .legal, .finance, .journalism, .entertainment => switch (kind) {
            .urban_core => 100,
            .suburb => 55,
            .small_town => 18,
            .rural => 6,
        },
        .manufacturing => switch (kind) {
            .urban_core => 70,
            .suburb => 100,
            .small_town => 120,
            .rural => 60,
        },
        .informal, .trades, .construction => switch (kind) {
            .urban_core => 100,
            .suburb => 90,
            .small_town => 80,
            .rural => 70,
        },
        else => scale,
    };

    return @intCast(@divTrunc(@as(u32, urban) * adjusted, 100));
}

pub fn marketFor(region_id: u16) Market {
    const region = region_mod.byId(region_id);
    var market: Market = .{ .region_id = region_id };
    inline for (0..career.Family.count) |i| {
        const family: career.Family = @enumFromInt(i);
        const openings = baseOpeningsFor(region.kind, family);
        market.openings[i] = openings;
        // Fewer openings means more people per opening, which is the thing a
        // player feels rather than the opening count itself.
        market.applicants_per_opening[i] = @intCast(@max(1, @divTrunc(@as(u32, 200), @max(openings, 1))));
    }
    market.unemployment_bps = switch (region.kind) {
        .urban_core => 420,
        .suburb => 330,
        .small_town => 520,
        .rural => 610,
    };
    return market;
}

/// A shock: a plant closing, a boom, a disaster. It moves openings for a while
/// and then decays, which is how a regional economy turns in a save.
pub fn applyShock(market: *Market, magnitude: Fx, months: u16) void {
    market.shock = fixed.clamp(magnitude, -fixed.one, fixed.one);
    market.shock_months_remaining = months;
}

pub fn decayShock(market: *Market) void {
    if (market.shock_months_remaining == 0) {
        market.shock = 0;
        return;
    }
    market.shock_months_remaining -= 1;
    market.shock = fixed.mul(market.shock, fixed.fromBps(9000));
}

/// The effective openings with the shock applied.
pub fn effectiveOpenings(market: Market, family: career.Family) u16 {
    const base = market.openingsFor(family);
    const delta = fixed.mul(fixed.fromInt(@intCast(base)), market.shock);
    const value = @as(i32, base) + fixed.toInt(delta);
    return @intCast(@max(value, 0));
}

/// Whether an application is answered at all. This is the number behind the
/// silent rejection: in a crowded market most applications are never read.
pub fn applicationAnswered(
    market: Market,
    family: career.Family,
    channel_strength: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    const competition = market.competitionFor(family);
    const base = fixed.unit(fixed.div(fixed.one, fixed.fromInt(@intCast(@max(competition, 1)))));
    const odds = fixed.unit(base + fixed.mul(channel_strength, fixed.fromBps(6000)));
    const h = rng.derive(seed, subject, tick, .relation_response);
    return rng.chance(h, odds);
}

/// What a tight or slack market does to wages. Scarce labour pays more, and a
/// region with nothing pays the floor whatever the national figure says.
pub fn wageAdjustmentBps(market: Market, family: career.Family) i64 {
    const competition: i64 = @intCast(market.competitionFor(family));
    // One applicant per opening is a tight market and pays a premium; twenty
    // is slack and pays nothing above the floor.
    if (competition <= 2) return 1_200;
    if (competition <= 5) return 500;
    if (competition <= 10) return 0;
    if (competition <= 25) return -400;
    return -800;
}

/// How long somebody is likely to look, in months, before they find work in
/// this family here. The honest answer for a rural region in a thin family is
/// a long time, and the map should say so.
pub fn expectedSearchMonths(market: Market, family: career.Family, has_credential: bool) u16 {
    const competition: u32 = market.competitionFor(family);
    var months: u32 = 1 + competition / 3;
    if (!has_credential) months += 2;
    if (market.shock < 0) months += 3;
    return @intCast(@min(months, 48));
}

/// The occupations that are realistically available here right now, in
/// catalogue order. A host shows this as the job board.
pub fn openingsHere(market: Market, out: []u16) usize {
    var n: usize = 0;
    for (career.catalogue) |occupation| {
        if (n >= out.len) break;
        if (effectiveOpenings(market, occupation.family) == 0) continue;
        out[n] = occupation.id;
        n += 1;
    }
    return n;
}

const testing = std.testing;

test "every region has a market with work in it" {
    var region: u16 = 0;
    while (region < 4) : (region += 1) {
        const market = marketFor(region);
        var total: u32 = 0;
        inline for (0..career.Family.count) |i| total += market.openingsFor(@enumFromInt(i));
        try testing.expect(total > 0);
        try testing.expect(market.unemployment_bps > 0);
    }
}

test "a rural region has farms and almost no technology" {
    const rural = marketFor(3);
    const urban = marketFor(0);
    try testing.expect(rural.openingsFor(.agriculture) > urban.openingsFor(.agriculture));
    try testing.expect(urban.openingsFor(.technology) > rural.openingsFor(.technology));
    try testing.expect(urban.openingsFor(.legal) > rural.openingsFor(.legal));
}

test "no region has nothing: retail and informal work are everywhere" {
    var region: u16 = 0;
    while (region < 4) : (region += 1) {
        const market = marketFor(region);
        try testing.expect(market.openingsFor(.retail) > 0);
        try testing.expect(market.openingsFor(.informal) > 0);
        try testing.expect(market.openingsFor(.education) > 0);
    }
}

test "fewer openings means more people chasing each one" {
    const rural = marketFor(3);
    try testing.expect(rural.competitionFor(.technology) > rural.competitionFor(.retail));
}

test "a shock moves openings and then decays" {
    var market = marketFor(1);
    const before = effectiveOpenings(market, .manufacturing);
    applyShock(&market, -fixed.fromBps(5000), 12);
    try testing.expect(effectiveOpenings(market, .manufacturing) < before);

    var month: u32 = 0;
    while (month < 24) : (month += 1) decayShock(&market);
    try testing.expectEqual(@as(Fx, 0), market.shock);
    try testing.expectEqual(before, effectiveOpenings(market, .manufacturing));
}

test "a boom is a shock in the other direction" {
    var market = marketFor(2);
    const before = effectiveOpenings(market, .construction);
    applyShock(&market, fixed.fromBps(6000), 12);
    try testing.expect(effectiveOpenings(market, .construction) > before);
}

test "a crowded market swallows applications and a referral gets through" {
    const rural = marketFor(3);

    var cold_answers: u32 = 0;
    var referred_answers: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (applicationAnswered(rural, .technology, fixed.fromBps(1500), 5, trial, 1)) cold_answers += 1;
        if (applicationAnswered(rural, .technology, fixed.fromBps(7500), 5, trial, 1)) referred_answers += 1;
    }
    try testing.expect(referred_answers > cold_answers * 2);
    try testing.expect(cold_answers > 0);
}

test "a tight market pays more and a slack one pays the floor" {
    const urban = marketFor(0);
    const rural = marketFor(3);
    // Retail has many openings here, so few people chase each one, which is a
    // tight market and pays above the floor. Elected office has one opening
    // and everybody wants it.
    try testing.expect(wageAdjustmentBps(urban, .retail) > wageAdjustmentBps(urban, .elected_office));
    try testing.expect(wageAdjustmentBps(rural, .technology) <= 0);
}

test "the search takes longer where there is less work" {
    const urban = marketFor(0);
    const rural = marketFor(3);
    try testing.expect(expectedSearchMonths(rural, .technology, true) > expectedSearchMonths(urban, .technology, true));
    try testing.expect(expectedSearchMonths(urban, .retail, false) > expectedSearchMonths(urban, .retail, true));
    try testing.expect(expectedSearchMonths(urban, .retail, true) <= 48);
}

test "the job board lists what is actually here" {
    const rural = marketFor(3);
    var out: [128]u16 = undefined;
    const n = openingsHere(rural, &out);
    try testing.expect(n > 10);
    for (out[0..n]) |id| try testing.expect(career.byId(id) != null);
}
