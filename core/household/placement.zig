//! Foster care, kinship care and adoption. Where a childhood begins for a lot
//! of people, and where it is interrupted for a lot more.
//!
//! Nothing here labels a child or a family. A removal is a circumstance, a
//! placement is a household, and every path through this system has a way out
//! of it, including the one that ends at eighteen with nobody waiting.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const store_mod = @import("../person/store.zig");
const household_mod = @import("household.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Id = store_mod.Id;

/// Why a child came into care. Neglect tied to poverty is the largest category
/// by a long way, which the engine states plainly because it is what the data
/// says and because it changes what the route home looks like.
pub const Reason = enum(u8) {
    none = 0,
    neglect_from_poverty,
    neglect,
    parental_dependency,
    parental_incarceration,
    parental_illness,
    parental_death,
    abandonment,
    relinquished,
    safe_surrender,
    abuse,
    unaccompanied,

    pub const count: usize = 12;

    pub fn label(r: Reason) []const u8 {
        return switch (r) {
            .none => "nothing",
            .neglect_from_poverty => "a household that could not cover what a child needs",
            .neglect => "neglect",
            .parental_dependency => "a parent's dependency",
            .parental_incarceration => "a parent inside",
            .parental_illness => "a parent's illness",
            .parental_death => "a parent's death",
            .abandonment => "abandonment",
            .relinquished => "a parent placing the child",
            .safe_surrender => "a safe surrender",
            .abuse => "abuse",
            .unaccompanied => "arriving with nobody",
        };
    }

    /// Whether the plan is to send the child home. For most reasons it is, and
    /// that is what a reunification programme is for.
    pub fn reunificationIsThePlan(r: Reason) bool {
        return switch (r) {
            .relinquished, .safe_surrender, .parental_death, .unaccompanied => false,
            else => true,
        };
    }

    /// How long the work takes before a court will look at it again, in months.
    pub fn planMonths(r: Reason) u16 {
        return switch (r) {
            .none => 0,
            // The cheapest one to fix and the most common: the household needs
            // money, housing and childcare rather than a programme.
            .neglect_from_poverty => 9,
            .neglect => 15,
            .parental_dependency => 18,
            .parental_incarceration => 24,
            .parental_illness => 12,
            .abuse => 24,
            else => 0,
        };
    }
};

pub const Kind = enum(u8) {
    none = 0,
    kinship,
    foster_family,
    treatment_foster,
    group_home,
    residential,
    shelter,
    pre_adoptive,
    adopted,
    reunified,
    independent_living,
    aged_out,

    pub const count: usize = 12;

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .none => "at home",
            .kinship => "with a relative",
            .foster_family => "with a foster family",
            .treatment_foster => "with a specialist foster family",
            .group_home => "a group home",
            .residential => "a residential placement",
            .shelter => "an emergency shelter",
            .pre_adoptive => "with a family who mean to adopt",
            .adopted => "adopted",
            .reunified => "back home",
            .independent_living => "an independent living programme",
            .aged_out => "aged out",
        };
    }

    /// How settled it is, which a child's development and schooling read. This
    /// is the number the whole system turns on: stability, not the label.
    pub fn stability(k: Kind) Fx {
        return switch (k) {
            .none, .adopted, .reunified => fixed.fromBps(9000),
            .kinship => fixed.fromBps(7500),
            .pre_adoptive => fixed.fromBps(7000),
            .foster_family => fixed.fromBps(5500),
            .treatment_foster => fixed.fromBps(5000),
            .independent_living => fixed.fromBps(4500),
            .group_home => fixed.fromBps(3000),
            .residential => fixed.fromBps(2500),
            .shelter => fixed.fromBps(1500),
            .aged_out => 0,
        };
    }

    pub fn inCare(k: Kind) bool {
        return switch (k) {
            .none, .adopted, .reunified, .aged_out => false,
            else => true,
        };
    }

    /// What the state pays the household per month to carry the child.
    pub fn stipendCents(k: Kind, region_id: u16) Cents {
        const region = region_mod.byId(region_id);
        const base: Cents = switch (k) {
            .kinship => 62_000,
            .foster_family => 78_000,
            .treatment_foster => 145_000,
            .pre_adoptive => 78_000,
            .group_home, .residential => 0,
            else => 0,
        };
        return @divTrunc(base * (7_500 + @as(Cents, fixed.toBps(region.rent_index))), 10_000);
    }
};

/// What a child in care carries with them. Fixed size, so it costs nothing.
pub const Placement = struct {
    kind: Kind = .none,
    reason: Reason = .none,
    household: u32 = household_mod.no_household,
    /// Months in this placement, and how many placements there have been.
    months_here: u16 = 0,
    placements: u8 = 0,
    /// Months in care altogether, which is what the statistics are about.
    months_in_care: u16 = 0,
    /// Whether siblings were kept together, which is the single thing children
    /// in care ask for most and get least.
    siblings_together: bool = true,
    /// Months of work done on the plan to send the child home.
    plan_months_done: u16 = 0,
    /// Whether the parental rights have been ended, after which reunification
    /// is no longer the plan and adoption is.
    rights_terminated: bool = false,
    /// Extended support past eighteen, which some states offer to twenty one
    /// and which changes the aging out outcome more than anything else.
    extended_support: bool = false,

    /// How much the moving about has cost. Each move costs a school, a
    /// friendship and a sense that anywhere is home.
    pub fn instability(p: Placement) Fx {
        const moves = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(p.placements, 10))), fixed.fromInt(10)));
        const base = fixed.one - p.kind.stability();
        return fixed.unit(fixed.mul(base, fixed.fromBps(6000)) + fixed.mul(moves, fixed.fromBps(4000)));
    }
};

/// Whether a child is removed at all. A conjunction, like every hardship in the
/// engine: poverty alone is not neglect, and the engine refuses to treat it as
/// though it were.
pub const Risk = struct {
    /// Household resources per head, in the unit interval.
    resources: Fx = fixed.half,
    housing_unstable: bool = false,
    parental_dependency: Fx = 0,
    parental_incarceration: bool = false,
    parental_illness: Fx = 0,
    /// Adults in the household, where none is its own circumstance.
    adults: u8 = 2,
    /// Whoever is watching: a school, a clinic, a neighbour.
    observed: bool = true,
    family_support: Fx = fixed.half,
};

pub fn removalReason(risk: Risk, seed: u64, subject: u64, tick: u64) Reason {
    // Two pressures at once, never one. Being poor is not a reason and the
    // engine will not make it one.
    var pressures: u8 = 0;
    if (risk.resources < fixed.fromBps(2000)) pressures += 1;
    if (risk.housing_unstable) pressures += 1;
    if (risk.parental_dependency > fixed.fromBps(6000)) pressures += 1;
    if (risk.parental_incarceration) pressures += 1;
    if (risk.parental_illness > fixed.fromBps(7000)) pressures += 1;
    if (risk.adults == 0) pressures += 1;
    if (pressures < 2) return .none;

    // And somebody has to see it, which is why a child in a rural county with
    // no clinic and no school nurse stays where they are for longer.
    if (!risk.observed) return .none;

    const h = rng.derive(seed, subject, tick, .household_event);
    const odds = fixed.unit(
        fixed.mul(fixed.fromInt(pressures), fixed.fromBps(1400)) -
            fixed.mul(risk.family_support, fixed.fromBps(2500)),
    );
    if (!rng.chance(h, fixed.mul(odds, fixed.fromBps(2000)))) return .none;

    // Which reason, from what is actually present.
    if (risk.adults == 0) return .abandonment;
    if (risk.parental_incarceration) return .parental_incarceration;
    if (risk.parental_dependency > fixed.fromBps(6000)) return .parental_dependency;
    if (risk.parental_illness > fixed.fromBps(7000)) return .parental_illness;
    if (risk.resources < fixed.fromBps(2000)) return .neglect_from_poverty;
    return .neglect;
}

/// Where a child goes first. Kinship before anything else, which is both the
/// law's preference and the better outcome.
pub fn firstPlacement(reason: Reason, kinship_available: bool, age_years: u16, seed: u64, subject: u64, tick: u64) Kind {
    if (kinship_available) return .kinship;
    const h = rng.derive(seed, subject, tick, .region_draw);
    // Older children are placed in family homes far less often, which is the
    // hardest fact in this part of the system.
    const family_odds: Fx = if (age_years < 6)
        fixed.fromBps(8500)
    else if (age_years < 12)
        fixed.fromBps(6500)
    else
        fixed.fromBps(3500);

    if (rng.chance(h, family_odds)) {
        return if (reason == .abuse) .treatment_foster else .foster_family;
    }
    return if (age_years >= 12) .group_home else .shelter;
}

/// Whether this placement holds. Most do not for long, and each move is the
/// cost the instability number carries.
pub fn placementHolds(placement: Placement, carer_quality: Fx, seed: u64, subject: u64, tick: u64) bool {
    const h = rng.derive(seed, subject, tick, .household_event);
    const settled = fixed.unit(
        fixed.mul(placement.kind.stability(), fixed.fromBps(5000)) +
            fixed.mul(carer_quality, fixed.fromBps(4000)) +
            (if (placement.siblings_together) fixed.fromBps(1000) else 0),
    );
    // A placement that has already lasted a year usually lasts.
    const tenure = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(placement.months_here, 24))), fixed.fromInt(24)));
    const odds = fixed.unit(settled + fixed.mul(tenure, fixed.fromBps(3000)));
    return rng.chance(h, odds);
}

/// Whether the work to send a child home has been done. The route is real and
/// most children in care do go home, which the engine says plainly.
pub fn reunifies(placement: Placement, parent_progress: Fx, seed: u64, subject: u64, tick: u64) bool {
    if (!placement.reason.reunificationIsThePlan()) return false;
    if (placement.rights_terminated) return false;
    if (placement.plan_months_done < placement.reason.planMonths()) return false;
    const h = rng.derive(seed, subject, tick, .recovery);
    return rng.chance(h, fixed.unit(fixed.fromBps(3000) + fixed.mul(parent_progress, fixed.fromBps(6000))));
}

/// Whether rights are ended, which the law requires a court to consider once a
/// child has been in care long enough. After it, the plan is adoption.
pub fn rightsTerminated(placement: Placement, parent_progress: Fx) bool {
    if (placement.rights_terminated) return true;
    if (!placement.reason.reunificationIsThePlan()) return true;
    // Fifteen of the last twenty two months is the usual trigger.
    if (placement.months_in_care < 15) return false;
    return parent_progress < fixed.fromBps(3000);
}

/// Who adopts, and from where. Each of these is a real route with a real cost
/// and a real wait.
pub const AdoptionRoute = enum(u8) {
    from_foster_care = 0,
    kinship,
    step_parent,
    private_infant,
    international,

    pub const count: usize = 5;

    pub fn label(r: AdoptionRoute) []const u8 {
        return switch (r) {
            .from_foster_care => "from foster care",
            .kinship => "by a relative",
            .step_parent => "by a step parent",
            .private_infant => "a private adoption",
            .international => "from another country",
        };
    }

    pub fn costCents(r: AdoptionRoute) Cents {
        return switch (r) {
            // The one the state pays for, which almost nobody knows.
            .from_foster_care => 0,
            .kinship => 180_000,
            .step_parent => 250_000,
            .private_infant => 4_500_000,
            .international => 5_200_000,
        };
    }

    pub fn waitMonths(r: AdoptionRoute) u16 {
        return switch (r) {
            .from_foster_care => 14,
            .kinship => 9,
            .step_parent => 6,
            .private_infant => 24,
            .international => 30,
        };
    }

    /// Ongoing support after the adoption, which exists for the foster route
    /// and is what makes it possible for a household with no money.
    pub fn monthlySubsidyCents(r: AdoptionRoute, region_id: u16) Cents {
        const region = region_mod.byId(region_id);
        const base: Cents = switch (r) {
            .from_foster_care => 68_000,
            .kinship => 40_000,
            else => 0,
        };
        return @divTrunc(base * (7_500 + @as(Cents, fixed.toBps(region.rent_index))), 10_000);
    }
};

/// Whether a household can adopt by this route, which is mostly money for the
/// private ones and mostly patience for the public one.
pub fn canAdopt(route: AdoptionRoute, liquid_cents: Cents, housing_stable: bool, has_record: bool) bool {
    if (!housing_stable) return false;
    // A record closes the private routes and is weighed rather than fatal for
    // the public one, which is how it actually works.
    if (has_record and route != .from_foster_care and route != .kinship) return false;
    return liquid_cents >= route.costCents();
}

/// Aging out. The hardest outcome the engine models, and the one with the
/// clearest evidence behind it. Extended support to twenty one changes it more
/// than anything else, which is why it is a field rather than a constant.
pub const AgingOut = struct {
    /// Chance of being without housing within a year, in basis points.
    homeless_within_a_year_bps: i64 = 0,
    /// Chance of holding a diploma or equivalency.
    has_credential_bps: i64 = 0,
    /// Chance of being in work or school at twenty one.
    engaged_at_21_bps: i64 = 0,
    /// Whether anybody is actually expecting to hear from them, which is the
    /// thing that predicts everything else.
    has_a_lasting_adult: bool = false,
};

pub fn agingOutOutlook(placement: Placement, lasting_adult: bool, seed: u64, subject: u64) AgingOut {
    var out: AgingOut = .{
        .homeless_within_a_year_bps = 2_500,
        .has_credential_bps = 5_500,
        .engaged_at_21_bps = 4_500,
        .has_a_lasting_adult = lasting_adult,
    };

    // Every move costs.
    const moved = @as(i64, @min(placement.placements, 10));
    out.homeless_within_a_year_bps += moved * 180;
    out.has_credential_bps -= moved * 220;
    out.engaged_at_21_bps -= moved * 200;

    // A group home or a residential placement is a worse start than a family.
    if (placement.kind == .group_home or placement.kind == .residential) {
        out.homeless_within_a_year_bps += 900;
        out.has_credential_bps -= 800;
    }

    // The two things that change it.
    if (placement.extended_support) {
        out.homeless_within_a_year_bps -= 1_100;
        out.has_credential_bps += 1_600;
        out.engaged_at_21_bps += 1_800;
    }
    if (lasting_adult) {
        out.homeless_within_a_year_bps -= 900;
        out.has_credential_bps += 1_200;
        out.engaged_at_21_bps += 1_500;
    }

    const h = rng.derive(seed, subject, 0, .region_draw);
    const jitter: i64 = @intCast(rng.below(h, 600));
    out.homeless_within_a_year_bps += jitter - 300;

    out.homeless_within_a_year_bps = std.math.clamp(out.homeless_within_a_year_bps, 200, 6_000);
    out.has_credential_bps = std.math.clamp(out.has_credential_bps, 1_500, 9_500);
    out.engaged_at_21_bps = std.math.clamp(out.engaged_at_21_bps, 1_000, 9_500);
    return out;
}

/// What a young person leaving care can reach for. Never an empty list, like
/// every other hardship in the engine.
pub const Support = enum(u8) {
    extended_foster_care = 0,
    tuition_waiver,
    education_voucher,
    transitional_housing,
    a_former_carer,
    a_sibling,
    independent_living_programme,
    medicaid_to_26,

    pub const count: usize = 8;

    pub fn label(s: Support) []const u8 {
        return switch (s) {
            .extended_foster_care => "staying in care past eighteen",
            .tuition_waiver => "a tuition waiver",
            .education_voucher => "an education voucher",
            .transitional_housing => "transitional housing",
            .a_former_carer => "a carer who stayed in touch",
            .a_sibling => "a sibling",
            .independent_living_programme => "an independent living programme",
            .medicaid_to_26 => "medical cover to twenty six",
        };
    }
};

pub fn supportsFor(placement: Placement, out: []Support) usize {
    var n: usize = 0;
    // These three are a right rather than a favour for anybody who was in care.
    const always = [_]Support{ .tuition_waiver, .education_voucher, .medicaid_to_26, .independent_living_programme, .transitional_housing };
    for (always) |support| {
        if (n < out.len) {
            out[n] = support;
            n += 1;
        }
    }
    if (placement.extended_support and n < out.len) {
        out[n] = .extended_foster_care;
        n += 1;
    }
    if (placement.siblings_together and n < out.len) {
        out[n] = .a_sibling;
        n += 1;
    }
    if (placement.months_here >= 24 and n < out.len) {
        out[n] = .a_former_carer;
        n += 1;
    }
    return n;
}

const testing = std.testing;

test "every reason, kind, route and support is named" {
    inline for (0..Reason.count) |i| try testing.expect(Reason.label(@enumFromInt(i)).len > 0);
    inline for (0..Kind.count) |i| try testing.expect(Kind.label(@enumFromInt(i)).len > 0);
    inline for (0..AdoptionRoute.count) |i| try testing.expect(AdoptionRoute.label(@enumFromInt(i)).len > 0);
    inline for (0..Support.count) |i| try testing.expect(Support.label(@enumFromInt(i)).len > 0);
}

test "poverty alone is never a reason to remove a child" {
    // The engine refuses to treat being poor as neglect. One pressure, however
    // severe, is not a removal.
    const poor_only: Risk = .{ .resources = 0, .observed = true, .family_support = 0 };
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        try testing.expectEqual(Reason.none, removalReason(poor_only, 1, trial, 1));
    }
}

test "a conjunction of pressures does lead to a removal" {
    const compounded: Risk = .{
        .resources = 0,
        .housing_unstable = true,
        .parental_dependency = fixed.fromBps(8000),
        .observed = true,
        .family_support = 0,
    };
    var removals: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        if (removalReason(compounded, 3, trial, 1) != .none) removals += 1;
    }
    try testing.expect(removals > 100);
}

test "nobody watching means nobody acts" {
    const unobserved: Risk = .{
        .resources = 0,
        .housing_unstable = true,
        .parental_dependency = fixed.one,
        .observed = false,
    };
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        try testing.expectEqual(Reason.none, removalReason(unobserved, 5, trial, 1));
    }
}

test "family support holds a household together" {
    const unsupported: Risk = .{ .resources = 0, .housing_unstable = true, .observed = true, .family_support = 0 };
    const supported: Risk = .{ .resources = 0, .housing_unstable = true, .observed = true, .family_support = fixed.one };

    var without: u32 = 0;
    var with: u32 = 0;
    var trial: u64 = 0;
    while (trial < 3000) : (trial += 1) {
        if (removalReason(unsupported, 7, trial, 1) != .none) without += 1;
        if (removalReason(supported, 7, trial, 1) != .none) with += 1;
    }
    try testing.expect(without > with);
}

test "kinship comes first and a young child reaches a family home more often" {
    try testing.expectEqual(Kind.kinship, firstPlacement(.neglect, true, 9, 1, 1, 1));

    var young_family: u32 = 0;
    var older_family: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        const young = firstPlacement(.neglect, false, 4, 3, trial, 1);
        const older = firstPlacement(.neglect, false, 15, 3, trial, 1);
        if (young == .foster_family or young == .treatment_foster) young_family += 1;
        if (older == .foster_family or older == .treatment_foster) older_family += 1;
    }
    try testing.expect(young_family > older_family * 2);
    try testing.expect(older_family > 0);
}

test "stability is what the system turns on, not the label" {
    try testing.expect(Kind.kinship.stability() > Kind.foster_family.stability());
    try testing.expect(Kind.foster_family.stability() > Kind.group_home.stability());
    try testing.expect(Kind.group_home.stability() > Kind.shelter.stability());
    try testing.expect(Kind.adopted.stability() > Kind.pre_adoptive.stability());
}

test "moving about costs a child, and a settled placement does not" {
    const settled: Placement = .{ .kind = .kinship, .placements = 1, .months_here = 30 };
    const moved: Placement = .{ .kind = .group_home, .placements = 8, .months_here = 2 };
    try testing.expect(moved.instability() > settled.instability());
}

test "a placement that has lasted a year usually lasts" {
    const fresh: Placement = .{ .kind = .foster_family, .months_here = 1 };
    const settled: Placement = .{ .kind = .foster_family, .months_here = 24 };

    var fresh_held: u32 = 0;
    var settled_held: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (placementHolds(fresh, fixed.half, 9, trial, 1)) fresh_held += 1;
        if (placementHolds(settled, fixed.half, 9, trial, 1)) settled_held += 1;
    }
    try testing.expect(settled_held > fresh_held);
}

test "most children go home, and the work is what gets them there" {
    const ready: Placement = .{ .kind = .foster_family, .reason = .neglect_from_poverty, .plan_months_done = 12, .months_in_care = 12 };
    var home: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (reunifies(ready, fixed.fromBps(8000), 11, trial, 1)) home += 1;
    }
    try testing.expect(home > 700);

    // Work not done, no reunification.
    const unready: Placement = .{ .kind = .foster_family, .reason = .neglect, .plan_months_done = 2, .months_in_care = 2 };
    try testing.expect(!reunifies(unready, fixed.one, 11, 1, 1));

    // And a relinquishment was never going to be a reunification.
    const placed: Placement = .{ .kind = .pre_adoptive, .reason = .relinquished, .plan_months_done = 60 };
    try testing.expect(!reunifies(placed, fixed.one, 11, 1, 1));
}

test "rights end only after long enough and only without progress" {
    const early: Placement = .{ .reason = .neglect, .months_in_care = 6 };
    try testing.expect(!rightsTerminated(early, 0));

    const long_no_progress: Placement = .{ .reason = .neglect, .months_in_care = 20 };
    try testing.expect(rightsTerminated(long_no_progress, fixed.fromBps(1000)));

    const long_with_progress: Placement = .{ .reason = .neglect, .months_in_care = 20 };
    try testing.expect(!rightsTerminated(long_with_progress, fixed.fromBps(8000)));
}

test "the foster route costs nothing and the private one costs everything" {
    try testing.expectEqual(@as(Cents, 0), AdoptionRoute.from_foster_care.costCents());
    try testing.expect(AdoptionRoute.private_infant.costCents() > 4_000_000);
    try testing.expect(AdoptionRoute.from_foster_care.monthlySubsidyCents(1) > 0);
    try testing.expectEqual(@as(Cents, 0), AdoptionRoute.private_infant.monthlySubsidyCents(1));

    // A household with nothing can adopt from foster care and cannot privately.
    try testing.expect(canAdopt(.from_foster_care, 0, true, false));
    try testing.expect(!canAdopt(.private_infant, 0, true, false));
    // Unstable housing closes all of them.
    try testing.expect(!canAdopt(.from_foster_care, 10_000_000, false, false));
    // A record closes the private routes and not the public one.
    try testing.expect(canAdopt(.from_foster_care, 0, true, true));
    try testing.expect(!canAdopt(.private_infant, 10_000_000, true, true));
}

test "aging out is the hardest outcome and support changes it most" {
    const unsupported: Placement = .{ .kind = .group_home, .placements = 7 };
    const supported: Placement = .{ .kind = .foster_family, .placements = 2, .extended_support = true };

    const bad = agingOutOutlook(unsupported, false, 1, 1);
    const better = agingOutOutlook(supported, true, 1, 1);

    try testing.expect(bad.homeless_within_a_year_bps > better.homeless_within_a_year_bps);
    try testing.expect(better.has_credential_bps > bad.has_credential_bps);
    try testing.expect(better.engaged_at_21_bps > bad.engaged_at_21_bps);
    try testing.expect(better.has_a_lasting_adult);

    // However bad it is, it is never a certainty in either direction.
    try testing.expect(bad.homeless_within_a_year_bps < 10_000);
    try testing.expect(bad.has_credential_bps > 0);
}

test "somebody leaving care always has something to reach for" {
    const bare: Placement = .{ .kind = .group_home, .placements = 9, .siblings_together = false };
    var out: [Support.count]Support = undefined;
    const n = supportsFor(bare, &out);
    try testing.expect(n >= 5);
    for (out[0..n]) |support| try testing.expect(support.label().len > 0);

    const held: Placement = .{ .kind = .foster_family, .months_here = 36, .siblings_together = true, .extended_support = true };
    const m = supportsFor(held, &out);
    try testing.expect(m > n);
}

test "the plan has a length and a relinquishment has none" {
    try testing.expect(Reason.neglect_from_poverty.planMonths() < Reason.abuse.planMonths());
    try testing.expectEqual(@as(u16, 0), Reason.relinquished.planMonths());
    try testing.expect(Reason.neglect.reunificationIsThePlan());
    try testing.expect(!Reason.safe_surrender.reunificationIsThePlan());
}
