//! Housing: the largest line in most budgets and the deepest coupling in the
//! simulation. Rent, mortgages, the eviction process, and the routes out of
//! every unstable tenure.
//!
//! Eviction is a legal process with notice, a court date, a judgment and a
//! record that follows the character into the next rental application. That
//! record is how housing instability compounds, and it is why every route out
//! is written down here and tested by the fuzzer.
const std = @import("std");
const fixed = @import("../fixed.zig");
const ledger = @import("ledger.zig");
const credit = @import("credit.zig");
const household_mod = @import("../household/household.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Tenure = household_mod.Tenure;

/// Where an eviction stands. Every stage before the judgment can be stopped by
/// paying, and the engine says which.
pub const EvictionStage = enum(u8) {
    none = 0,
    notice,
    filed,
    hearing,
    judgment,
    executed,

    pub fn label(s: EvictionStage) []const u8 {
        return switch (s) {
            .none => "none",
            .notice => "a notice to pay or quit",
            .filed => "a case filed",
            .hearing => "a hearing set",
            .judgment => "a judgment entered",
            .executed => "the eviction carried out",
        };
    }

    /// Days at this stage before it moves on, which is roughly what the
    /// shortest state timelines allow.
    pub fn daysAtStage(s: EvictionStage) u16 {
        return switch (s) {
            .none => 0,
            .notice => 5,
            .filed => 10,
            .hearing => 14,
            .judgment => 7,
            .executed => 0,
        };
    }

    pub fn next(s: EvictionStage) EvictionStage {
        return switch (s) {
            .none => .notice,
            .notice => .filed,
            .filed => .hearing,
            .hearing => .judgment,
            .judgment => .executed,
            .executed => .executed,
        };
    }

    /// Paying what is owed stops the process up to the judgment. After that it
    /// is a record whatever happens next.
    pub fn stoppableByPaying(s: EvictionStage) bool {
        return switch (s) {
            .notice, .filed, .hearing => true,
            else => false,
        };
    }
};

/// What a landlord reads. A record and a thin file are the two things that
/// actually close doors, which is the mechanism instability compounds through.
pub const Screening = struct {
    score: u16 = 650,
    monthly_income_cents: Cents = 0,
    rent_cents: Cents = 0,
    eviction_record: bool = false,
    criminal_record: bool = false,
    /// A cosigner or a larger deposit, which is how a screened out applicant
    /// gets in anyway.
    cosigner_score: u16 = 0,
    extra_deposit_months: u8 = 0,
};

pub const ScreeningResult = struct {
    approved: bool = false,
    deposit_cents: Cents = 0,
    reason: Reason = .approved,

    pub const Reason = enum(u8) {
        approved = 0,
        income_too_low,
        score_too_low,
        eviction_on_record,
        record_refused,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .approved => "approved",
                .income_too_low => "the income is below the multiple the landlord wants",
                .score_too_low => "the score is below what the landlord accepts",
                .eviction_on_record => "an eviction is on the record",
                .record_refused => "a record the landlord refuses",
            };
        }
    };
};

/// The usual rule is that rent may not exceed a third of income, stated as a
/// multiple of the rent.
pub const income_multiple_required: i64 = 3;

pub fn screen(application: Screening) ScreeningResult {
    if (application.rent_cents <= 0) return .{ .reason = .income_too_low };
    const effective_score = @max(application.score, application.cosigner_score);
    const effective_income = application.monthly_income_cents +
        (if (application.cosigner_score > 0) application.rent_cents * income_multiple_required else 0);

    if (effective_income < application.rent_cents * income_multiple_required) {
        return .{ .reason = .income_too_low };
    }
    if (application.eviction_record and application.extra_deposit_months < 2 and application.cosigner_score == 0) {
        return .{ .reason = .eviction_on_record };
    }
    if (effective_score < 580 and application.extra_deposit_months < 1) {
        return .{ .reason = .score_too_low };
    }
    if (application.criminal_record and application.extra_deposit_months < 1 and application.cosigner_score == 0) {
        return .{ .reason = .record_refused };
    }

    // A worse file costs a bigger deposit rather than always a refusal, which
    // is the real shape of the market.
    const months: Cents = if (effective_score >= 700) 1 else if (effective_score >= 620) 2 else 3;
    return .{
        .approved = true,
        .deposit_cents = application.rent_cents * months,
        .reason = .approved,
    };
}

/// What a home costs here. The rent is a floor set by the region rather than a
/// share of income, because the rent does not care what anybody earns.
pub fn marketRentCents(region_id: u16, bedrooms: u8) Cents {
    const region = region_mod.byId(region_id);
    const base: Cents = @divTrunc(@as(Cents, fixed.toBps(region.rent_index)) * 120_000, 5_000);
    const size_factor: Cents = switch (bedrooms) {
        0 => 72,
        1 => 85,
        2 => 100,
        3 => 128,
        else => 150,
    };
    return @divTrunc(base * size_factor, 100);
}

pub fn homePriceCents(region_id: u16, bedrooms: u8) Cents {
    // About two hundred months of rent, which is the ratio the two markets
    // actually sit at in most of the country.
    return marketRentCents(region_id, bedrooms) * 200;
}

pub const Mortgage = struct {
    principal_cents: Cents = 0,
    rate_bps: i64 = 0,
    term_months: u32 = 360,
    monthly_payment_cents: Cents = 0,
    /// Taxes and insurance, which is the part first time buyers forget.
    escrow_cents: Cents = 0,
};

pub fn quoteMortgage(region_id: u16, price_cents: Cents, down_cents: Cents, score: u16) ?Mortgage {
    const file: credit.File = .{ .history_months = 60, .on_time_payments = 50, .account_kinds = 3 };
    const offer = credit.price(file, score, .{
        .kind = .mortgage,
        .amount_cents = price_cents,
        .monthly_income_cents = 0,
        .down_payment_cents = down_cents,
    });
    _ = offer;

    const principal = @max(price_cents - down_cents, 0);
    if (principal <= 0) return null;

    const headroom: i64 = @intCast(credit.max_score - credit.min_score);
    const earned: i64 = @intCast(@max(score, credit.min_score) - credit.min_score);
    const rate = 589 + @divTrunc(350 * (headroom - earned), headroom);

    const payment = credit.amortisedPayment(principal, rate, 360);
    const property_tax = @divTrunc(price_cents * @import("tax.zig").propertyTaxBps(region_id), 10_000 * 12);
    const insurance = @divTrunc(price_cents * 50, 10_000 * 12);

    return .{
        .principal_cents = principal,
        .rate_bps = rate,
        .term_months = 360,
        .monthly_payment_cents = payment,
        .escrow_cents = property_tax + insurance,
    };
}

/// The routes out of each unstable tenure. Every one of these is a real
/// programme or a real move, and the fuzzer has to find at least one from
/// inside the state.
pub const Route = enum(u8) {
    emergency_assistance = 0,
    shelter_intake,
    rapid_rehousing,
    housing_voucher,
    family_takes_them_in,
    income_recovery,
    subsidised_unit,
    roommate_share,
    relocation,

    pub fn label(r: Route) []const u8 {
        return switch (r) {
            .emergency_assistance => "emergency assistance",
            .shelter_intake => "a shelter place",
            .rapid_rehousing => "a rapid rehousing programme",
            .housing_voucher => "a housing voucher",
            .family_takes_them_in => "family taking them in",
            .income_recovery => "earning enough again",
            .subsidised_unit => "a subsidised unit",
            .roommate_share => "sharing with roommates",
            .relocation => "moving to a cheaper region",
        };
    }
};

pub const Routes = struct {
    items: [6]Route = @splat(.income_recovery),
    len: usize = 0,

    pub fn has(r: Routes, route: Route) bool {
        for (r.items[0..r.len]) |item| {
            if (item == route) return true;
        }
        return false;
    }
};

/// Which routes are open from a tenure. Never empty for a hardship tenure, and
/// that is asserted rather than hoped for.
pub fn routesFrom(tenure: Tenure) Routes {
    var out: Routes = .{};
    const list: []const Route = switch (tenure) {
        .unsheltered => &[_]Route{ .shelter_intake, .emergency_assistance, .rapid_rehousing, .family_takes_them_in },
        .shelter => &[_]Route{ .rapid_rehousing, .housing_voucher, .subsidised_unit, .income_recovery, .family_takes_them_in },
        .unstable => &[_]Route{ .emergency_assistance, .roommate_share, .family_takes_them_in, .income_recovery, .relocation },
        // A car at least moves, which is why relocation is on this list and
        // not on the one below it.
        .vehicle => &[_]Route{ .shelter_intake, .emergency_assistance, .rapid_rehousing, .roommate_share, .relocation, .income_recovery },
        .with_family => &[_]Route{ .income_recovery, .roommate_share },
        .shared => &[_]Route{ .income_recovery, .relocation },
        .renting => &[_]Route{ .income_recovery, .relocation, .roommate_share },
        .subsidised => &[_]Route{ .income_recovery },
        .owned_mortgaged, .owned_outright => &[_]Route{.relocation},
    };
    for (list) |route| {
        if (out.len >= out.items.len) break;
        out.items[out.len] = route;
        out.len += 1;
    }
    return out;
}

/// Where a tenure falls to when it cannot be paid for, one step at a time.
/// Nobody goes from a mortgage to the street in one move.
pub fn fallBack(tenure: Tenure) Tenure {
    return switch (tenure) {
        .owned_outright => .owned_outright,
        .owned_mortgaged => .renting,
        .renting, .subsidised, .shared => .with_family,
        .with_family => .unstable,
        .unstable => .vehicle,
        .vehicle => .shelter,
        .shelter => .unsheltered,
        .unsheltered => .unsheltered,
    };
}

/// And where it climbs back to, which is the half other simulations leave out.
pub fn stepUp(tenure: Tenure) Tenure {
    return switch (tenure) {
        .unsheltered => .shelter,
        .shelter => .subsidised,
        .vehicle => .unstable,
        .unstable => .shared,
        .with_family => .renting,
        .shared => .renting,
        .subsidised => .renting,
        .renting => .owned_mortgaged,
        .owned_mortgaged => .owned_outright,
        .owned_outright => .owned_outright,
    };
}

const testing = std.testing;

test "rent is a regional floor and rises with bedrooms" {
    const urban = marketRentCents(0, 2);
    const rural = marketRentCents(3, 2);
    try testing.expect(urban > rural);
    try testing.expect(marketRentCents(1, 3) > marketRentCents(1, 1));
    try testing.expect(homePriceCents(1, 2) > marketRentCents(1, 2) * 100);
}

test "screening refuses for a reason and a deposit can answer it" {
    const rent = marketRentCents(1, 1);
    const poor = screen(.{ .score = 640, .monthly_income_cents = rent, .rent_cents = rent });
    try testing.expectEqual(ScreeningResult.Reason.income_too_low, poor.reason);

    const fine = screen(.{ .score = 720, .monthly_income_cents = rent * 4, .rent_cents = rent });
    try testing.expect(fine.approved);
    try testing.expectEqual(rent, fine.deposit_cents);

    const evicted = screen(.{ .score = 700, .monthly_income_cents = rent * 4, .rent_cents = rent, .eviction_record = true });
    try testing.expectEqual(ScreeningResult.Reason.eviction_on_record, evicted.reason);

    // A bigger deposit gets the same applicant in, which is the real route.
    const with_deposit = screen(.{ .score = 700, .monthly_income_cents = rent * 4, .rent_cents = rent, .eviction_record = true, .extra_deposit_months = 2 });
    try testing.expect(with_deposit.approved);
}

test "a cosigner carries an applicant who could not qualify alone" {
    const rent = marketRentCents(0, 1);
    const alone = screen(.{ .score = 540, .monthly_income_cents = rent * 2, .rent_cents = rent });
    try testing.expect(!alone.approved);
    const helped = screen(.{ .score = 540, .monthly_income_cents = rent * 2, .rent_cents = rent, .cosigner_score = 760 });
    try testing.expect(helped.approved);
}

test "the eviction process runs in stages and can be stopped by paying" {
    var stage = EvictionStage.none;
    var steps: u32 = 0;
    while (stage != .executed and steps < 10) : (steps += 1) stage = stage.next();
    try testing.expectEqual(EvictionStage.executed, stage);
    try testing.expect(steps >= 5);

    try testing.expect(EvictionStage.notice.stoppableByPaying());
    try testing.expect(EvictionStage.hearing.stoppableByPaying());
    try testing.expect(!EvictionStage.judgment.stoppableByPaying());
    try testing.expect(EvictionStage.notice.daysAtStage() > 0);
}

test "a mortgage quote carries its escrow and prices off the score" {
    const price = homePriceCents(1, 3);
    const good = quoteMortgage(1, price, @divTrunc(price, 5), 780).?;
    const poor = quoteMortgage(1, price, @divTrunc(price, 5), 620).?;
    try testing.expect(good.rate_bps < poor.rate_bps);
    try testing.expect(good.monthly_payment_cents < poor.monthly_payment_cents);
    try testing.expect(good.escrow_cents > 0);
    try testing.expect(quoteMortgage(1, price, price, 780) == null);
}

test "every hardship tenure has at least two routes out" {
    inline for (0..10) |i| {
        const tenure: Tenure = @enumFromInt(i);
        const routes = routesFrom(tenure);
        if (tenure.isHardship()) {
            try testing.expect(routes.len >= 2);
        }
        try testing.expect(routes.len >= 1);
        for (routes.items[0..routes.len]) |route| try testing.expect(route.label().len > 0);
    }
}

test "falling is one step at a time and climbing back is possible from the bottom" {
    try testing.expectEqual(Tenure.renting, fallBack(.owned_mortgaged));
    try testing.expectEqual(Tenure.with_family, fallBack(.renting));
    try testing.expectEqual(Tenure.unstable, fallBack(.with_family));
    try testing.expectEqual(Tenure.vehicle, fallBack(.unstable));
    try testing.expectEqual(Tenure.shelter, fallBack(.vehicle));
    try testing.expectEqual(Tenure.unsheltered, fallBack(.shelter));

    // From the very bottom, a chain of step ups reaches ownership. If this
    // ever fails, the product's central claim has failed with it.
    var tenure = Tenure.unsheltered;
    var steps: u32 = 0;
    while (tenure != .owned_outright and steps < 12) : (steps += 1) tenure = stepUp(tenure);
    try testing.expectEqual(Tenure.owned_outright, tenure);
    try testing.expect(steps <= 8);
}
