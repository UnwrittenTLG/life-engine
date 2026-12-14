//! Becoming a parent, or not. The decision, the paths out of it, and what each
//! one costs: teenage parenthood, parenting alone, relinquishing a child for
//! adoption, kinship care, and choosing not to parent at all.
//!
//! The options are modelled as they function rather than argued about. What
//! differs by region is availability, which is the real mechanic, and the
//! engine states it without taking a view.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const store_mod = @import("../person/store.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Id = store_mod.Id;

/// What happens next. Every one of these is a path somebody actually takes,
/// and none of them is the engine's recommendation.
pub const Path = enum(u8) {
    parent_together = 0,
    parent_alone,
    parent_with_family_help,
    relinquish_for_adoption,
    safe_surrender,
    kinship_care,
    not_parent,
    /// The child is born and the state takes custody, which is where the
    /// placement system begins.
    into_care,

    pub const count: usize = 8;

    pub fn label(p: Path) []const u8 {
        return switch (p) {
            .parent_together => "raising the child together",
            .parent_alone => "raising the child alone",
            .parent_with_family_help => "raising the child with family helping",
            .relinquish_for_adoption => "placing the child for adoption",
            .safe_surrender => "a safe surrender",
            .kinship_care => "a relative raising the child",
            .not_parent => "not continuing the pregnancy",
            .into_care => "the child entering care",
        };
    }

    pub fn becomesAParent(p: Path) bool {
        return switch (p) {
            .parent_together, .parent_alone, .parent_with_family_help => true,
            else => false,
        };
    }

    /// Whether a child exists in the world afterwards, which decides whether
    /// the placement system has anybody to place.
    pub fn childExists(p: Path) bool {
        return p != .not_parent;
    }
};

/// What the decision is made from. Assembled by the caller so the function
/// stays pure and the Life Map can ask what would happen.
pub const Situation = struct {
    age_years: u16 = 25,
    /// Whether there is a partner, and whether they are staying.
    has_partner: bool = false,
    partner_committed: bool = false,
    /// Monthly household income in cents.
    income_cents: Cents = 0,
    liquid_cents: Cents = 0,
    /// Family who would actually help, from the relationship graph.
    family_support: Fx = 0,
    /// How much of their own plan this would cost: schooling in progress, a
    /// career just started, a trade halfway through.
    in_education: bool = false,
    ambition: Fx = fixed.half,
    /// Whether they already have children, which changes everything.
    existing_children: u8 = 0,
    region_id: u16 = 1,
    /// A health reason, which the engine carries without detail.
    medical_reason: bool = false,
    /// Whether the person wants to parent at all, which is a real and common
    /// answer and not a failure of anything.
    wants_to_parent: Fx = fixed.half,
};

/// Whether the region makes a path available at all. Post 2022 this varies
/// sharply by state, and it is the single largest determinant of what a person
/// in a given place can actually do.
pub fn available(path: Path, region_id: u16) bool {
    const region = region_mod.byId(region_id);
    return switch (path) {
        .not_parent => switch (region.kind) {
            // Standing in for the states where it remains available, and the
            // ones where distance and law have closed it.
            .urban_core, .suburb => true,
            .small_town, .rural => false,
        },
        .safe_surrender => true,
        .relinquish_for_adoption => true,
        else => true,
    };
}

/// How far somebody would have to travel for a path their own region does not
/// offer, in miles. Distance is the mechanic, not the law, for the people it
/// actually stops.
pub fn travelMilesFor(path: Path, region_id: u16) u16 {
    if (available(path, region_id)) return 0;
    return switch (region_mod.byId(region_id).kind) {
        .small_town => 180,
        .rural => 420,
        else => 0,
    };
}

pub const Decision = struct {
    path: Path = .parent_together,
    /// What the path costs up front, in cents.
    cost_cents: Cents = 0,
    /// Miles to travel for it, which for some people is the whole answer.
    travel_miles: u16 = 0,
    /// Whether the region offered it at all.
    locally_available: bool = true,
};

/// The decision. Weighted by everything above and settled with a seeded roll,
/// because two people in the same position do not always do the same thing.
pub fn decide(situation: Situation, seed: u64, subject: u64, tick: u64) Decision {
    const h = rng.derive(seed, subject, tick, .household_event);

    // How ready they are to raise a child, which is money, people and whether
    // they want to.
    const resources = fixed.unit(@intCast(@min(@divTrunc(situation.income_cents * fixed.one, 400_000), @as(i64, fixed.one))));
    const readiness = fixed.unit(
        fixed.mul(resources, fixed.fromBps(3000)) +
            fixed.mul(situation.family_support, fixed.fromBps(2000)) +
            fixed.mul(situation.wants_to_parent, fixed.fromBps(3500)) +
            (if (situation.partner_committed) fixed.fromBps(1500) else 0),
    );

    // What it would cost them. A teenager in school with no partner and no
    // family is the hardest case the simulation has.
    var cost_to_their_plan = fixed.unit(
        (if (situation.in_education) fixed.fromBps(3500) else 0) +
            fixed.mul(situation.ambition, fixed.fromBps(2500)) +
            (if (situation.age_years < 20) fixed.fromBps(3000) else 0) +
            (if (!situation.has_partner) fixed.fromBps(2000) else 0),
    );
    if (situation.existing_children >= 3) cost_to_their_plan = fixed.unit(cost_to_their_plan + fixed.fromBps(2000));

    var weights: [Path.count]Fx = @splat(0);
    weights[@intFromEnum(Path.parent_together)] = if (situation.partner_committed)
        fixed.mul(readiness, fixed.fromBps(9000))
    else
        0;
    weights[@intFromEnum(Path.parent_alone)] = fixed.mul(readiness, fixed.fromBps(4000));
    weights[@intFromEnum(Path.parent_with_family_help)] = fixed.mul(situation.family_support, fixed.mul(readiness, fixed.fromBps(9000)));
    weights[@intFromEnum(Path.relinquish_for_adoption)] = fixed.mul(cost_to_their_plan, fixed.mul(fixed.one - situation.wants_to_parent, fixed.fromBps(5000)));
    weights[@intFromEnum(Path.kinship_care)] = fixed.mul(situation.family_support, fixed.mul(cost_to_their_plan, fixed.fromBps(6000)));
    weights[@intFromEnum(Path.not_parent)] = fixed.mul(cost_to_their_plan, fixed.mul(fixed.one - situation.wants_to_parent, fixed.fromBps(9000)));
    weights[@intFromEnum(Path.safe_surrender)] = fixed.mul(cost_to_their_plan, fixed.fromBps(400));
    weights[@intFromEnum(Path.into_care)] = 0;

    if (situation.medical_reason) {
        weights[@intFromEnum(Path.not_parent)] = fixed.unit(weights[@intFromEnum(Path.not_parent)] + fixed.fromBps(6000));
    }

    // A path the region does not offer is weighted by how reachable it is
    // rather than removed, because somebody with money and a car still goes.
    var i: usize = 0;
    while (i < Path.count) : (i += 1) {
        const path: Path = @enumFromInt(i);
        if (!available(path, situation.region_id)) {
            const reachable = fixed.unit(@intCast(@min(@divTrunc(situation.liquid_cents * fixed.one, 150_000), @as(i64, fixed.one))));
            weights[i] = fixed.mul(weights[i], fixed.mul(reachable, fixed.fromBps(6000)));
        }
    }

    var chosen: usize = @intFromEnum(Path.parent_alone);
    var best: Fx = -1;
    i = 0;
    while (i < Path.count) : (i += 1) {
        const jitter = rng.nudge(rng.stream(h, @intCast(i)), fixed.fromBps(1200));
        const weight = weights[i] + jitter;
        if (weight > best) {
            best = weight;
            chosen = i;
        }
    }

    const path: Path = @enumFromInt(chosen);
    return .{
        .path = path,
        .cost_cents = costOf(path, situation.region_id),
        .travel_miles = travelMilesFor(path, situation.region_id),
        .locally_available = available(path, situation.region_id),
    };
}

/// What a path costs up front. The figures are the shape of what these things
/// cost in the United States rather than a sourced table.
pub fn costOf(path: Path, region_id: u16) Cents {
    const region = region_mod.byId(region_id);
    const scale = 7_500 + @as(Cents, fixed.toBps(region.rent_index));
    const base: Cents = switch (path) {
        .parent_together, .parent_alone, .parent_with_family_help => 1_450_000,
        .relinquish_for_adoption, .safe_surrender, .into_care => 0,
        .kinship_care => 120_000,
        .not_parent => 65_000,
    };
    return @divTrunc(base * scale, 10_000);
}

/// What raising a child actually takes per month, which is the number most
/// people underestimate before they have one.
pub fn monthlyCostCents(age_years: u16, region_id: u16, in_childcare: bool) Cents {
    const region = region_mod.byId(region_id);
    const scale = 7_500 + @as(Cents, fixed.toBps(region.rent_index));
    var base: Cents = switch (age_years) {
        0...2 => 95_000,
        3...5 => 85_000,
        6...12 => 78_000,
        13...17 => 92_000,
        else => 0,
    };
    if (in_childcare and age_years <= 5) base += 110_000;
    return @divTrunc(base * scale, 10_000);
}

/// Teenage parenthood, which the design names directly. The effect is real and
/// is not a sentence: education is interrupted, earnings are lower for years,
/// and the route back exists and is slower.
pub const TeenEffect = struct {
    /// Chance the education in progress is left, in basis points.
    leaves_education_bps: i64 = 0,
    /// What it takes off the earnings curve, in basis points, for a decade.
    earnings_penalty_bps: i64 = 0,
    /// Extra months to the next credential, for somebody who goes back.
    credential_delay_months: u16 = 0,
};

pub fn teenEffect(age_years: u16, family_support: Fx, partner_committed: bool) TeenEffect {
    if (age_years >= 20) return .{};
    var out: TeenEffect = .{
        .leaves_education_bps = 5_500,
        .earnings_penalty_bps = 2_200,
        .credential_delay_months = 48,
    };
    // Family and a committed partner are what change the outcome, which is the
    // finding the research is clearest about and the mechanic the engine takes
    // from it.
    const help = fixed.unit(fixed.mul(family_support, fixed.fromBps(6000)) + (if (partner_committed) fixed.fromBps(4000) else 0));
    out.leaves_education_bps -= @divTrunc(out.leaves_education_bps * @as(i64, fixed.toBps(help)), 10_000);
    out.earnings_penalty_bps -= @divTrunc(out.earnings_penalty_bps * @as(i64, fixed.toBps(help)), 20_000);
    out.credential_delay_months -= @intCast(@divTrunc(@as(i64, out.credential_delay_months) * @as(i64, fixed.toBps(help)), 20_000));
    return out;
}

/// What parenting alone costs beyond the money: hours, and the fact that there
/// is nobody to hand the child to.
pub fn singleParentLoad(children: u8, youngest_age: u16, family_support: Fx) Fx {
    if (children == 0) return 0;
    var load = fixed.mul(fixed.fromInt(children), fixed.fromBps(1800));
    if (youngest_age <= 5) load = fixed.unit(load + fixed.fromBps(2500));
    if (youngest_age <= 1) load = fixed.unit(load + fixed.fromBps(1500));
    return fixed.unit(load - fixed.mul(family_support, fixed.fromBps(3500)));
}

/// How well two people who are no longer together raise a child between them.
/// It is mostly about what is left of the relationship rather than about either
/// of them.
pub fn coParentingQuality(trust: Fx, tension: Fx, distance_miles: u16, support_paid: bool) Fx {
    var quality = fixed.unit(fixed.mul(trust, fixed.fromBps(5000)) + fixed.fromBps(2000));
    quality = fixed.unit(quality - fixed.mul(tension, fixed.fromBps(4500)));
    if (!support_paid) quality = fixed.unit(quality - fixed.fromBps(2500));
    const far = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(distance_miles, 500))), fixed.fromInt(500)));
    return fixed.unit(quality - fixed.mul(far, fixed.fromBps(2000)));
}

const testing = std.testing;

test "every path is named and says whether a child exists after it" {
    inline for (0..Path.count) |i| {
        const path: Path = @enumFromInt(i);
        try testing.expect(path.label().len > 0);
    }
    try testing.expect(Path.parent_alone.becomesAParent());
    try testing.expect(!Path.relinquish_for_adoption.becomesAParent());
    try testing.expect(Path.relinquish_for_adoption.childExists());
    try testing.expect(!Path.not_parent.childExists());
}

test "availability differs by region and distance is the real mechanic" {
    try testing.expect(available(.not_parent, 0));
    try testing.expect(!available(.not_parent, 3));
    try testing.expectEqual(@as(u16, 0), travelMilesFor(.not_parent, 0));
    try testing.expect(travelMilesFor(.not_parent, 3) > 300);
    // A safe surrender is available everywhere, which is the point of it.
    try testing.expect(available(.safe_surrender, 3));
}

test "a settled couple with money raise the child together" {
    const settled: Situation = .{
        .age_years = 31,
        .has_partner = true,
        .partner_committed = true,
        .income_cents = 700_000,
        .family_support = fixed.fromBps(6000),
        .wants_to_parent = fixed.fromBps(9000),
    };
    var together: u32 = 0;
    var trial: u64 = 0;
    while (trial < 400) : (trial += 1) {
        if (decide(settled, 1, trial, 1).path == .parent_together) together += 1;
    }
    try testing.expect(together > 300);
}

test "somebody who does not want to parent mostly does not" {
    const unwilling: Situation = .{
        .age_years = 23,
        .income_cents = 240_000,
        .in_education = true,
        .ambition = fixed.fromBps(9000),
        .wants_to_parent = fixed.fromBps(500),
        .region_id = 0,
        .liquid_cents = 200_000,
    };
    var parented: u32 = 0;
    var trial: u64 = 0;
    while (trial < 400) : (trial += 1) {
        if (decide(unwilling, 3, trial, 1).path.becomesAParent()) parented += 1;
    }
    try testing.expect(parented < 160);
}

test "the region changes what the same person can do" {
    const base: Situation = .{
        .age_years = 19,
        .income_cents = 90_000,
        .liquid_cents = 2_000,
        .in_education = true,
        .ambition = fixed.fromBps(8000),
        .wants_to_parent = fixed.fromBps(1500),
    };
    var urban = base;
    urban.region_id = 0;
    var rural = base;
    rural.region_id = 3;

    var urban_count: u32 = 0;
    var rural_count: u32 = 0;
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        if (decide(urban, 5, trial, 1).path == .not_parent) urban_count += 1;
        if (decide(rural, 5, trial, 1).path == .not_parent) rural_count += 1;
    }
    // Same person, same wish, different place: the distance decides it for
    // somebody with nothing to travel on.
    try testing.expect(urban_count > rural_count * 2);
    try testing.expect(rural_count >= 0);
}

test "family support opens the kinship route" {
    const alone: Situation = .{ .age_years = 18, .wants_to_parent = fixed.fromBps(2000), .in_education = true, .family_support = 0, .region_id = 3 };
    const supported: Situation = .{ .age_years = 18, .wants_to_parent = fixed.fromBps(2000), .in_education = true, .family_support = fixed.one, .region_id = 3 };

    var alone_kinship: u32 = 0;
    var supported_kinship: u32 = 0;
    var trial: u64 = 0;
    while (trial < 400) : (trial += 1) {
        if (decide(alone, 7, trial, 1).path == .kinship_care) alone_kinship += 1;
        if (decide(supported, 7, trial, 1).path == .kinship_care) supported_kinship += 1;
    }
    try testing.expect(supported_kinship > alone_kinship);
}

test "a child costs money every month and childcare doubles it" {
    const infant = monthlyCostCents(1, 1, false);
    const with_care = monthlyCostCents(1, 1, true);
    try testing.expect(infant > 0);
    try testing.expect(with_care > infant);
    try testing.expectEqual(@as(Cents, 0), monthlyCostCents(19, 1, false));
    try testing.expect(monthlyCostCents(1, 0, true) > monthlyCostCents(1, 3, true));
}

test "teenage parenthood is a real cost that family and a partner soften" {
    const alone = teenEffect(17, 0, false);
    const supported = teenEffect(17, fixed.one, true);
    try testing.expect(alone.leaves_education_bps > supported.leaves_education_bps);
    try testing.expect(alone.earnings_penalty_bps > supported.earnings_penalty_bps);
    try testing.expect(alone.credential_delay_months > supported.credential_delay_months);

    // And it is not a sentence: the route back exists, it is just slower.
    try testing.expect(alone.credential_delay_months < 120);
    // An adult carries none of it.
    try testing.expectEqual(@as(i64, 0), teenEffect(27, 0, false).leaves_education_bps);
}

test "parenting alone is heaviest with an infant and no family" {
    const hardest = singleParentLoad(2, 0, 0);
    const helped = singleParentLoad(2, 0, fixed.one);
    const older = singleParentLoad(2, 14, 0);
    try testing.expect(hardest > helped);
    try testing.expect(hardest > older);
    try testing.expectEqual(@as(Fx, 0), singleParentLoad(0, 0, 0));
}

test "co-parenting is about what is left of the relationship" {
    const good = coParentingQuality(fixed.fromBps(8000), 0, 5, true);
    const bitter = coParentingQuality(fixed.fromBps(2000), fixed.one, 5, true);
    const unpaid = coParentingQuality(fixed.fromBps(8000), 0, 5, false);
    const far = coParentingQuality(fixed.fromBps(8000), 0, 500, true);
    try testing.expect(good > bitter);
    try testing.expect(good > unpaid);
    try testing.expect(good > far);
}
