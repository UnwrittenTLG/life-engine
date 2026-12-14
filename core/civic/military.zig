//! Enlistment, service, separation and the veteran transition. The transition
//! is the part that matters most in a life simulation: a credential that does
//! not translate, a benefit that does, and a route into school or a trade.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const credential_mod = @import("../school/credential.zig");
const career = @import("../work/career.zig");
const ledger = @import("../money/ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Branch = enum(u8) {
    army = 0,
    navy,
    air_force,
    marines,
    coast_guard,
    space_force,
    national_guard,
    reserves,

    pub const count: usize = 8;

    pub fn label(b: Branch) []const u8 {
        return switch (b) {
            .army => "the army",
            .navy => "the navy",
            .air_force => "the air force",
            .marines => "the marines",
            .coast_guard => "the coast guard",
            .space_force => "the space force",
            .national_guard => "the national guard",
            .reserves => "the reserves",
        };
    }

    /// Whether service is full time, which decides whether a person also has a
    /// civilian life while they serve.
    pub fn fullTime(b: Branch) bool {
        return b != .national_guard and b != .reserves;
    }

    pub fn exposure(b: Branch) Fx {
        return switch (b) {
            .marines, .army => fixed.fromBps(8000),
            .navy, .air_force => fixed.fromBps(5000),
            .coast_guard => fixed.fromBps(5500),
            .space_force => fixed.fromBps(3000),
            .national_guard => fixed.fromBps(4000),
            .reserves => fixed.fromBps(3500),
        };
    }
};

/// What a person does in service. The specialty is what translates, or does
/// not, when they come out.
pub const Specialty = enum(u8) {
    infantry = 0,
    logistics,
    medical,
    mechanic,
    communications,
    intelligence,
    engineering,
    aviation,
    administration,
    military_police,

    pub const count: usize = 10;

    pub fn label(s: Specialty) []const u8 {
        return switch (s) {
            .infantry => "infantry",
            .logistics => "logistics",
            .medical => "medical",
            .mechanic => "mechanic",
            .communications => "communications",
            .intelligence => "intelligence",
            .engineering => "engineering",
            .aviation => "aviation",
            .administration => "administration",
            .military_police => "military police",
        };
    }

    /// The civilian occupation the specialty maps onto, which is the whole
    /// translation problem in one function. Infantry maps onto nothing
    /// directly, which is the honest and difficult answer.
    pub fn civilianOccupation(s: Specialty) u16 {
        return switch (s) {
            .infantry => career.no_occupation,
            .logistics => 63,
            .medical => 40,
            .mechanic => 73,
            .communications => 30,
            .intelligence => 100,
            .engineering => 51,
            .aviation => 73,
            .administration => 121,
            .military_police => 82,
        };
    }

    /// Whether the training itself carries a civilian credential.
    pub fn carriesCredential(s: Specialty) credential_mod.Credential {
        return switch (s) {
            .infantry => .none,
            .medical, .mechanic, .communications, .engineering, .aviation => .certificate,
            .logistics, .administration, .military_police, .intelligence => .certificate,
        };
    }

    /// Whether a civilian licence follows, which is the difference between a
    /// skill and a job.
    pub fn carriesLicence(s: Specialty) credential_mod.Licence {
        return switch (s) {
            .logistics => .commercial_driving,
            .mechanic, .aviation => .none,
            else => .none,
        };
    }
};

pub const Rank = enum(u8) {
    recruit = 0,
    junior_enlisted,
    senior_enlisted,
    non_commissioned,
    senior_non_commissioned,
    warrant,
    junior_officer,
    field_officer,
    senior_officer,

    pub const count: usize = 9;

    pub fn label(r: Rank) []const u8 {
        return switch (r) {
            .recruit => "a recruit",
            .junior_enlisted => "junior enlisted",
            .senior_enlisted => "senior enlisted",
            .non_commissioned => "a non commissioned officer",
            .senior_non_commissioned => "a senior non commissioned officer",
            .warrant => "a warrant officer",
            .junior_officer => "a junior officer",
            .field_officer => "a field officer",
            .senior_officer => "a senior officer",
        };
    }

    pub fn monthlyPayCents(r: Rank) Cents {
        return switch (r) {
            .recruit => 210_000,
            .junior_enlisted => 260_000,
            .senior_enlisted => 330_000,
            .non_commissioned => 400_000,
            .senior_non_commissioned => 520_000,
            .warrant => 560_000,
            .junior_officer => 480_000,
            .field_officer => 720_000,
            .senior_officer => 1_050_000,
        };
    }

    /// Commissioning needs a degree, which is the fork at the start of a
    /// service career and is why it belongs in the simulation.
    pub fn requiresDegree(r: Rank) bool {
        return switch (r) {
            .junior_officer, .field_officer, .senior_officer => true,
            else => false,
        };
    }

    pub fn months_to_next(r: Rank) u16 {
        return switch (r) {
            .recruit => 6,
            .junior_enlisted => 24,
            .senior_enlisted => 36,
            .non_commissioned => 48,
            .senior_non_commissioned => 60,
            .warrant => 72,
            .junior_officer => 36,
            .field_officer => 60,
            .senior_officer => 0,
        };
    }

    pub fn next(r: Rank) Rank {
        return switch (r) {
            .recruit => .junior_enlisted,
            .junior_enlisted => .senior_enlisted,
            .senior_enlisted => .non_commissioned,
            .non_commissioned => .senior_non_commissioned,
            .senior_non_commissioned => .warrant,
            .warrant => .warrant,
            .junior_officer => .field_officer,
            .field_officer => .senior_officer,
            .senior_officer => .senior_officer,
        };
    }
};

pub const Enlistment = struct {
    branch: Branch = .army,
    specialty: Specialty = .infantry,
    rank: Rank = .recruit,
    months_served: u16 = 0,
    /// The contract, which a person cannot simply leave.
    contract_months: u16 = 48,
    deployments: u8 = 0,
    active: bool = false,
    discharge: Discharge = .none,
};

pub const Discharge = enum(u8) {
    none = 0,
    honourable,
    general,
    other_than_honourable,
    medical,
    entry_level,

    pub fn label(d: Discharge) []const u8 {
        return switch (d) {
            .none => "still serving",
            .honourable => "honourable",
            .general => "general",
            .other_than_honourable => "other than honourable",
            .medical => "medical",
            .entry_level => "entry level separation",
        };
    }

    /// Which benefits survive the discharge, which is the consequence that
    /// follows a person for the rest of their life.
    pub fn keepsEducationBenefit(d: Discharge) bool {
        return d == .honourable or d == .general or d == .medical;
    }

    pub fn keepsHealthBenefit(d: Discharge) bool {
        return d == .honourable or d == .medical;
    }
};

pub const Eligibility = struct {
    eligible: bool = false,
    reason: Reason = .eligible,

    pub const Reason = enum(u8) {
        eligible = 0,
        too_young,
        too_old,
        needs_a_diploma,
        record_in_the_way,
        medically_disqualified,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .eligible => "eligible",
                .too_young => "below the enlistment age",
                .too_old => "above the enlistment age",
                .needs_a_diploma => "a diploma or equivalency is required",
                .record_in_the_way => "a record stands in the way",
                .medically_disqualified => "a condition disqualifies",
            };
        }
    };
};

pub const minimum_age: u16 = 17;
pub const maximum_age: u16 = 39;

pub fn enlistmentEligible(
    age_years: u16,
    credential: credential_mod.Credential,
    has_felony: bool,
    disqualifying_condition: bool,
) Eligibility {
    if (age_years < minimum_age) return .{ .reason = .too_young };
    if (age_years > maximum_age) return .{ .reason = .too_old };
    if (!credential.satisfies(.high_school)) return .{ .reason = .needs_a_diploma };
    if (has_felony) return .{ .reason = .record_in_the_way };
    if (disqualifying_condition) return .{ .reason = .medically_disqualified };
    return .{ .eligible = true };
}

/// What the aptitude test opens. A higher score opens the specialties that
/// translate, which is the quiet mechanism by which a test at eighteen shapes
/// a career at thirty five.
pub fn specialtyFor(test_score: u16, preference: Specialty) Specialty {
    const demanding = switch (preference) {
        .intelligence, .aviation, .engineering, .medical => true,
        else => false,
    };
    if (demanding and test_score < 70) return .infantry;
    return preference;
}

/// What the education benefit is worth, which is the single largest reason
/// people enlist and the most consequential thing they leave with.
pub fn educationBenefitCents(enlistment: Enlistment) Cents {
    if (!enlistment.discharge.keepsEducationBenefit()) return 0;
    const years = enlistment.months_served / 12;
    const share: Cents = switch (years) {
        0 => 0,
        1 => 4_000,
        2 => 6_000,
        else => 10_000,
    };
    // A full benefit covers tuition at a public university plus a living
    // allowance, which is why the trade is what it is.
    return @divTrunc(9_000_000 * share, 10_000);
}

/// Service converts into civilian experience, at a rate that depends entirely
/// on whether the specialty translates.
pub fn civilianExperienceMonths(enlistment: Enlistment) u16 {
    if (enlistment.specialty.civilianOccupation() == career.no_occupation) {
        // Infantry translates as general work experience rather than as none,
        // because discipline, logistics and supervision are real.
        return enlistment.months_served / 2;
    }
    return enlistment.months_served;
}

/// The transition itself: what a veteran arrives in civilian life holding.
pub const Transition = struct {
    credential: credential_mod.Credential = .none,
    licence: credential_mod.Licence = .none,
    experience_months: u16 = 0,
    education_benefit_cents: Cents = 0,
    health_coverage: bool = false,
    /// The occupation the specialty points at, if any.
    occupation_id: u16 = career.no_occupation,
    /// Exposure carried out, which the health system reads.
    exposure: Fx = 0,
};

pub fn transitionOf(enlistment: Enlistment) Transition {
    return .{
        .credential = enlistment.specialty.carriesCredential(),
        .licence = enlistment.specialty.carriesLicence(),
        .experience_months = civilianExperienceMonths(enlistment),
        .education_benefit_cents = educationBenefitCents(enlistment),
        .health_coverage = enlistment.discharge.keepsHealthBenefit(),
        .occupation_id = enlistment.specialty.civilianOccupation(),
        .exposure = fixed.mul(enlistment.branch.exposure(), fixed.unit(fixed.div(
            fixed.fromInt(@intCast(@min(enlistment.deployments, 4))),
            fixed.fromInt(4),
        ))),
    };
}

/// Promotion, which reads time in rank, conduct and whether a degree is held.
pub fn promote(
    enlistment: Enlistment,
    months_in_rank: u16,
    conduct: Fx,
    has_degree: bool,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    const wanted = enlistment.rank.next();
    if (wanted == enlistment.rank) return false;
    if (wanted.requiresDegree() and !has_degree) return false;
    if (months_in_rank < enlistment.rank.months_to_next()) return false;
    const h = rng.derive(seed, subject, tick, .household_event);
    return rng.chance(h, fixed.unit(fixed.fromBps(3000) + fixed.mul(conduct, fixed.fromBps(6000))));
}

const testing = std.testing;

test "every branch, specialty, rank and discharge is complete" {
    inline for (0..Branch.count) |i| {
        const branch: Branch = @enumFromInt(i);
        try testing.expect(branch.label().len > 0);
        try testing.expect(branch.exposure() > 0);
    }
    inline for (0..Specialty.count) |i| {
        const specialty: Specialty = @enumFromInt(i);
        try testing.expect(specialty.label().len > 0);
    }
    inline for (0..Rank.count) |i| {
        const rank: Rank = @enumFromInt(i);
        try testing.expect(rank.label().len > 0);
        try testing.expect(rank.monthlyPayCents() > 0);
    }
    inline for (0..6) |i| {
        const discharge: Discharge = @enumFromInt(i);
        try testing.expect(discharge.label().len > 0);
    }
}

test "enlistment refuses for a reason a player can act on" {
    try testing.expectEqual(Eligibility.Reason.too_young, enlistmentEligible(16, .high_school, false, false).reason);
    try testing.expectEqual(Eligibility.Reason.too_old, enlistmentEligible(45, .high_school, false, false).reason);
    try testing.expectEqual(Eligibility.Reason.needs_a_diploma, enlistmentEligible(20, .none, false, false).reason);
    try testing.expectEqual(Eligibility.Reason.record_in_the_way, enlistmentEligible(20, .high_school, true, false).reason);
    try testing.expect(enlistmentEligible(20, .high_school, false, false).eligible);
    // An equivalency is a diploma everywhere, including here.
    try testing.expect(enlistmentEligible(20, .ged, false, false).eligible);
}

test "every specialty translates to something, including infantry" {
    inline for (0..Specialty.count) |i| {
        const specialty: Specialty = @enumFromInt(i);
        const occupation = specialty.civilianOccupation();
        if (occupation != career.no_occupation) {
            try testing.expect(career.byId(occupation) != null);
        }
    }

    // Infantry maps onto no single civilian job, which is the real problem,
    // and the engine answers it with experience rather than with nothing.
    const infantry: Enlistment = .{ .specialty = .infantry, .months_served = 48, .discharge = .honourable };
    try testing.expect(civilianExperienceMonths(infantry) > 0);
    const mechanic: Enlistment = .{ .specialty = .mechanic, .months_served = 48, .discharge = .honourable };
    try testing.expect(civilianExperienceMonths(mechanic) > civilianExperienceMonths(infantry));
}

test "the education benefit is the trade and the discharge decides it" {
    const honourable: Enlistment = .{ .months_served = 48, .discharge = .honourable };
    const bad_paper: Enlistment = .{ .months_served = 48, .discharge = .other_than_honourable };
    try testing.expect(educationBenefitCents(honourable) > 0);
    try testing.expectEqual(@as(Cents, 0), educationBenefitCents(bad_paper));

    const short: Enlistment = .{ .months_served = 6, .discharge = .honourable };
    try testing.expectEqual(@as(Cents, 0), educationBenefitCents(short));
    const longer: Enlistment = .{ .months_served = 30, .discharge = .honourable };
    try testing.expect(educationBenefitCents(longer) < educationBenefitCents(honourable));
}

test "a transition carries what service actually gave somebody" {
    const enlistment: Enlistment = .{
        .branch = .army,
        .specialty = .mechanic,
        .months_served = 72,
        .deployments = 2,
        .discharge = .honourable,
    };
    const transition = transitionOf(enlistment);
    try testing.expectEqual(credential_mod.Credential.certificate, transition.credential);
    try testing.expectEqual(@as(u16, 72), transition.experience_months);
    try testing.expect(transition.education_benefit_cents > 0);
    try testing.expect(transition.health_coverage);
    try testing.expect(transition.exposure > 0);
    try testing.expectEqual(@as(u16, 73), transition.occupation_id);
}

test "a logistics specialty comes out with a licence" {
    const enlistment: Enlistment = .{ .specialty = .logistics, .months_served = 48, .discharge = .honourable };
    try testing.expectEqual(credential_mod.Licence.commercial_driving, transitionOf(enlistment).licence);
}

test "the test at eighteen shapes what service a person gets" {
    try testing.expectEqual(Specialty.infantry, specialtyFor(50, .intelligence));
    try testing.expectEqual(Specialty.intelligence, specialtyFor(85, .intelligence));
    try testing.expectEqual(Specialty.logistics, specialtyFor(50, .logistics));
}

test "commissioning needs a degree and promotion needs time" {
    const junior: Enlistment = .{ .rank = .senior_non_commissioned };
    try testing.expect(!promote(junior, 2, fixed.one, true, 1, 1, 1));

    const officer_track: Enlistment = .{ .rank = .junior_officer };
    try testing.expect(!promote(officer_track, 60, fixed.one, false, 1, 1, 1));

    var promoted: u32 = 0;
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        if (promote(officer_track, 60, fixed.one, true, 3, trial, 1)) promoted += 1;
    }
    try testing.expect(promoted > 300);
}

test "the rank ladder terminates and pays more as it climbs" {
    var rank = Rank.recruit;
    var steps: u32 = 0;
    var last = rank.monthlyPayCents();
    while (steps < 10) : (steps += 1) {
        const next = rank.next();
        if (next == rank) break;
        try testing.expect(next.monthlyPayCents() >= last);
        last = next.monthlyPayCents();
        rank = next;
    }
    try testing.expect(steps > 3);
}

test "part time service leaves a civilian life alongside it" {
    try testing.expect(!Branch.national_guard.fullTime());
    try testing.expect(!Branch.reserves.fullTime());
    try testing.expect(Branch.marines.fullTime());
}
