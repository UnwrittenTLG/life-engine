//! Care as an economic transaction, which is the honest part. An appointment
//! has a wait, a cost, an insurance interaction, and a bill that arrives later
//! and can go to collections.
//!
//! The chain this models end to end is the clearest demonstration the
//! simulation has that every system feeds every other: insurance depends on
//! employment, which depends on income, which depends on the job you have, and
//! access to care depends on all of it.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const health = @import("health.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Condition = health.Condition;

pub const Coverage = enum(u8) {
    none = 0,
    employer,
    marketplace,
    medicaid,
    medicare,
    veteran,
    spouse_plan,
    parent_plan,

    pub fn label(c: Coverage) []const u8 {
        return switch (c) {
            .none => "uninsured",
            .employer => "an employer plan",
            .marketplace => "a marketplace plan",
            .medicaid => "medical assistance",
            .medicare => "the retirement health programme",
            .veteran => "veteran health care",
            .spouse_plan => "a spouse's plan",
            .parent_plan => "a parent's plan",
        };
    }

    /// Monthly premium, employee share, in cents.
    pub fn premiumCents(c: Coverage) Cents {
        return switch (c) {
            .none => 0,
            .employer => 14_000,
            .marketplace => 48_000,
            .medicaid => 0,
            .medicare => 18_500,
            .veteran => 0,
            .spouse_plan => 9_000,
            .parent_plan => 0,
        };
    }

    /// What has to be paid before the plan pays anything.
    pub fn deductibleCents(c: Coverage) Cents {
        return switch (c) {
            .none => 0,
            .employer => 180_000,
            .marketplace => 450_000,
            .medicaid => 0,
            .medicare => 170_000,
            .veteran => 0,
            .spouse_plan => 150_000,
            .parent_plan => 180_000,
        };
    }

    /// The share the plan pays after the deductible, in basis points.
    pub fn coinsuranceBps(c: Coverage) i64 {
        return switch (c) {
            .none => 0,
            .employer, .spouse_plan, .parent_plan => 8_000,
            .marketplace => 7_000,
            .medicaid, .veteran => 10_000,
            .medicare => 8_000,
        };
    }

    /// The most a person can pay in a year, which is the thing that stops a
    /// cancer diagnosis from being unbounded for an insured person.
    pub fn outOfPocketMaxCents(c: Coverage) Cents {
        return switch (c) {
            .none => std.math.maxInt(i64),
            .employer, .spouse_plan, .parent_plan => 700_000,
            .marketplace => 950_000,
            .medicaid, .veteran => 0,
            .medicare => 600_000,
        };
    }

    /// Whether a person may stay on it, which is what makes turning
    /// twenty six a real event.
    pub fn ageLimit(c: Coverage) ?u16 {
        return switch (c) {
            .parent_plan => 26,
            else => null,
        };
    }
};

pub const Setting = enum(u8) {
    primary_care = 0,
    urgent_care,
    emergency_room,
    specialist,
    hospital_stay,
    therapy,
    programme,
    pharmacy,

    pub fn label(s: Setting) []const u8 {
        return switch (s) {
            .primary_care => "a primary care visit",
            .urgent_care => "urgent care",
            .emergency_room => "an emergency room",
            .specialist => "a specialist",
            .hospital_stay => "a hospital stay",
            .therapy => "therapy",
            .programme => "a treatment programme",
            .pharmacy => "a pharmacy",
        };
    }

    /// The list price before any insurance, in cents.
    pub fn listPriceCents(s: Setting) Cents {
        return switch (s) {
            .primary_care => 23_000,
            .urgent_care => 42_000,
            .emergency_room => 280_000,
            .specialist => 48_000,
            .hospital_stay => 3_100_000,
            .therapy => 18_000,
            .programme => 1_400_000,
            .pharmacy => 7_500,
        };
    }

    /// Days before it can be had at all. An emergency room has no wait and
    /// four times the price, which is exactly why people use it.
    pub fn waitDays(s: Setting) u16 {
        return switch (s) {
            .emergency_room => 0,
            .urgent_care, .pharmacy => 0,
            .primary_care => 18,
            .specialist => 40,
            .hospital_stay => 7,
            .therapy => 28,
            .programme => 21,
        };
    }
};

/// Where a condition should be treated, which the player can ignore at a cost.
pub fn settingFor(condition: Condition) Setting {
    return switch (condition.treatment()) {
        .none => .primary_care,
        .rest_and_time => .primary_care,
        .medication => .pharmacy,
        .therapy_and_medication => .therapy,
        .ongoing_management => .primary_care,
        .surgery, .emergency_care => .hospital_stay,
        .specialist_care => .specialist,
        .treatment_programme => .programme,
        .support_and_time => .therapy,
        .accommodation => .specialist,
    };
}

pub const Bill = struct {
    charged_cents: Cents = 0,
    insurer_paid_cents: Cents = 0,
    patient_owes_cents: Cents = 0,
    /// Which of the deductible this visit consumed.
    deductible_applied_cents: Cents = 0,
    /// Set when the charity care policy covered it, which exists and which
    /// almost nobody knows to ask for.
    charity_care: bool = false,
};

pub const Account = struct {
    coverage: Coverage = .none,
    deductible_met_cents: Cents = 0,
    out_of_pocket_year_cents: Cents = 0,
    /// Unpaid bills, which become medical debt and then collections.
    unpaid_cents: Cents = 0,
    /// Visits skipped because of cost, which is what care avoidance is and
    /// what makes it visible in the simulation rather than invisible.
    avoided_visits: u16 = 0,
};

/// Prices one visit against the account. Pure, so the Life Map can show a
/// player what a visit would cost before they go.
pub fn bill(account: Account, setting: Setting, region_id: u16, income_cents: Cents) Bill {
    const region = region_mod.byId(region_id);
    // Care costs more where everything costs more.
    const price = @divTrunc(setting.listPriceCents() * (5_000 + @as(Cents, fixed.toBps(region.rent_index))), 10_000);

    var out: Bill = .{ .charged_cents = price };

    // Charity care: hospitals are required to have a policy, and under about
    // twice the poverty line it generally applies.
    if (setting == .hospital_stay or setting == .emergency_room) {
        if (income_cents * 12 < 4_000_000) {
            out.charity_care = true;
            out.insurer_paid_cents = price;
            return out;
        }
    }

    if (account.coverage == .none) {
        out.patient_owes_cents = price;
        return out;
    }

    const deductible_remaining = @max(account.coverage.deductibleCents() - account.deductible_met_cents, 0);
    const toward_deductible = @min(deductible_remaining, price);
    out.deductible_applied_cents = toward_deductible;

    const after_deductible = price - toward_deductible;
    const insurer = @divTrunc(after_deductible * account.coverage.coinsuranceBps(), 10_000);
    out.insurer_paid_cents = insurer;
    out.patient_owes_cents = toward_deductible + (after_deductible - insurer);

    // The annual cap.
    const cap = account.coverage.outOfPocketMaxCents();
    const already = account.out_of_pocket_year_cents;
    if (already + out.patient_owes_cents > cap) {
        const allowed = @max(cap - already, 0);
        out.insurer_paid_cents += out.patient_owes_cents - allowed;
        out.patient_owes_cents = allowed;
    }
    return out;
}

pub fn applyBill(account: *Account, visit: Bill) void {
    account.deductible_met_cents += visit.deductible_applied_cents;
    account.out_of_pocket_year_cents += visit.patient_owes_cents;
}

pub fn resetYear(account: *Account) void {
    account.deductible_met_cents = 0;
    account.out_of_pocket_year_cents = 0;
}

/// Whether a person goes at all. Cost against liquid money, weighted by how
/// urgent it is, which is the decision that turns an untreated condition into
/// a hazard.
pub fn wouldSeekCare(
    account: Account,
    condition: Condition,
    visit: Bill,
    liquid_cents: Cents,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (condition.acuity() >= fixed.fromBps(9000)) return true;
    if (visit.patient_owes_cents == 0) return true;

    const affordable = visit.patient_owes_cents * 3 <= @max(liquid_cents, 1);
    if (affordable) return true;

    // Not affordable: urgency against a seeded reluctance, which is how care
    // avoidance actually happens.
    const h = rng.derive(seed, subject, tick, .recovery);
    const urgency = condition.acuity();
    const insured_bonus: Fx = if (account.coverage == .none) 0 else fixed.fromBps(2000);
    return rng.chance(h, fixed.unit(fixed.mul(urgency, fixed.fromBps(6000)) + insured_bonus));
}

/// What happens to a bill that is not paid: a plan, then collections, then
/// the credit file. Every stage has a route back, including the negotiation
/// almost nobody tries.
pub const DebtStage = enum(u8) {
    none = 0,
    billed,
    payment_plan,
    collections,
    on_credit_file,

    pub fn label(d: DebtStage) []const u8 {
        return switch (d) {
            .none => "nothing owed",
            .billed => "a bill outstanding",
            .payment_plan => "a payment plan",
            .collections => "in collections",
            .on_credit_file => "on the credit file",
        };
    }

    pub fn next(d: DebtStage) DebtStage {
        return switch (d) {
            .none => .billed,
            .billed => .collections,
            .payment_plan => .collections,
            .collections => .on_credit_file,
            .on_credit_file => .on_credit_file,
        };
    }
};

/// Negotiating a medical bill down. It works more often than people expect,
/// which is worth a player learning.
pub fn negotiatedCents(owed_cents: Cents, persistence: Fx, seed: u64, subject: u64, tick: u64) Cents {
    const h = rng.derive(seed, subject, tick, .relation_response);
    if (!rng.chance(h, fixed.unit(fixed.fromBps(3500) + fixed.mul(persistence, fixed.fromBps(4000))))) return owed_cents;
    const reduction = fixed.fromBps(2000) + fixed.mul(persistence, fixed.fromBps(3000));
    return owed_cents - @divTrunc(owed_cents * @as(Cents, fixed.toBps(reduction)), 10_000);
}

const testing = std.testing;

test "every coverage and setting is complete" {
    inline for (0..8) |i| {
        const coverage: Coverage = @enumFromInt(i);
        try testing.expect(coverage.label().len > 0);
        try testing.expect(coverage.outOfPocketMaxCents() >= 0);
    }
    inline for (0..8) |i| {
        const setting: Setting = @enumFromInt(i);
        try testing.expect(setting.label().len > 0);
        try testing.expect(setting.listPriceCents() > 0);
    }
}

test "an uninsured patient pays the whole list price" {
    const visit = bill(.{ .coverage = .none }, .primary_care, 1, 500_000);
    try testing.expectEqual(visit.charged_cents, visit.patient_owes_cents);
    try testing.expectEqual(@as(Cents, 0), visit.insurer_paid_cents);
}

test "insurance pays after the deductible and the cap holds" {
    var account: Account = .{ .coverage = .employer };
    const first = bill(account, .specialist, 1, 500_000);
    try testing.expect(first.deductible_applied_cents > 0);
    applyBill(&account, first);

    account.deductible_met_cents = Coverage.employer.deductibleCents();
    const later = bill(account, .specialist, 1, 500_000);
    try testing.expect(later.insurer_paid_cents > later.patient_owes_cents);

    account.out_of_pocket_year_cents = Coverage.employer.outOfPocketMaxCents();
    const capped = bill(account, .hospital_stay, 1, 500_000);
    try testing.expectEqual(@as(Cents, 0), capped.patient_owes_cents);
}

test "medical assistance leaves nothing to pay" {
    const visit = bill(.{ .coverage = .medicaid }, .hospital_stay, 1, 180_000);
    try testing.expectEqual(@as(Cents, 0), visit.patient_owes_cents);
}

test "charity care covers a hospital stay for a low income patient" {
    const poor = bill(.{ .coverage = .none }, .hospital_stay, 1, 150_000);
    try testing.expect(poor.charity_care);
    try testing.expectEqual(@as(Cents, 0), poor.patient_owes_cents);

    const comfortable = bill(.{ .coverage = .none }, .hospital_stay, 1, 600_000);
    try testing.expect(!comfortable.charity_care);
    try testing.expect(comfortable.patient_owes_cents > 0);
}

test "an emergency room has no wait and four times the price" {
    try testing.expectEqual(@as(u16, 0), Setting.emergency_room.waitDays());
    try testing.expect(Setting.primary_care.waitDays() > 0);
    try testing.expect(Setting.emergency_room.listPriceCents() > Setting.urgent_care.listPriceCents() * 4);
}

test "care is more expensive where everything is more expensive" {
    const urban = bill(.{ .coverage = .none }, .specialist, 0, 900_000);
    const rural = bill(.{ .coverage = .none }, .specialist, 3, 900_000);
    try testing.expect(urban.charged_cents > rural.charged_cents);
}

test "a life threatening condition is always attended to" {
    const visit = bill(.{ .coverage = .none }, .hospital_stay, 1, 900_000);
    try testing.expect(wouldSeekCare(.{ .coverage = .none }, .stroke, visit, 0, 1, 1, 1));
}

test "cost keeps an uninsured patient away from a treatable condition" {
    const account: Account = .{ .coverage = .none };
    const visit = bill(account, .primary_care, 1, 200_000);

    var went: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (wouldSeekCare(account, .infection, visit, 1_000, 5, trial, 1)) went += 1;
    }
    try testing.expect(went < 900);

    // And with money in the account, they go.
    try testing.expect(wouldSeekCare(account, .infection, visit, 5_000_000, 5, 1, 1));
}

test "insurance makes somebody more likely to go for the same condition" {
    const uninsured: Account = .{ .coverage = .none };
    const insured: Account = .{ .coverage = .employer };
    const uninsured_visit = bill(uninsured, .primary_care, 1, 300_000);
    const insured_visit = bill(insured, .primary_care, 1, 300_000);

    var uninsured_went: u32 = 0;
    var insured_went: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (wouldSeekCare(uninsured, .asthma, uninsured_visit, 2_000, 7, trial, 1)) uninsured_went += 1;
        if (wouldSeekCare(insured, .asthma, insured_visit, 2_000, 7, trial, 1)) insured_went += 1;
    }
    try testing.expect(insured_went > uninsured_went);
}

test "a parent's plan has an age limit and the others do not" {
    try testing.expectEqual(@as(u16, 26), Coverage.parent_plan.ageLimit().?);
    try testing.expect(Coverage.employer.ageLimit() == null);
}

test "medical debt escalates in stages and can be negotiated" {
    var stage = DebtStage.none;
    var steps: u32 = 0;
    while (stage != .on_credit_file and steps < 10) : (steps += 1) stage = stage.next();
    try testing.expectEqual(DebtStage.on_credit_file, stage);

    var reduced: u32 = 0;
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        if (negotiatedCents(1_000_000, fixed.one, 9, trial, 1) < 1_000_000) reduced += 1;
    }
    try testing.expect(reduced > 250);
}

test "the right setting is named for every condition" {
    inline for (1..health.Condition.count) |i| {
        const condition: Condition = @enumFromInt(i);
        const setting = settingFor(condition);
        try testing.expect(setting.label().len > 0);
    }
    try testing.expectEqual(Setting.hospital_stay, settingFor(.stroke));
    try testing.expectEqual(Setting.programme, settingFor(.dependency));
    try testing.expectEqual(Setting.pharmacy, settingFor(.infection));
}
