//! Withholding through the year, then a filing that produces a refund or a
//! bill. Table driven per jurisdiction, integers throughout.
//!
//! The brackets below are the 2026 federal figures for the filing statuses the
//! engine models, the FICA rates and wage base, and a per-state rule of the
//! shape each state actually uses. They stand in for a sourced table per year
//! that the content loader supplies; the vintage travels with that bundle.
const std = @import("std");
const fixed = @import("../fixed.zig");
const ledger = @import("ledger.zig");
const Cents = ledger.Cents;

pub const Status = enum(u8) {
    single = 0,
    married_joint,
    head_of_household,

    pub fn label(s: Status) []const u8 {
        return switch (s) {
            .single => "single",
            .married_joint => "married filing jointly",
            .head_of_household => "head of household",
        };
    }
};

const Bracket = struct {
    /// Taxable income above this point, in whole cents.
    from_cents: Cents,
    /// Marginal rate in basis points.
    rate_bps: i64,
};

const single_brackets = [_]Bracket{
    .{ .from_cents = 0, .rate_bps = 1000 },
    .{ .from_cents = 1_192_500, .rate_bps = 1200 },
    .{ .from_cents = 4_847_500, .rate_bps = 2200 },
    .{ .from_cents = 10_335_000, .rate_bps = 2400 },
    .{ .from_cents = 19_730_000, .rate_bps = 3200 },
    .{ .from_cents = 25_052_500, .rate_bps = 3500 },
    .{ .from_cents = 62_635_000, .rate_bps = 3700 },
};

const joint_brackets = [_]Bracket{
    .{ .from_cents = 0, .rate_bps = 1000 },
    .{ .from_cents = 2_385_000, .rate_bps = 1200 },
    .{ .from_cents = 9_695_000, .rate_bps = 2200 },
    .{ .from_cents = 20_670_000, .rate_bps = 2400 },
    .{ .from_cents = 39_460_000, .rate_bps = 3200 },
    .{ .from_cents = 50_105_000, .rate_bps = 3500 },
    .{ .from_cents = 75_160_000, .rate_bps = 3700 },
};

const head_brackets = [_]Bracket{
    .{ .from_cents = 0, .rate_bps = 1000 },
    .{ .from_cents = 1_700_000, .rate_bps = 1200 },
    .{ .from_cents = 6_485_000, .rate_bps = 2200 },
    .{ .from_cents = 10_335_000, .rate_bps = 2400 },
    .{ .from_cents = 19_730_000, .rate_bps = 3200 },
    .{ .from_cents = 25_050_000, .rate_bps = 3500 },
    .{ .from_cents = 62_635_000, .rate_bps = 3700 },
};

fn bracketsFor(status: Status) []const Bracket {
    return switch (status) {
        .single => &single_brackets,
        .married_joint => &joint_brackets,
        .head_of_household => &head_brackets,
    };
}

pub fn standardDeduction(status: Status) Cents {
    return switch (status) {
        .single => 1_600_000,
        .married_joint => 3_200_000,
        .head_of_household => 2_400_000,
    };
}

/// Per child, phased out above a threshold the engine applies as a cliff edge
/// rather than a taper, which is accurate enough at this resolution and
/// recorded here rather than hidden.
pub const child_credit_cents: Cents = 200_000;
pub const child_credit_phase_out_cents: Cents = 20_000_000;

/// The social insurance rates, employee half. The wage base is the figure that
/// stops the first rate and not the second.
pub const social_security_bps: i64 = 620;
pub const medicare_bps: i64 = 145;
pub const social_security_wage_base_cents: Cents = 18_420_000;

/// How a state taxes income. Every real shape is one of these three.
pub const StateRule = union(enum) {
    none,
    flat: i64,
    graduated: struct { rate_bps: i64, deduction_cents: Cents },
};

/// Per region rather than per state, because a region is what the simulation
/// understands. The content loader replaces this with the real table.
pub fn stateRuleFor(region_id: u16) StateRule {
    return switch (region_id) {
        0 => .{ .graduated = .{ .rate_bps = 600, .deduction_cents = 800_000 } },
        1 => .{ .graduated = .{ .rate_bps = 475, .deduction_cents = 1_200_000 } },
        2 => .{ .flat = 410 },
        3 => .none,
        else => .{ .flat = 400 },
    };
}

pub fn salesTaxBps(region_id: u16) i64 {
    return switch (region_id) {
        0 => 875,
        1 => 700,
        2 => 625,
        3 => 450,
        else => 600,
    };
}

pub fn propertyTaxBps(region_id: u16) i64 {
    return switch (region_id) {
        0 => 110,
        1 => 135,
        2 => 150,
        3 => 95,
        else => 120,
    };
}

fn applyBrackets(brackets: []const Bracket, taxable: Cents) Cents {
    if (taxable <= 0) return 0;
    var owed: Cents = 0;
    var i: usize = 0;
    while (i < brackets.len) : (i += 1) {
        const from = brackets[i].from_cents;
        if (taxable <= from) break;
        const to = if (i + 1 < brackets.len) @min(taxable, brackets[i + 1].from_cents) else taxable;
        const span = to - from;
        if (span <= 0) continue;
        owed += @divTrunc(span * brackets[i].rate_bps, 10_000);
    }
    return owed;
}

pub const Filing = struct {
    status: Status = .single,
    region_id: u16 = 1,
    gross_cents: Cents = 0,
    /// Wages subject to the social insurance rates, which excludes benefits.
    wage_cents: Cents = 0,
    dependents: u8 = 0,
    withheld_cents: Cents = 0,
};

pub const Outcome = struct {
    federal_cents: Cents = 0,
    social_security_cents: Cents = 0,
    medicare_cents: Cents = 0,
    state_cents: Cents = 0,
    credits_cents: Cents = 0,
    total_cents: Cents = 0,
    /// Positive is a refund, negative is a bill. The once a year windfall is a
    /// real feature of American household finance and the engine models it.
    refund_cents: Cents = 0,
    effective_rate_bps: i64 = 0,
};

pub fn compute(filing: Filing) Outcome {
    var out: Outcome = .{};

    const taxable = @max(filing.gross_cents - standardDeduction(filing.status), 0);
    out.federal_cents = applyBrackets(bracketsFor(filing.status), taxable);

    if (filing.dependents > 0 and filing.gross_cents < child_credit_phase_out_cents) {
        out.credits_cents = child_credit_cents * @as(Cents, filing.dependents);
        out.federal_cents = @max(out.federal_cents - out.credits_cents, 0);
    }

    const ss_wages = @min(filing.wage_cents, social_security_wage_base_cents);
    out.social_security_cents = @divTrunc(ss_wages * social_security_bps, 10_000);
    out.medicare_cents = @divTrunc(filing.wage_cents * medicare_bps, 10_000);

    out.state_cents = switch (stateRuleFor(filing.region_id)) {
        .none => 0,
        .flat => |rate| @divTrunc(@max(filing.gross_cents, 0) * rate, 10_000),
        .graduated => |g| @divTrunc(@max(filing.gross_cents - g.deduction_cents, 0) * g.rate_bps, 10_000),
    };

    out.total_cents = out.federal_cents + out.social_security_cents + out.medicare_cents + out.state_cents;
    out.refund_cents = filing.withheld_cents - out.total_cents;
    if (filing.gross_cents > 0) {
        out.effective_rate_bps = @divTrunc(out.total_cents * 10_000, filing.gross_cents);
    }
    return out;
}

/// What an employer holds back from one paycheque. Deliberately a little high,
/// the way real withholding tables are, which is why a refund is the common
/// outcome.
pub fn withholdingFor(gross_period_cents: Cents, periods_per_year: u32, filing: Filing) Cents {
    if (gross_period_cents <= 0 or periods_per_year == 0) return 0;
    var annualised = filing;
    annualised.gross_cents = gross_period_cents * @as(Cents, periods_per_year);
    annualised.wage_cents = annualised.gross_cents;
    annualised.withheld_cents = 0;
    const annual = compute(annualised);
    const per_period = @divTrunc(annual.total_cents, @as(Cents, periods_per_year));
    return @divTrunc(per_period * 10_400, 10_000);
}

/// Self employment pays both halves of the social insurance rates, which is
/// the single most surprising number to anybody who starts a business.
pub fn selfEmploymentTax(net_cents: Cents) Cents {
    if (net_cents <= 0) return 0;
    const base = @divTrunc(net_cents * 9235, 10_000);
    const ss = @divTrunc(@min(base, social_security_wage_base_cents) * social_security_bps * 2, 10_000);
    const medicare = @divTrunc(base * medicare_bps * 2, 10_000);
    return ss + medicare;
}

const testing = std.testing;

test "tax rises with income and never exceeds it" {
    var last: Cents = -1;
    var income: Cents = 0;
    while (income < 100_000_000) : (income += 2_500_000) {
        const out = compute(.{ .gross_cents = income, .wage_cents = income });
        try testing.expect(out.total_cents >= last);
        try testing.expect(out.total_cents < income or income == 0);
        last = out.total_cents;
    }
}

test "a low income owes little and a high income owes a lot" {
    const low = compute(.{ .gross_cents = 2_400_000, .wage_cents = 2_400_000, .region_id = 1 });
    const high = compute(.{ .gross_cents = 40_000_000, .wage_cents = 40_000_000, .region_id = 1 });
    try testing.expect(low.effective_rate_bps < 1500);
    try testing.expect(high.effective_rate_bps > 2000);
    try testing.expect(high.effective_rate_bps < 4000);
}

test "filing jointly is not worse than filing single at the same income" {
    const income: Cents = 9_000_000;
    const single = compute(.{ .status = .single, .gross_cents = income, .wage_cents = income });
    const joint = compute(.{ .status = .married_joint, .gross_cents = income, .wage_cents = income });
    try testing.expect(joint.federal_cents <= single.federal_cents);
}

test "children reduce what is owed, up to the phase out" {
    const without = compute(.{ .gross_cents = 6_000_000, .wage_cents = 6_000_000, .dependents = 0 });
    const with_two = compute(.{ .gross_cents = 6_000_000, .wage_cents = 6_000_000, .dependents = 2 });
    try testing.expect(with_two.federal_cents < without.federal_cents);
    try testing.expectEqual(@as(Cents, 400_000), with_two.credits_cents);

    const wealthy = compute(.{ .gross_cents = 30_000_000, .wage_cents = 30_000_000, .dependents = 2 });
    try testing.expectEqual(@as(Cents, 0), wealthy.credits_cents);
}

test "the social security wage base stops one rate and not the other" {
    const at_base = compute(.{ .gross_cents = social_security_wage_base_cents, .wage_cents = social_security_wage_base_cents });
    const above = compute(.{ .gross_cents = social_security_wage_base_cents * 2, .wage_cents = social_security_wage_base_cents * 2 });
    try testing.expectEqual(at_base.social_security_cents, above.social_security_cents);
    try testing.expect(above.medicare_cents > at_base.medicare_cents);
}

test "a state with no income tax charges none" {
    const taxed = compute(.{ .gross_cents = 6_000_000, .wage_cents = 6_000_000, .region_id = 0 });
    const untaxed = compute(.{ .gross_cents = 6_000_000, .wage_cents = 6_000_000, .region_id = 3 });
    try testing.expect(taxed.state_cents > 0);
    try testing.expectEqual(@as(Cents, 0), untaxed.state_cents);
    try testing.expect(untaxed.total_cents < taxed.total_cents);
}

test "withholding through the year lands near the bill and tends to overshoot" {
    const monthly: Cents = 400_000;
    const held = withholdingFor(monthly, 12, .{ .status = .single, .region_id = 1 });
    const annual = compute(.{
        .status = .single,
        .region_id = 1,
        .gross_cents = monthly * 12,
        .wage_cents = monthly * 12,
        .withheld_cents = held * 12,
    });
    try testing.expect(annual.refund_cents >= 0);
    try testing.expect(annual.refund_cents < @divTrunc(annual.total_cents, 5));
}

test "self employment pays both halves" {
    const net: Cents = 6_000_000;
    const employed = compute(.{ .gross_cents = net, .wage_cents = net });
    const both_halves = selfEmploymentTax(net);
    try testing.expect(both_halves > employed.social_security_cents + employed.medicare_cents);
    try testing.expectEqual(@as(Cents, 0), selfEmploymentTax(-100));
}

test "zero income owes nothing anywhere" {
    const out = compute(.{ .gross_cents = 0, .wage_cents = 0, .region_id = 0 });
    try testing.expectEqual(@as(Cents, 0), out.total_cents);
    try testing.expectEqual(@as(i64, 0), out.effective_rate_bps);
    try testing.expectEqual(@as(Cents, 0), withholdingFor(0, 12, .{}));
}
