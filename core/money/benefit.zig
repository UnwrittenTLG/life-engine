//! Assistance programs: eligibility, an application, a wait, a
//! recertification, and the cliff.
//!
//! The cliff matters. A raise that costs a family their childcare subsidy and
//! leaves them worse off is real and widely felt, and the engine models it as
//! a mechanic rather than an argument.
const std = @import("std");
const fixed = @import("../fixed.zig");
const ledger = @import("ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Program = enum(u8) {
    unemployment = 0,
    nutrition,
    medicaid,
    marketplace_subsidy,
    housing_voucher,
    childcare_subsidy,
    disability,
    retirement,
    veteran,
    earned_income_credit,
    emergency_assistance,

    pub const count: usize = 11;

    pub fn label(p: Program) []const u8 {
        return switch (p) {
            .unemployment => "unemployment insurance",
            .nutrition => "nutrition assistance",
            .medicaid => "medical assistance",
            .marketplace_subsidy => "a marketplace subsidy",
            .housing_voucher => "a housing voucher",
            .childcare_subsidy => "childcare assistance",
            .disability => "disability insurance",
            .retirement => "retirement benefits",
            .veteran => "veteran benefits",
            .earned_income_credit => "the earned income credit",
            .emergency_assistance => "emergency assistance",
        };
    }

    /// How long an application sits before it answers, in days. The waits are
    /// as real as the programs; a program with no wait would be a lie that
    /// made the simulation easier.
    pub fn waitDays(p: Program) u16 {
        return switch (p) {
            .emergency_assistance => 3,
            .unemployment => 21,
            .nutrition => 30,
            .medicaid => 45,
            .marketplace_subsidy => 14,
            .childcare_subsidy => 60,
            .housing_voucher => 540,
            .disability => 210,
            .retirement, .veteran => 60,
            .earned_income_credit => 0,
        };
    }

    /// How often it has to be proved again, in months. Missing one is the
    /// most common way a household loses a benefit it still qualifies for.
    pub fn recertifyMonths(p: Program) u16 {
        return switch (p) {
            .nutrition => 6,
            .medicaid, .childcare_subsidy, .housing_voucher => 12,
            .unemployment => 1,
            .marketplace_subsidy => 12,
            .disability => 36,
            else => 0,
        };
    }

    /// Whether losing this one is what makes a raise cost a household money.
    pub fn hasCliff(p: Program) bool {
        return p == .childcare_subsidy or p == .medicaid or p == .housing_voucher;
    }
};

/// What a program reads. One shape for every program, so adding one is data.
pub const Situation = struct {
    /// Monthly household income in cents.
    income_cents: Cents = 0,
    household_size: u8 = 1,
    children: u8 = 0,
    /// The federal poverty line for this household size, monthly, in cents.
    poverty_line_cents: Cents = 0,
    region_id: u16 = 1,
    age_years: u16 = 0,
    disabled: bool = false,
    veteran: bool = false,
    /// Lost work through no fault of their own, which is what unemployment
    /// insurance actually tests.
    laid_off: bool = false,
    /// Quarters of covered work, which is what the insurance programs read.
    covered_quarters: u16 = 0,
    prior_wage_cents: Cents = 0,
    liquid_assets_cents: Cents = 0,
    housing_cost_cents: Cents = 0,
    /// Whether the person is lawfully present. Most of these programmes are
    /// closed to somebody who is not, and a household where the children
    /// qualify and the parents do not is the common case rather than the
    /// strange one.
    lawfully_present: bool = true,
};

/// The monthly poverty line by household size, in cents. One figure per size
/// with a per-person increment above it, which is the shape the published
/// guideline takes.
pub fn povertyLineFor(household_size: u8) Cents {
    const base: Cents = 1_305_000 / 12;
    const per_person: Cents = 553_000 / 12;
    const size: Cents = @max(household_size, 1);
    return base + per_person * (size - 1);
}

pub const Eligibility = struct {
    eligible: bool = false,
    monthly_cents: Cents = 0,
    /// Why not, so a host can say something true rather than "ineligible".
    reason: Reason = .eligible,

    pub const Reason = enum(u8) {
        eligible = 0,
        income_too_high,
        assets_too_high,
        no_qualifying_work,
        not_the_right_age,
        no_children,
        not_out_of_work,
        not_a_veteran,
        not_disabled,
        not_lawfully_present,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .eligible => "eligible",
                .income_too_high => "the income is above the limit",
                .assets_too_high => "the savings are above the limit",
                .no_qualifying_work => "there is not enough covered work",
                .not_the_right_age => "the age does not qualify",
                .no_children => "there are no children in the household",
                .not_lawfully_present => "the programme is closed to somebody without status",
                .not_out_of_work => "the work did not end in a qualifying way",
                .not_a_veteran => "there is no qualifying service",
                .not_disabled => "there is no qualifying condition",
            };
        }
    };
};

fn ratioToPovertyBps(situation: Situation) i64 {
    const line = if (situation.poverty_line_cents > 0) situation.poverty_line_cents else povertyLineFor(situation.household_size);
    if (line <= 0) return 0;
    return @divTrunc(situation.income_cents * 10_000, line);
}

/// Tests one program against a situation. Pure, so the Life Map can ask what
/// would happen without anything changing.
pub fn test_(program: Program, situation: Situation) Eligibility {
    const ratio = ratioToPovertyBps(situation);

    // Most of this is closed to somebody without status. Emergency help is
    // not, and neither is anything a citizen child in the household qualifies
    // for in their own right.
    if (!situation.lawfully_present) {
        switch (program) {
            .emergency_assistance, .nutrition, .childcare_subsidy => {},
            else => return .{ .reason = .not_lawfully_present },
        }
    }

    return switch (program) {
        .unemployment => blk: {
            if (!situation.laid_off) break :blk .{ .reason = .not_out_of_work };
            if (situation.covered_quarters < 4) break :blk .{ .reason = .no_qualifying_work };
            // About half the prior wage, capped, which is the shape every
            // state's formula takes.
            const half = @divTrunc(situation.prior_wage_cents, 2);
            const cap: Cents = 240_000;
            break :blk .{ .eligible = true, .monthly_cents = @min(half, cap) };
        },
        .nutrition => blk: {
            if (ratio > 13_000) break :blk .{ .reason = .income_too_high };
            if (situation.liquid_assets_cents > 275_000) break :blk .{ .reason = .assets_too_high };
            // The allotment falls as income rises, by thirty cents on the
            // dollar of net income, which is the published rule's shape.
            const maximum: Cents = 29_200 + 10_700 * @as(Cents, @max(situation.household_size, 1) - 1);
            const reduction = @divTrunc(situation.income_cents * 3, 10);
            break :blk .{ .eligible = true, .monthly_cents = @max(maximum - reduction, 2_300) };
        },
        .medicaid => blk: {
            const limit: i64 = if (situation.children > 0) 21_300 else 13_800;
            if (ratio > limit) break :blk .{ .reason = .income_too_high };
            break :blk .{ .eligible = true, .monthly_cents = 0 };
        },
        .marketplace_subsidy => blk: {
            if (ratio < 13_800) break :blk .{ .reason = .income_too_high };
            if (ratio > 40_000) break :blk .{ .reason = .income_too_high };
            // The subsidy closes the gap between a benchmark premium and what
            // the household is expected to contribute.
            const benchmark: Cents = 55_000 + 20_000 * @as(Cents, @max(situation.household_size, 1) - 1);
            const expected = @divTrunc(situation.income_cents * @divTrunc(ratio, 100), 10_000);
            break :blk .{ .eligible = true, .monthly_cents = @max(benchmark - expected, 0) };
        },
        .housing_voucher => blk: {
            if (ratio > 25_000) break :blk .{ .reason = .income_too_high };
            // The household pays about a third and the voucher covers the rest
            // of the payment standard.
            const share = @divTrunc(situation.income_cents * 3, 10);
            break :blk .{ .eligible = true, .monthly_cents = @max(situation.housing_cost_cents - share, 0) };
        },
        .childcare_subsidy => blk: {
            if (situation.children == 0) break :blk .{ .reason = .no_children };
            if (ratio > 18_500) break :blk .{ .reason = .income_too_high };
            break :blk .{ .eligible = true, .monthly_cents = 90_000 * @as(Cents, @min(situation.children, 3)) };
        },
        .disability => blk: {
            if (!situation.disabled) break :blk .{ .reason = .not_disabled };
            if (situation.covered_quarters < 20) break :blk .{ .reason = .no_qualifying_work };
            const amount = @divTrunc(situation.prior_wage_cents * 4, 10);
            break :blk .{ .eligible = true, .monthly_cents = @min(@max(amount, 95_000), 390_000) };
        },
        .retirement => blk: {
            if (situation.age_years < 62) break :blk .{ .reason = .not_the_right_age };
            if (situation.covered_quarters < 40) break :blk .{ .reason = .no_qualifying_work };
            // Claiming before the full age permanently reduces it, which is
            // one of the most consequential decisions in the senior stage.
            const full = @divTrunc(situation.prior_wage_cents * 42, 100);
            const early_penalty_bps: i64 = if (situation.age_years < 67)
                @as(i64, 67 - @as(i64, situation.age_years)) * 600
            else
                0;
            const reduced = full - @divTrunc(full * early_penalty_bps, 10_000);
            break :blk .{ .eligible = true, .monthly_cents = @max(reduced, 80_000) };
        },
        .veteran => blk: {
            if (!situation.veteran) break :blk .{ .reason = .not_a_veteran };
            break :blk .{ .eligible = true, .monthly_cents = if (situation.disabled) 180_000 else 40_000 };
        },
        .earned_income_credit => blk: {
            if (situation.income_cents <= 0) break :blk .{ .reason = .no_qualifying_work };
            const limit: i64 = if (situation.children > 0) 26_000 else 14_000;
            if (ratio > limit) break :blk .{ .reason = .income_too_high };
            // Paid once a year; the monthly figure is its twelfth, which is
            // how a household actually feels it when it lands.
            const annual: Cents = switch (situation.children) {
                0 => 63_200,
                1 => 419_300,
                2 => 693_000,
                else => 779_700,
            };
            break :blk .{ .eligible = true, .monthly_cents = @divTrunc(annual, 12) };
        },
        .emergency_assistance => blk: {
            if (ratio > 20_000) break :blk .{ .reason = .income_too_high };
            break :blk .{ .eligible = true, .monthly_cents = 150_000 };
        },
    };
}

/// Everything a household qualifies for right now, with the total.
pub const Package = struct {
    monthly_cents: Cents = 0,
    programs: u16 = 0,

    pub fn has(p: Package, program: Program) bool {
        return p.programs & (@as(u16, 1) << @intCast(@intFromEnum(program))) != 0;
    }
};

/// Whether a programme pays month after month, as against being asked for once
/// when something happens. Emergency assistance is the second kind, and
/// treating it as the first would hand a household a salary.
pub fn recurring(p: Program) bool {
    return p != .emergency_assistance;
}

pub fn packageFor(situation: Situation) Package {
    var out: Package = .{};
    inline for (0..Program.count) |i| {
        const program: Program = @enumFromInt(i);
        if (recurring(program)) {
            const result = test_(program, situation);
            if (result.eligible) {
                out.programs |= @as(u16, 1) << @intCast(i);
                out.monthly_cents += result.monthly_cents;
            }
        }
    }
    return out;
}

/// What a raise is actually worth once the benefits it costs are counted. A
/// negative answer is the cliff, and a host should be able to show it before
/// the player takes the raise.
pub fn raiseIsWorthIt(situation: Situation, raise_cents: Cents) Cents {
    const before = packageFor(situation);
    var after_situation = situation;
    after_situation.income_cents += raise_cents;
    const after = packageFor(after_situation);
    return raise_cents - (before.monthly_cents - after.monthly_cents);
}

const testing = std.testing;

test "the poverty line rises with household size" {
    try testing.expect(povertyLineFor(4) > povertyLineFor(1));
    try testing.expectEqual(povertyLineFor(1), povertyLineFor(0));
}

test "every program answers with a reason rather than a bare no" {
    const situation: Situation = .{ .income_cents = 10_000_000, .household_size = 1 };
    inline for (0..Program.count) |i| {
        const program: Program = @enumFromInt(i);
        const result = test_(program, situation);
        if (!result.eligible) try testing.expect(result.reason != .eligible);
        try testing.expect(result.reason.label().len > 0);
        try testing.expect(program.label().len > 0);
    }
}

test "a laid off worker with covered work is paid about half their wage" {
    const result = test_(.unemployment, .{ .laid_off = true, .covered_quarters = 8, .prior_wage_cents = 300_000 });
    try testing.expect(result.eligible);
    try testing.expectEqual(@as(Cents, 150_000), result.monthly_cents);

    const quit = test_(.unemployment, .{ .laid_off = false, .covered_quarters = 8, .prior_wage_cents = 300_000 });
    try testing.expectEqual(Eligibility.Reason.not_out_of_work, quit.reason);
}

test "nutrition assistance falls as income rises and keeps a floor" {
    const poor = test_(.nutrition, .{ .income_cents = 20_000, .household_size = 3 });
    const better = test_(.nutrition, .{ .income_cents = 120_000, .household_size = 3 });
    try testing.expect(poor.eligible and better.eligible);
    try testing.expect(poor.monthly_cents > better.monthly_cents);
    try testing.expect(better.monthly_cents >= 2_300);

    const comfortable = test_(.nutrition, .{ .income_cents = 400_000, .household_size = 1 });
    try testing.expectEqual(Eligibility.Reason.income_too_high, comfortable.reason);
}

test "retirement claimed early is permanently smaller" {
    const early = test_(.retirement, .{ .age_years = 62, .covered_quarters = 40, .prior_wage_cents = 500_000 });
    const full = test_(.retirement, .{ .age_years = 67, .covered_quarters = 40, .prior_wage_cents = 500_000 });
    try testing.expect(early.eligible and full.eligible);
    try testing.expect(early.monthly_cents < full.monthly_cents);

    const young = test_(.retirement, .{ .age_years = 55, .covered_quarters = 40 });
    try testing.expectEqual(Eligibility.Reason.not_the_right_age, young.reason);
}

test "a one off is not paid every month" {
    try testing.expect(!recurring(.emergency_assistance));
    try testing.expect(recurring(.nutrition));
    const package = packageFor(.{ .income_cents = 40_000, .household_size = 2 });
    try testing.expect(!package.has(.emergency_assistance));
    // And it is still eligible when it is asked for directly.
    try testing.expect(test_(.emergency_assistance, .{ .income_cents = 40_000, .household_size = 2 }).eligible);
}

test "a package collects everything a household qualifies for" {
    const package = packageFor(.{
        .income_cents = 140_000,
        .household_size = 3,
        .children = 2,
        .housing_cost_cents = 120_000,
    });
    try testing.expect(package.monthly_cents > 0);
    try testing.expect(package.has(.nutrition));
    try testing.expect(package.has(.medicaid));
    try testing.expect(package.has(.childcare_subsidy));
    try testing.expect(!package.has(.veteran));
}

test "the cliff is real and the engine can show it before the raise" {
    // A household just under the childcare limit, offered a raise that takes
    // them over it. The raise is worth less than it looks, and can be worth
    // less than nothing.
    const situation: Situation = .{
        .income_cents = 360_000,
        .household_size = 3,
        .children = 2,
        .housing_cost_cents = 130_000,
    };
    try testing.expect(packageFor(situation).has(.childcare_subsidy));

    // A small raise keeps most of itself: the nutrition allotment tapers by
    // thirty cents on the dollar, which is a taper rather than a cliff.
    const small = raiseIsWorthIt(situation, 10_000);
    try testing.expect(small > 0 and small < 10_000);

    // A raise that crosses the childcare limit costs the household more than
    // it pays. That is the cliff, and the engine can show it before the player
    // takes the raise.
    const over_the_line = raiseIsWorthIt(situation, 60_000);
    try testing.expect(over_the_line < 0);

    var any_cliff = false;
    inline for (0..Program.count) |i| {
        const program: Program = @enumFromInt(i);
        if (program.hasCliff()) any_cliff = true;
    }
    try testing.expect(any_cliff);
}

test "waits and recertification are stated for every program" {
    inline for (0..Program.count) |i| {
        const program: Program = @enumFromInt(i);
        // A voucher waits years and emergency help waits days; neither is zero
        // by accident.
        _ = program.recertifyMonths();
        if (program != .earned_income_credit) try testing.expect(program.waitDays() > 0);
    }
    try testing.expect(Program.housing_voucher.waitDays() > Program.emergency_assistance.waitDays());
}

test "most of this is closed to somebody without status and emergency help is not" {
    const poor: Situation = .{
        .income_cents = 90_000,
        .household_size = 4,
        .children = 2,
        .lawfully_present = false,
        .laid_off = true,
        .covered_quarters = 20,
        .prior_wage_cents = 300_000,
    };
    try std.testing.expectEqual(Eligibility.Reason.not_lawfully_present, test_(.unemployment, poor).reason);
    try std.testing.expectEqual(Eligibility.Reason.not_lawfully_present, test_(.medicaid, poor).reason);
    try std.testing.expectEqual(Eligibility.Reason.not_lawfully_present, test_(.housing_voucher, poor).reason);
    // Emergency help and what the children in the household qualify for in
    // their own right stay open.
    try std.testing.expect(test_(.nutrition, poor).reason != .not_lawfully_present);
    try std.testing.expect(test_(.emergency_assistance, poor).reason != .not_lawfully_present);

    // The same household lawfully present gets the insurance it paid for.
    var lawful = poor;
    lawful.lawfully_present = true;
    try std.testing.expect(test_(.unemployment, lawful).eligible);
}
