//! A credit score with the real inputs, the loan pricing that reads it, and
//! the delinquency ladder that every stage of has a route back.
//!
//! A thin file at nineteen is a real obstacle, and the routes through it are
//! modelled rather than waved away: a secured card, a cosigner, a credit union,
//! or time.
const std = @import("std");
const fixed = @import("../fixed.zig");
const ledger = @import("ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const min_score: u16 = 300;
pub const max_score: u16 = 850;

/// Where a stage of delinquency sits. Each one is reversible and the route back
/// is modelled; none of them is a terminal state.
pub const Delinquency = enum(u8) {
    current = 0,
    late_30,
    late_60,
    late_90,
    collections,
    judgment,
    garnishment,

    pub fn label(d: Delinquency) []const u8 {
        return switch (d) {
            .current => "current",
            .late_30 => "thirty days late",
            .late_60 => "sixty days late",
            .late_90 => "ninety days late",
            .collections => "in collections",
            .judgment => "a judgment entered",
            .garnishment => "wages garnished",
        };
    }

    pub fn next(d: Delinquency) Delinquency {
        return switch (d) {
            .current => .late_30,
            .late_30 => .late_60,
            .late_60 => .late_90,
            .late_90 => .collections,
            .collections => .judgment,
            .judgment => .garnishment,
            .garnishment => .garnishment,
        };
    }

    /// Recovery is one step at a time rather than a jump to clean, which is
    /// how it actually works.
    pub fn recover(d: Delinquency) Delinquency {
        return switch (d) {
            .current, .late_30 => .current,
            .late_60 => .late_30,
            .late_90 => .late_60,
            .collections => .late_90,
            .judgment => .collections,
            .garnishment => .judgment,
        };
    }

    pub fn scorePenalty(d: Delinquency) i32 {
        return switch (d) {
            .current => 0,
            .late_30 => 45,
            .late_60 => 80,
            .late_90 => 120,
            .collections => 160,
            .judgment => 190,
            .garnishment => 210,
        };
    }
};

/// Everything the score reads. Held per person by the world rather than
/// recomputed from the ledger, because payment history is a history.
pub const File = struct {
    /// Months of credit history. Under a year is a thin file, which is the
    /// nineteen year old's actual problem.
    history_months: u16 = 0,
    on_time_payments: u16 = 0,
    missed_payments: u16 = 0,
    /// Hard inquiries in the last two years.
    inquiries: u8 = 0,
    /// How many kinds of credit are in use, which the mix term reads.
    account_kinds: u8 = 0,
    delinquency: Delinquency = .current,
    /// A discharged bankruptcy, with the year it falls off.
    bankruptcy_until_year: i32 = 0,
    secured_card: bool = false,

    pub fn thin(f: File) bool {
        return f.history_months < 12 or (f.on_time_payments + f.missed_payments) < 6;
    }
};

/// The score. Payment history and utilisation dominate, exactly as published
/// methodologies say, and a thin file sits low rather than nowhere.
pub fn score(file: File, revolving_balance_cents: Cents, revolving_limit_cents: Cents, year: i32) u16 {
    var points: i32 = 300;

    // Payment history, the largest term.
    const payments = @as(i32, file.on_time_payments) + @as(i32, file.missed_payments);
    if (payments == 0) {
        points += 60;
    } else {
        const ratio = @divTrunc(@as(i32, file.on_time_payments) * 100, payments);
        points += @divTrunc(ratio * 190, 100);
    }

    // Utilisation, the second largest. Low is good; none at all is not as good
    // as a little, which surprises people and is real.
    if (revolving_limit_cents > 0) {
        const utilisation = @divTrunc(revolving_balance_cents * 100, revolving_limit_cents);
        const term: i32 = if (utilisation <= 1) 90 else if (utilisation <= 10) 130 else if (utilisation <= 30) 110 else if (utilisation <= 50) 70 else if (utilisation <= 75) 40 else if (utilisation <= 90) 20 else 0;
        points += term;
    } else {
        points += 35;
    }

    // Length of history, capped at ten years.
    points += @min(@divTrunc(@as(i32, file.history_months) * 90, 120), 90);

    // Mix and new credit.
    points += @min(@as(i32, file.account_kinds) * 15, 45);
    points -= @min(@as(i32, file.inquiries) * 8, 40);

    points -= Delinquency.scorePenalty(file.delinquency);
    if (file.bankruptcy_until_year > year) points -= 130;

    return @intCast(std.math.clamp(points, @as(i32, min_score), @as(i32, max_score)));
}

pub const Band = enum(u8) {
    poor = 0,
    fair,
    good,
    very_good,
    exceptional,

    pub fn label(b: Band) []const u8 {
        return switch (b) {
            .poor => "poor",
            .fair => "fair",
            .good => "good",
            .very_good => "very good",
            .exceptional => "exceptional",
        };
    }
};

pub fn bandOf(value: u16) Band {
    return if (value < 580) .poor else if (value < 670) .fair else if (value < 740) .good else if (value < 800) .very_good else .exceptional;
}

pub const LoanKind = enum(u8) {
    credit_card = 0,
    auto,
    mortgage,
    student,
    personal,
    secured_card,
    payday,

    pub fn label(k: LoanKind) []const u8 {
        return switch (k) {
            .credit_card => "credit card",
            .auto => "auto loan",
            .mortgage => "mortgage",
            .student => "student loan",
            .personal => "personal loan",
            .secured_card => "secured card",
            .payday => "payday loan",
        };
    }

    /// The best rate this product offers anybody, in basis points per year.
    fn floorBps(k: LoanKind) i64 {
        return switch (k) {
            .credit_card => 1699,
            .auto => 499,
            .mortgage => 589,
            .student => 532,
            .personal => 899,
            .secured_card => 2199,
            // Priced as it really is, which is the point of modelling it.
            .payday => 39000,
        };
    }

    /// How much worse a poor score makes it.
    fn spreadBps(k: LoanKind) i64 {
        return switch (k) {
            .credit_card => 1300,
            .auto => 1400,
            .mortgage => 350,
            .student => 0,
            .personal => 2000,
            .secured_card => 500,
            .payday => 0,
        };
    }

    /// The lowest score this product will approve at all.
    fn minimumScore(k: LoanKind) u16 {
        return switch (k) {
            .credit_card => 640,
            .auto => 580,
            .mortgage => 620,
            // Federal student lending does not read a score, which is why it
            // is the one door open to a nineteen year old with no file.
            .student => min_score,
            .personal => 660,
            .secured_card => min_score,
            .payday => min_score,
        };
    }
};

pub const Offer = struct {
    approved: bool = false,
    rate_bps: i64 = 0,
    limit_cents: Cents = 0,
    /// Why it was refused, so a host can tell the player something true.
    reason: Reason = .approved,

    pub const Reason = enum(u8) {
        approved = 0,
        score_too_low,
        income_too_low,
        burden_too_high,
        thin_file,
        in_delinquency,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .approved => "approved",
                .score_too_low => "the score is below what this product approves",
                .income_too_low => "the income does not cover it",
                .burden_too_high => "the payments would take too much of the income",
                .thin_file => "there is not enough history to price it",
                .in_delinquency => "an account is already behind",
            };
        }
    };
};

pub const Application = struct {
    kind: LoanKind,
    amount_cents: Cents,
    monthly_income_cents: Cents,
    existing_monthly_debt_cents: Cents = 0,
    /// A relationship can carry a thin file over the line, which is how the
    /// social system pays off economically.
    cosigner_score: u16 = 0,
    down_payment_cents: Cents = 0,
};

/// Prices an application. Refusal is normal and carries its reason.
pub fn price(file: File, value: u16, application: Application) Offer {
    const effective = @max(value, application.cosigner_score);

    if (application.kind != .secured_card and application.kind != .payday and application.kind != .student) {
        if (file.delinquency == .collections or file.delinquency == .judgment or file.delinquency == .garnishment) {
            return .{ .reason = .in_delinquency };
        }
    }
    if (effective < application.kind.minimumScore()) {
        return .{ .reason = .score_too_low };
    }
    if (file.thin() and application.cosigner_score == 0 and application.kind == .mortgage) {
        return .{ .reason = .thin_file };
    }

    // The payment the amount implies, and whether the income carries it with
    // everything else already owed.
    const term_months: Cents = switch (application.kind) {
        .mortgage => 360,
        .auto => 72,
        .student => 120,
        .personal => 60,
        .credit_card, .secured_card => 24,
        .payday => 1,
    };
    const principal = @max(application.amount_cents - application.down_payment_cents, 0);
    const payment = @divTrunc(principal, term_months);
    const total_debt_payment = payment + application.existing_monthly_debt_cents;

    if (application.monthly_income_cents <= 0) return .{ .reason = .income_too_low };
    const burden_bps = @divTrunc(total_debt_payment * 10_000, application.monthly_income_cents);
    const burden_limit: i64 = switch (application.kind) {
        .mortgage => 4300,
        .auto => 5000,
        else => 5500,
    };
    if (burden_bps > burden_limit) return .{ .reason = .burden_too_high };

    // The rate: the product's floor plus the spread the score has not earned off.
    const headroom: i64 = @intCast(max_score - min_score);
    const earned: i64 = @intCast(effective - min_score);
    const unearned = headroom - earned;
    const rate = application.kind.floorBps() + @divTrunc(application.kind.spreadBps() * unearned, headroom);

    const limit: Cents = switch (application.kind) {
        .credit_card => @min(application.monthly_income_cents * 2, 2_000_000),
        .secured_card => @min(application.down_payment_cents, 100_000),
        else => application.amount_cents,
    };

    return .{ .approved = true, .rate_bps = rate, .limit_cents = limit, .reason = .approved };
}

/// One month of interest on a balance, which is what accrues when a payment is
/// not made.
pub fn monthlyInterest(balance_cents: Cents, rate_bps: i64) Cents {
    if (balance_cents <= 0 or rate_bps <= 0) return 0;
    return @divTrunc(balance_cents * rate_bps, 10_000 * 12);
}

/// What a fixed payment loan costs each month.
pub fn amortisedPayment(principal_cents: Cents, rate_bps: i64, months: u32) Cents {
    if (principal_cents <= 0 or months == 0) return 0;
    if (rate_bps <= 0) return @divTrunc(principal_cents, @as(Cents, months));

    // Integer amortisation: iterate the standard factor rather than taking a
    // power, which keeps the whole money path free of floating point.
    const monthly_bps = @divTrunc(rate_bps, 12);
    var factor_num: i128 = 1_000_000_000;
    var i: u32 = 0;
    while (i < months) : (i += 1) {
        factor_num = @divTrunc(factor_num * (10_000 + monthly_bps), 10_000);
    }
    const one: i128 = 1_000_000_000;
    const denominator = factor_num - one;
    if (denominator <= 0) return @divTrunc(principal_cents, @as(Cents, months));
    const numerator = @as(i128, principal_cents) * factor_num * monthly_bps;
    return @intCast(@divTrunc(numerator, denominator * 10_000));
}

/// Bankruptcy. The two common chapters, their eligibility, and the years the
/// record stands, after which it falls off and the score recovers.
pub const Chapter = enum(u8) { seven = 7, thirteen = 13 };

pub fn bankruptcyEligible(chapter: Chapter, monthly_income_cents: Cents, region_median_cents: Cents, unsecured_debt_cents: Cents) bool {
    return switch (chapter) {
        // The means test, as a comparison against the local median.
        .seven => monthly_income_cents <= region_median_cents and unsecured_debt_cents > 0,
        // A repayment plan needs income to repay from.
        .thirteen => monthly_income_cents > 0 and unsecured_debt_cents > 0,
    };
}

pub fn bankruptcyRecordYears(chapter: Chapter) i32 {
    return switch (chapter) {
        .seven => 10,
        .thirteen => 7,
    };
}

const testing = std.testing;

test "the score is bounded and rises with payment history" {
    const bad: File = .{ .history_months = 60, .on_time_payments = 10, .missed_payments = 40, .account_kinds = 2 };
    const good: File = .{ .history_months = 60, .on_time_payments = 50, .missed_payments = 0, .account_kinds = 2 };
    const bad_score = score(bad, 50_000, 200_000, 2026);
    const good_score = score(good, 50_000, 200_000, 2026);
    try testing.expect(good_score > bad_score);
    try testing.expect(bad_score >= min_score and good_score <= max_score);
}

test "utilisation moves the score and the extremes are bounded" {
    const file: File = .{ .history_months = 60, .on_time_payments = 50, .account_kinds = 3 };
    const low = score(file, 10_000, 500_000, 2026);
    const high = score(file, 480_000, 500_000, 2026);
    try testing.expect(low > high);
    try testing.expect(high >= min_score);
}

test "a thin file is recognised and still scores" {
    const thin: File = .{ .history_months = 3, .on_time_payments = 2 };
    try testing.expect(thin.thin());
    const value = score(thin, 0, 0, 2026);
    try testing.expect(value >= min_score and value < 700);
}

test "delinquency costs the score and recovers one step at a time" {
    var file: File = .{ .history_months = 60, .on_time_payments = 50, .account_kinds = 2 };
    const clean = score(file, 20_000, 200_000, 2026);
    file.delinquency = .collections;
    const hurt = score(file, 20_000, 200_000, 2026);
    try testing.expect(hurt < clean);

    try testing.expectEqual(Delinquency.late_90, Delinquency.collections.recover());
    try testing.expectEqual(Delinquency.current, Delinquency.late_30.recover());
    try testing.expectEqual(Delinquency.garnishment, Delinquency.garnishment.next());
}

test "a bankruptcy falls off its record year" {
    const file: File = .{ .history_months = 80, .on_time_payments = 70, .account_kinds = 3, .bankruptcy_until_year = 2030 };
    const during = score(file, 10_000, 200_000, 2026);
    const after = score(file, 10_000, 200_000, 2031);
    try testing.expect(after > during);
    try testing.expectEqual(@as(i32, 10), bankruptcyRecordYears(.seven));
}

test "a loan is refused for a reason a player can act on" {
    const file: File = .{ .history_months = 2 };
    const low = price(file, 520, .{ .kind = .credit_card, .amount_cents = 100_000, .monthly_income_cents = 200_000 });
    try testing.expect(!low.approved);
    try testing.expectEqual(Offer.Reason.score_too_low, low.reason);

    const heavy = price(.{ .history_months = 60, .on_time_payments = 60 }, 760, .{
        .kind = .mortgage,
        .amount_cents = 50_000_000,
        .monthly_income_cents = 300_000,
    });
    try testing.expect(!heavy.approved);
    try testing.expectEqual(Offer.Reason.burden_too_high, heavy.reason);

    const in_collections = price(.{ .delinquency = .collections, .history_months = 60, .on_time_payments = 40 }, 700, .{
        .kind = .auto,
        .amount_cents = 1_000_000,
        .monthly_income_cents = 400_000,
    });
    try testing.expectEqual(Offer.Reason.in_delinquency, in_collections.reason);
}

test "the doors open to a nineteen year old with no file" {
    const thin: File = .{ .history_months = 0 };
    const value = score(thin, 0, 0, 2026);

    // Student lending does not read a score, and a secured card is backed by
    // the deposit rather than by history. Both are approved.
    const student = price(thin, value, .{ .kind = .student, .amount_cents = 1_200_000, .monthly_income_cents = 120_000 });
    try testing.expect(student.approved);
    const secured = price(thin, value, .{ .kind = .secured_card, .amount_cents = 50_000, .monthly_income_cents = 120_000, .down_payment_cents = 50_000 });
    try testing.expect(secured.approved);

    // And a cosigner carries the thin file over the line on a product that
    // would otherwise refuse it.
    const alone = price(thin, value, .{ .kind = .auto, .amount_cents = 900_000, .monthly_income_cents = 300_000 });
    const with_help = price(thin, value, .{ .kind = .auto, .amount_cents = 900_000, .monthly_income_cents = 300_000, .cosigner_score = 760 });
    try testing.expect(!alone.approved);
    try testing.expect(with_help.approved);
}

test "a better score is priced better" {
    const file: File = .{ .history_months = 60, .on_time_payments = 60, .account_kinds = 3 };
    const good = price(file, 780, .{ .kind = .auto, .amount_cents = 1_500_000, .monthly_income_cents = 500_000 });
    const poor = price(file, 600, .{ .kind = .auto, .amount_cents = 1_500_000, .monthly_income_cents = 500_000 });
    try testing.expect(good.approved and poor.approved);
    try testing.expect(good.rate_bps < poor.rate_bps);
}

test "a payday loan is priced the way it really is" {
    const offer = price(.{}, 400, .{ .kind = .payday, .amount_cents = 30_000, .monthly_income_cents = 150_000 });
    try testing.expect(offer.approved);
    try testing.expect(offer.rate_bps > 30_000);
}

test "amortisation is sane and interest free debt divides evenly" {
    const payment = amortisedPayment(20_000_000, 589, 360);
    try testing.expect(payment > 100_000 and payment < 150_000);
    try testing.expectEqual(@as(Cents, 100_000), amortisedPayment(1_200_000, 0, 12));
    try testing.expectEqual(@as(Cents, 0), amortisedPayment(0, 500, 12));
    try testing.expect(monthlyInterest(100_000, 1_800) > 0);
    try testing.expectEqual(@as(Cents, 0), monthlyInterest(-5, 1_800));
}

test "the means test reads the local median" {
    try testing.expect(bankruptcyEligible(.seven, 200_000, 450_000, 5_000_000));
    try testing.expect(!bankruptcyEligible(.seven, 900_000, 450_000, 5_000_000));
    try testing.expect(bankruptcyEligible(.thirteen, 900_000, 450_000, 5_000_000));
    try testing.expect(!bankruptcyEligible(.thirteen, 900_000, 450_000, 0));
}

test "bands cover the whole range in order" {
    try testing.expectEqual(Band.poor, bandOf(min_score));
    try testing.expectEqual(Band.exceptional, bandOf(max_score));
    var value: u16 = min_score;
    var last: u8 = 0;
    while (value <= max_score) : (value += 1) {
        const band = @intFromEnum(bandOf(value));
        try testing.expect(band >= last);
        last = band;
    }
}
