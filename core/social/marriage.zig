//! Marriage and its ending. The legal and financial merge, then the filing,
//! the grounds, the property division, the custody plan, spousal support and
//! child support with the arrears and the enforcement that follow it.
//!
//! Divorce is a common life path rather than a failure state. It is expensive
//! in money, time and relationships, and the engine models all three.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Id = store_mod.Id;

pub const Status = enum(u8) {
    single = 0,
    cohabiting,
    engaged,
    married,
    separated,
    divorcing,
    divorced,
    widowed,
    remarried,

    pub const count: usize = 9;

    pub fn label(s: Status) []const u8 {
        return switch (s) {
            .single => "single",
            .cohabiting => "living together",
            .engaged => "engaged",
            .married => "married",
            .separated => "separated",
            .divorcing => "going through a divorce",
            .divorced => "divorced",
            .widowed => "widowed",
            .remarried => "remarried",
        };
    }

    /// Whether the law treats the two as one household for money and tax.
    pub fn merged(s: Status) bool {
        return s == .married or s == .remarried;
    }
};

/// Why it ended, which the record carries and which a plea for custody reads.
pub const Grounds = enum(u8) {
    irreconcilable = 0,
    money,
    infidelity,
    addiction,
    abandonment,
    distance,
    growing_apart,
    family_pressure,
    abuse,

    pub const count: usize = 9;

    pub fn label(g: Grounds) []const u8 {
        return switch (g) {
            .irreconcilable => "irreconcilable differences",
            .money => "money",
            .infidelity => "an affair",
            .addiction => "a dependency",
            .abandonment => "abandonment",
            .distance => "distance",
            .growing_apart => "growing apart",
            .family_pressure => "family",
            .abuse => "abuse",
        };
    }

    /// Whether a court will weigh it when deciding custody and support. Most
    /// states do not, which is what no fault means, and two of these are the
    /// exception everywhere.
    pub fn weighedByTheCourt(g: Grounds) bool {
        return g == .abuse or g == .abandonment;
    }
};

/// How a state divides what a marriage built. Every state is one of these two.
pub const PropertyRule = enum(u8) {
    equitable_distribution = 0,
    community_property,

    pub fn label(r: PropertyRule) []const u8 {
        return switch (r) {
            .equitable_distribution => "equitable distribution",
            .community_property => "community property",
        };
    }
};

pub fn propertyRuleFor(region_id: u16) PropertyRule {
    return switch (region_id) {
        // Standing in for the nine community property states.
        2, 3 => .community_property,
        else => .equitable_distribution,
    };
}

pub const Stage = enum(u8) {
    none = 0,
    separated,
    filed,
    served,
    discovery,
    negotiating,
    contested_hearing,
    judgment,
    final,

    pub fn label(s: Stage) []const u8 {
        return switch (s) {
            .none => "nothing filed",
            .separated => "living apart",
            .filed => "a petition filed",
            .served => "the papers served",
            .discovery => "discovery",
            .negotiating => "negotiating",
            .contested_hearing => "a contested hearing",
            .judgment => "a judgment entered",
            .final => "final",
        };
    }

    pub fn next(s: Stage, contested: bool) Stage {
        return switch (s) {
            .none => .separated,
            .separated => .filed,
            .filed => .served,
            .served => .discovery,
            .discovery => .negotiating,
            .negotiating => if (contested) .contested_hearing else .judgment,
            .contested_hearing => .judgment,
            .judgment => .final,
            .final => .final,
        };
    }

    /// Months at this stage. A contested divorce is slow because the hearing
    /// is slow, which is most of what makes it expensive.
    pub fn months(s: Stage) u16 {
        return switch (s) {
            .none => 0,
            .separated => 6,
            .filed => 1,
            .served => 1,
            .discovery => 4,
            .negotiating => 3,
            .contested_hearing => 9,
            .judgment => 1,
            .final => 0,
        };
    }
};

/// How the children are divided, which decides the support and most of what
/// the next twenty years look like for everybody.
pub const Custody = enum(u8) {
    joint_equal = 0,
    joint_primary_one,
    sole_one,
    sole_other,
    split_siblings,
    third_party,

    pub const count: usize = 6;

    pub fn label(c: Custody) []const u8 {
        return switch (c) {
            .joint_equal => "shared equally",
            .joint_primary_one => "shared, with one home as the main one",
            .sole_one => "with one parent",
            .sole_other => "with the other parent",
            .split_siblings => "the siblings split between the two",
            .third_party => "with somebody who is not a parent",
        };
    }

    /// The share of nights the paying parent has, in basis points, which is
    /// what the support formula reads.
    pub fn payingParentNightsBps(c: Custody) i64 {
        return switch (c) {
            .joint_equal => 5_000,
            .joint_primary_one => 3_000,
            .sole_one, .sole_other => 1_500,
            .split_siblings => 5_000,
            .third_party => 500,
        };
    }
};

pub const Marriage = struct {
    spouse: Id = store_mod.nobody,
    status: Status = .single,
    /// When it began and when it ended, in engine minutes.
    began_minute: u64 = 0,
    ended_minute: u64 = 0,
    grounds: Grounds = .irreconcilable,
    stage: Stage = .none,
    months_at_stage: u16 = 0,
    contested: bool = false,
    custody: Custody = .joint_equal,
    /// Monthly obligations that outlive the marriage.
    child_support_cents: Cents = 0,
    spousal_support_cents: Cents = 0,
    spousal_support_months_left: u16 = 0,
    /// What is owed and was not paid, which is the thing that compounds.
    arrears_cents: Cents = 0,
    /// Whether the obligation is being enforced, which changes a wage packet.
    enforced: bool = false,
    legal_cost_cents: Cents = 0,

    pub fn yearsMarried(m: Marriage, now: u64) u32 {
        // Nobody has been married since the epoch. A marriage that never began
        // is nought years long, not a hundred and forty five.
        if (m.began_minute == 0) return 0;
        const calendar = @import("../time/calendar.zig");
        const end = if (m.ended_minute > 0) m.ended_minute else now;
        return calendar.yearsBetween(m.began_minute, end);
    }
};

/// What a divorce costs in fees, which is the number that keeps people married
/// who would rather not be.
pub fn legalCostCents(contested: bool, children: u8, assets_cents: Cents) Cents {
    var cost: Cents = if (contested) 1_800_000 else 120_000;
    const per_child: Cents = if (contested) 400_000 else 60_000;
    cost += @as(Cents, children) * per_child;
    // A bigger estate is a longer argument.
    const estate_divisor: Cents = if (contested) 20 else 100;
    cost += @divTrunc(assets_cents, estate_divisor);
    return cost;
}

/// Who gets what. Equitable distribution weighs the length of the marriage and
/// what each side earns; community property splits the marital half down the
/// middle whatever either side earns.
pub const Division = struct {
    /// Share of the marital estate to the person asking, in basis points.
    share_bps: i64 = 5_000,
    /// What each side keeps from before the marriage, which is not divided.
    separate_kept_cents: Cents = 0,
};

pub fn divide(
    rule: PropertyRule,
    years_married: u32,
    my_monthly_income_cents: Cents,
    their_monthly_income_cents: Cents,
    my_separate_cents: Cents,
    primary_carer: bool,
) Division {
    var out: Division = .{ .separate_kept_cents = my_separate_cents };

    switch (rule) {
        .community_property => {
            out.share_bps = 5_000;
        },
        .equitable_distribution => {
            // The lower earner takes more, more so the longer it lasted, and
            // the parent the children live with takes more again because the
            // home goes with them.
            const total = my_monthly_income_cents + their_monthly_income_cents;
            var share: i64 = 5_000;
            if (total > 0) {
                const my_share = @divTrunc(my_monthly_income_cents * 10_000, total);
                // Halfway between an even split and an inverse of the earnings.
                share = @divTrunc(5_000 + (10_000 - my_share), 2);
            }
            const length_weight: i64 = @intCast(@min(years_married, 20));
            share += @divTrunc((share - 5_000) * length_weight, 40);
            if (primary_carer) share += 500;
            // Courts rarely go past a seventy five to twenty five split, and the
            // clamp has to be wide enough that the length of the marriage still
            // moves the number rather than being swallowed by the bound.
            out.share_bps = std.math.clamp(share, 2_500, 7_500);
        },
    }
    return out;
}

/// Spousal support. Short marriages get none; long ones where one side gave up
/// an income get it for years, which is the honest shape of the rule.
pub fn spousalSupport(
    years_married: u32,
    my_monthly_income_cents: Cents,
    their_monthly_income_cents: Cents,
) struct { monthly_cents: Cents, months: u16 } {
    if (years_married < 3) return .{ .monthly_cents = 0, .months = 0 };
    if (their_monthly_income_cents >= my_monthly_income_cents) return .{ .monthly_cents = 0, .months = 0 };

    const gap = my_monthly_income_cents - their_monthly_income_cents;
    const monthly = @divTrunc(gap * 3, 10);
    // About a third of the length of the marriage, and indefinite past twenty
    // years, which the engine caps at twenty five years of payments.
    const months: u16 = if (years_married >= 20) 300 else @intCast(@min(years_married * 4, 240));
    return .{ .monthly_cents = monthly, .months = months };
}

/// Child support, on the income shares model most states use: what the two
/// together would have spent on the children, apportioned by income, adjusted
/// for the nights the paying parent has.
pub fn childSupport(
    children: u8,
    payer_monthly_cents: Cents,
    other_monthly_cents: Cents,
    custody: Custody,
    region_id: u16,
) Cents {
    if (children == 0) return 0;
    const combined = payer_monthly_cents + other_monthly_cents;
    if (combined <= 0) return 0;

    // The basic obligation as a share of combined income, falling per child
    // because children share a roof.
    const basic_bps: i64 = switch (children) {
        0 => 0,
        1 => 1_700,
        2 => 2_500,
        3 => 3_000,
        else => 3_400,
    };
    var obligation = @divTrunc(combined * basic_bps, 10_000);

    // Apportioned by what this parent earns of the two.
    obligation = @divTrunc(obligation * payer_monthly_cents, combined);

    // And reduced by the nights they already have the children.
    const nights = custody.payingParentNightsBps();
    obligation -= @divTrunc(obligation * nights, 10_000);

    // A regional cost adjustment, because a child costs more in some places.
    const region = @import("../population/region.zig").byId(region_id);
    obligation = @divTrunc(obligation * (7_500 + @as(Cents, fixed.toBps(region.rent_index))), 10_000);

    // Nobody is ordered to pay more than half of what they earn, and a
    // minimum order exists even at no income, which is how arrears start.
    const ceiling = @divTrunc(payer_monthly_cents, 2);
    if (payer_monthly_cents <= 0) return 5_000;
    return @max(@min(obligation, ceiling), 5_000);
}

/// What happens when it is not paid. Every stage is reversible, and the last
/// one takes it out of the wage packet before it arrives.
pub const Enforcement = enum(u8) {
    none = 0,
    notice,
    income_withholding,
    licence_suspended,
    tax_refund_intercept,
    contempt,

    pub fn label(e: Enforcement) []const u8 {
        return switch (e) {
            .none => "nothing",
            .notice => "a notice",
            .income_withholding => "withheld from the wage",
            .licence_suspended => "a licence suspended",
            .tax_refund_intercept => "the refund intercepted",
            .contempt => "a contempt finding",
        };
    }

    pub fn next(e: Enforcement) Enforcement {
        return switch (e) {
            .none => .notice,
            .notice => .income_withholding,
            .income_withholding => .tax_refund_intercept,
            .tax_refund_intercept => .licence_suspended,
            .licence_suspended => .contempt,
            .contempt => .contempt,
        };
    }

    /// Paying clears it one step at a time, and a modification clears it
    /// outright, which is the route most people never know they have.
    pub fn eased(e: Enforcement) Enforcement {
        return switch (e) {
            .none, .notice => .none,
            .income_withholding => .notice,
            .tax_refund_intercept => .income_withholding,
            .licence_suspended => .tax_refund_intercept,
            .contempt => .licence_suspended,
        };
    }
};

/// A support order can be modified when what somebody earns changes
/// materially. This is the honest route out of arrears that is not paying them.
pub fn modificationWarranted(ordered_cents: Cents, income_now_cents: Cents, children: u8, custody: Custody, region_id: u16) bool {
    const fair = childSupport(children, income_now_cents, income_now_cents, custody, region_id);
    if (ordered_cents == 0) return false;
    const difference = @abs(ordered_cents - fair);
    return @divTrunc(difference * 100, @max(ordered_cents, 1)) >= 15;
}

/// Advances a divorce by a month. Answers true when it becomes final.
pub fn advanceStage(marriage: *Marriage) bool {
    if (marriage.stage == .final or marriage.stage == .none) return false;
    marriage.months_at_stage +|= 1;
    if (marriage.months_at_stage < marriage.stage.months()) return false;
    marriage.stage = marriage.stage.next(marriage.contested);
    marriage.months_at_stage = 0;
    return marriage.stage == .final;
}

/// Whether the two reconcile instead. It happens, more often in the early
/// stages, and the engine does not pretend otherwise.
pub fn reconciles(marriage: Marriage, closeness: Fx, seed: u64, subject: u64, tick: u64) bool {
    if (marriage.stage == .judgment or marriage.stage == .final) return false;
    if (marriage.grounds == .abuse) return false;
    const early: Fx = switch (marriage.stage) {
        .separated => fixed.fromBps(2500),
        .filed, .served => fixed.fromBps(1200),
        else => fixed.fromBps(400),
    };
    const h = rng.derive(seed, subject, tick, .relation_response);
    return rng.chance(h, fixed.mul(early, fixed.unit(fixed.fromBps(3000) + fixed.mul(closeness, fixed.fromBps(7000)))));
}

const testing = std.testing;

test "every status, grounds, stage and custody shape is named" {
    inline for (0..Status.count) |i| try testing.expect(Status.label(@enumFromInt(i)).len > 0);
    inline for (0..Grounds.count) |i| try testing.expect(Grounds.label(@enumFromInt(i)).len > 0);
    inline for (0..9) |i| try testing.expect(Stage.label(@enumFromInt(i)).len > 0);
    inline for (0..Custody.count) |i| try testing.expect(Custody.label(@enumFromInt(i)).len > 0);
    inline for (0..6) |i| try testing.expect(Enforcement.label(@enumFromInt(i)).len > 0);
}

test "a marriage that never began is nought years long" {
    const never: Marriage = .{};
    try testing.expectEqual(@as(u32, 0), never.yearsMarried(80_000_000));
}

test "a divorce runs through its stages and a contested one is slower" {
    var quick: Marriage = .{ .stage = .separated, .contested = false };
    var slow: Marriage = .{ .stage = .separated, .contested = true };

    var quick_months: u16 = 0;
    while (quick.stage != .final and quick_months < 400) : (quick_months += 1) _ = advanceStage(&quick);
    var slow_months: u16 = 0;
    while (slow.stage != .final and slow_months < 400) : (slow_months += 1) _ = advanceStage(&slow);

    try testing.expectEqual(Stage.final, quick.stage);
    try testing.expectEqual(Stage.final, slow.stage);
    try testing.expect(slow_months > quick_months);
}

test "a contested divorce with children and an estate costs real money" {
    const simple = legalCostCents(false, 0, 0);
    const hard = legalCostCents(true, 3, 40_000_000);
    try testing.expect(hard > simple * 10);
    try testing.expect(simple > 0);
}

test "community property splits down the middle whatever either side earns" {
    const division = divide(.community_property, 18, 900_000, 100_000, 500_000, true);
    try testing.expectEqual(@as(i64, 5_000), division.share_bps);
    try testing.expectEqual(@as(Cents, 500_000), division.separate_kept_cents);
}

test "equitable distribution favours the lower earner and the carer" {
    const lower = divide(.equitable_distribution, 18, 100_000, 900_000, 0, true);
    const higher = divide(.equitable_distribution, 18, 900_000, 100_000, 0, false);
    try testing.expect(lower.share_bps > 5_000);
    try testing.expect(higher.share_bps < 5_000);
    try testing.expect(lower.share_bps <= 7_500);
    try testing.expect(higher.share_bps >= 2_500);

    // And a long marriage moves it further than a short one.
    const short = divide(.equitable_distribution, 2, 100_000, 900_000, 0, false);
    const long = divide(.equitable_distribution, 20, 100_000, 900_000, 0, false);
    try testing.expect(long.share_bps > short.share_bps);
}

test "spousal support needs a long marriage and a real gap" {
    const none = spousalSupport(1, 900_000, 100_000);
    try testing.expectEqual(@as(Cents, 0), none.monthly_cents);

    const equal = spousalSupport(20, 500_000, 500_000);
    try testing.expectEqual(@as(Cents, 0), equal.monthly_cents);

    const long = spousalSupport(22, 900_000, 100_000);
    try testing.expect(long.monthly_cents > 0);
    try testing.expect(long.months >= 240);

    const medium = spousalSupport(8, 900_000, 300_000);
    try testing.expect(medium.monthly_cents > 0);
    try testing.expect(medium.months < long.months);
}

test "child support rises with children and income and falls with nights" {
    const one = childSupport(1, 500_000, 300_000, .sole_other, 1);
    const three = childSupport(3, 500_000, 300_000, .sole_other, 1);
    try testing.expect(three > one);

    const poor = childSupport(2, 200_000, 300_000, .sole_other, 1);
    const rich = childSupport(2, 1_200_000, 300_000, .sole_other, 1);
    try testing.expect(rich > poor);

    const shared = childSupport(2, 500_000, 500_000, .joint_equal, 1);
    const sole = childSupport(2, 500_000, 500_000, .sole_other, 1);
    try testing.expect(shared < sole);
}

test "nobody is ordered to pay more than half, and an order exists at no income" {
    const enormous = childSupport(4, 300_000, 20_000_000, .sole_other, 0);
    try testing.expect(enormous <= 150_000);

    // At no income the order is a floor rather than nothing, which is exactly
    // how arrears begin for somebody who is out of work.
    const nothing = childSupport(2, 0, 400_000, .sole_other, 1);
    try testing.expect(nothing > 0);
    try testing.expectEqual(@as(Cents, 0), childSupport(0, 500_000, 500_000, .sole_other, 1));
}

test "a child costs more where everything costs more" {
    const urban = childSupport(2, 500_000, 500_000, .sole_other, 0);
    const rural = childSupport(2, 500_000, 500_000, .sole_other, 3);
    try testing.expect(urban > rural);
}

test "enforcement escalates, eases, and ends at the wage packet" {
    var step = Enforcement.none;
    var rungs: u32 = 0;
    while (step != .contempt and rungs < 10) : (rungs += 1) step = step.next();
    try testing.expectEqual(Enforcement.contempt, step);
    try testing.expectEqual(Enforcement.licence_suspended, Enforcement.contempt.eased());
    try testing.expectEqual(Enforcement.none, Enforcement.notice.eased());
}

test "an order is modifiable when the income behind it changes" {
    const ordered = childSupport(2, 600_000, 400_000, .sole_other, 1);
    // Still earning the same: nothing to modify.
    try testing.expect(!modificationWarranted(ordered, 600_000, 2, .sole_other, 1));
    // Out of work: the order no longer matches anything.
    try testing.expect(modificationWarranted(ordered, 40_000, 2, .sole_other, 1));
    try testing.expect(!modificationWarranted(0, 40_000, 2, .sole_other, 1));
}

test "most grounds are not weighed and two always are" {
    try testing.expect(!Grounds.irreconcilable.weighedByTheCourt());
    try testing.expect(!Grounds.money.weighedByTheCourt());
    try testing.expect(Grounds.abuse.weighedByTheCourt());
    try testing.expect(Grounds.abandonment.weighedByTheCourt());
}

test "a separation can end in reconciliation, and abuse never does" {
    const early: Marriage = .{ .stage = .separated, .grounds = .growing_apart };
    var reconciled: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (reconciles(early, fixed.fromBps(7000), 3, trial, 1)) reconciled += 1;
    }
    try testing.expect(reconciled > 50);

    const late: Marriage = .{ .stage = .judgment, .grounds = .growing_apart };
    try testing.expect(!reconciles(late, fixed.one, 3, 1, 1));

    const unsafe: Marriage = .{ .stage = .separated, .grounds = .abuse };
    try testing.expect(!reconciles(unsafe, fixed.one, 3, 1, 1));
}

test "the property rule follows the region" {
    try testing.expectEqual(PropertyRule.community_property, propertyRuleFor(2));
    try testing.expectEqual(PropertyRule.equitable_distribution, propertyRuleFor(1));
}
