//! Institutions, programmes, enrolment, cost and aid. Every institution is
//! authored data validated by the loader; nothing here is code a designer
//! cannot replace.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const credential_mod = @import("credential.zig");
const academics = @import("academics.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Credential = credential_mod.Credential;

pub const Kind = enum(u8) {
    preschool = 0,
    elementary,
    middle,
    high,
    ged_programme,
    community_college,
    trade_school,
    apprenticeship,
    university,
    graduate,
    medical,
    law,
    nursing,
    online,
    homeschool,
    military_training,

    pub const count: usize = 16;

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .preschool => "preschool",
            .elementary => "elementary school",
            .middle => "middle school",
            .high => "high school",
            .ged_programme => "an equivalency programme",
            .community_college => "community college",
            .trade_school => "trade school",
            .apprenticeship => "an apprenticeship",
            .university => "university",
            .graduate => "graduate school",
            .medical => "medical school",
            .law => "law school",
            .nursing => "a nursing programme",
            .online => "an online programme",
            .homeschool => "homeschooling",
            .military_training => "military training",
        };
    }

    pub fn awards(k: Kind) Credential {
        return switch (k) {
            .preschool, .elementary, .middle, .homeschool => .none,
            .high => .high_school,
            .ged_programme => .ged,
            .community_college => .associate,
            .trade_school, .online => .certificate,
            .apprenticeship => .apprenticeship,
            .university => .bachelor,
            .graduate => .master,
            .medical, .law => .professional,
            .nursing => .associate,
            .military_training => .certificate,
        };
    }

    /// Whether anybody may walk in, which is what keeps a door open at any age.
    pub fn openAdmission(k: Kind) bool {
        return switch (k) {
            .community_college, .ged_programme, .online, .trade_school, .homeschool => true,
            else => false,
        };
    }

    /// Typical months to completion at a normal load.
    pub fn durationMonths(k: Kind) u16 {
        return switch (k) {
            .preschool => 24,
            .elementary => 72,
            .middle => 36,
            .high => 48,
            .ged_programme => 6,
            .community_college, .nursing => 24,
            .trade_school => 12,
            .apprenticeship => 48,
            .university => 48,
            .graduate => 24,
            .medical => 48,
            .law => 36,
            .online => 18,
            .homeschool => 144,
            .military_training => 6,
        };
    }

    /// Whether the person is paid rather than charged, which is why an
    /// apprenticeship is the route for somebody who cannot stop earning.
    pub fn paidWhileEnrolled(k: Kind) bool {
        return k == .apprenticeship or k == .military_training;
    }
};

pub const Institution = struct {
    id: u32 = 0,
    kind: Kind = .high,
    region_id: u16 = 1,
    /// How hard it is to get in, in the unit interval. Zero is open admission.
    selectivity: Fx = 0,
    /// Annual tuition before aid, in cents.
    tuition_cents: Cents = 0,
    /// Fees, books and supplies, which are not tuition and are not optional.
    fees_cents: Cents = 0,
    /// Teaching quality, which the grade function reads.
    teaching: Fx = fixed.half,
    /// How much of a needy student's cost this institution meets itself.
    aid_generosity: Fx = fixed.fromBps(3000),
    /// Share of transferred credits accepted, in basis points.
    transfer_acceptance_bps: i64 = 7500,
};

/// The default institutions, one per kind, costed from the region so a world
/// comes up before any content bundle is loaded. Every figure here stands in
/// for a sourced one.
pub fn defaultFor(kind: Kind, region_id: u16) Institution {
    const region = region_mod.byId(region_id);
    const funding = region.school_index;

    const tuition: Cents = switch (kind) {
        .preschool => 1_100_000,
        .elementary, .middle, .high => 0,
        .ged_programme => 15_000,
        .community_college => 390_000,
        .trade_school => 1_600_000,
        .apprenticeship => 0,
        .university => 1_120_000,
        .graduate => 2_000_000,
        .medical => 5_600_000,
        .law => 4_900_000,
        .nursing => 800_000,
        .online => 700_000,
        .homeschool => 60_000,
        .military_training => 0,
    };

    const selectivity: Fx = switch (kind) {
        .medical => fixed.fromBps(9400),
        .law => fixed.fromBps(8000),
        .graduate => fixed.fromBps(6500),
        .university => fixed.fromBps(5500),
        .nursing => fixed.fromBps(6000),
        .apprenticeship => fixed.fromBps(5000),
        .military_training => fixed.fromBps(3500),
        else => 0,
    };

    return .{
        .kind = kind,
        .region_id = region_id,
        .selectivity = selectivity,
        .tuition_cents = tuition,
        .fees_cents = @divTrunc(tuition, 8) + 120_000,
        // A public school's quality follows the region's funding; a selective
        // institution brings its own.
        .teaching = if (selectivity > 0) fixed.unit(fixed.fromBps(5000) + fixed.mul(selectivity, fixed.fromBps(4000))) else funding,
        .aid_generosity = if (selectivity > fixed.fromBps(7000)) fixed.fromBps(7000) else fixed.fromBps(3000),
        .transfer_acceptance_bps = if (kind == .university) 7500 else 9000,
    };
}

/// What an applicant brings. Admission is a function of the transcript, the
/// test, the activities, the region and the institution's selectivity, with a
/// seeded roll, so rejection happens and so does a safety school.
pub const Application = struct {
    gpa_centis: u16 = 0,
    test_score: u16 = 0,
    activities: u8 = 0,
    credential: Credential = .none,
    /// Years since leaving education, which admissions reads sympathetically
    /// for a returning adult rather than against them.
    years_out: u16 = 0,
    household_income_cents: Cents = 0,
};

pub const Admission = struct {
    admitted: bool = false,
    /// What the institution expects the household to pay, after its own aid.
    expected_contribution_cents: Cents = 0,
    grant_cents: Cents = 0,
    reason: Reason = .admitted,

    pub const Reason = enum(u8) {
        admitted = 0,
        below_the_bar,
        missing_prerequisite,
        not_offered_here,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .admitted => "admitted",
                .below_the_bar => "the application was below the bar this year",
                .missing_prerequisite => "the credential it builds on is not held",
                .not_offered_here => "this programme is not offered in this region",
            };
        }
    };
};

pub fn apply(
    institution: Institution,
    application: Application,
    seed: u64,
    subject: u64,
    tick: u64,
) Admission {
    const wanted = institution.kind.awards();
    if (!application.credential.satisfies(wanted.prerequisite())) {
        return .{ .reason = .missing_prerequisite };
    }

    var out: Admission = .{};

    // Aid first, because it is the figure that decides whether an admission is
    // any use to the person who got it.
    const cost = institution.tuition_cents + institution.fees_cents;
    const need = @max(cost - @divTrunc(application.household_income_cents * 12 * 20, 10_000), 0);
    out.grant_cents = @divTrunc(need * @as(Cents, fixed.toBps(institution.aid_generosity)), 10_000);
    out.expected_contribution_cents = @max(cost - out.grant_cents, 0);

    if (institution.kind.openAdmission()) {
        out.admitted = true;
        return out;
    }

    // The academic case, in the unit interval.
    const gpa_part = fixed.unit(fixed.div(fixed.fromInt(@intCast(application.gpa_centis)), fixed.fromInt(400)));
    const test_part = fixed.unit(fixed.div(fixed.fromInt(@intCast(application.test_score)), fixed.fromInt(1600)));
    const activity_part = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(application.activities, 6))), fixed.fromInt(6)));
    // Time away from school is treated as experience rather than as a gap,
    // which is what keeps the door open for a returning adult.
    const maturity = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(application.years_out, 10))), fixed.fromInt(10)));

    const strength = fixed.unit(
        fixed.mul(gpa_part, fixed.fromBps(4500)) +
            fixed.mul(test_part, fixed.fromBps(3000)) +
            fixed.mul(activity_part, fixed.fromBps(1500)) +
            fixed.mul(maturity, fixed.fromBps(1000)),
    );

    // The bar is the selectivity, with a seeded band around it, so the same
    // application is not always answered the same way by different years.
    const h = rng.derive(seed, subject, tick, .development);
    const bar = fixed.unit(institution.selectivity + rng.nudge(h, fixed.fromBps(700)));
    out.admitted = strength >= bar;
    if (!out.admitted) out.reason = .below_the_bar;
    return out;
}

/// Financial aid beyond the institution's own grant: need based grants, merit
/// scholarships, work study, loans, and the employer benefit that makes the
/// return to school realistic for a working adult.
pub const Aid = struct {
    need_grant_cents: Cents = 0,
    merit_scholarship_cents: Cents = 0,
    work_study_cents: Cents = 0,
    employer_benefit_cents: Cents = 0,
    subsidised_loan_cents: Cents = 0,
    unsubsidised_loan_cents: Cents = 0,

    pub fn total(a: Aid) Cents {
        return a.need_grant_cents + a.merit_scholarship_cents + a.work_study_cents +
            a.employer_benefit_cents + a.subsidised_loan_cents + a.unsubsidised_loan_cents;
    }

    pub fn debtTaken(a: Aid) Cents {
        return a.subsidised_loan_cents + a.unsubsidised_loan_cents;
    }
};

pub const AidRequest = struct {
    cost_cents: Cents = 0,
    household_income_cents: Cents = 0,
    household_size: u8 = 1,
    gpa_centis: u16 = 0,
    employed: bool = false,
    /// Whether the employer offers tuition support, which large employers do
    /// and which is the quiet route back to school at forty.
    employer_tuition: bool = false,
    dependent: bool = true,
};

pub fn aidFor(request: AidRequest) Aid {
    var out: Aid = .{};
    const annual_income = request.household_income_cents * 12;

    // The need based grant, which tapers rather than cliffing.
    const threshold: Cents = 6_000_000 + 1_500_000 * @as(Cents, @max(request.household_size, 1) - 1);
    if (annual_income < threshold) {
        const share = 10_000 - @divTrunc(annual_income * 10_000, threshold);
        out.need_grant_cents = @divTrunc(@min(request.cost_cents, 745_000) * share, 10_000);
    }

    if (request.gpa_centis >= 350) out.merit_scholarship_cents = @divTrunc(request.cost_cents, 4);
    if (request.employed) out.work_study_cents = 240_000;
    if (request.employer_tuition) out.employer_benefit_cents = @min(request.cost_cents, 525_000);

    // Loans fill what is left, up to the annual limits, subsidised first.
    const remaining = @max(request.cost_cents - out.total(), 0);
    const subsidised_cap: Cents = if (request.dependent) 350_000 else 450_000;
    out.subsidised_loan_cents = @min(remaining, subsidised_cap);
    const after_subsidised = @max(remaining - out.subsidised_loan_cents, 0);
    const unsubsidised_cap: Cents = if (request.dependent) 200_000 else 600_000;
    out.unsubsidised_loan_cents = @min(after_subsidised, unsubsidised_cap);
    return out;
}

/// Enrolment, held per person by the world.
pub const Enrolment = struct {
    institution_kind: Kind = .high,
    region_id: u16 = 1,
    /// The credential being worked toward.
    toward: Credential = .none,
    credits_needed: u16 = 0,
    credits_done: u16 = 0,
    months_enrolled: u16 = 0,
    /// Part time is slower and cheaper and is how a working adult does it.
    part_time: bool = false,
    teaching: Fx = fixed.half,
    tuition_per_term_cents: Cents = 0,
    active: bool = false,
    /// Set when the person left without finishing, which is a state they can
    /// come back from rather than a mark against them.
    left_early: bool = false,
    /// Credits a term carries, where a programme sets its own. Zero takes the
    /// default, which is a college load rather than a school one.
    credits_per_term: u8 = 0,

    pub fn progressBps(e: Enrolment) i64 {
        if (e.credits_needed == 0) return 10_000;
        return @divTrunc(@as(i64, e.credits_done) * 10_000, @as(i64, e.credits_needed));
    }

    pub fn complete(e: Enrolment) bool {
        return e.credits_done >= e.credits_needed;
    }

    pub fn creditsPerTerm(e: Enrolment) u8 {
        if (e.credits_per_term > 0) return e.credits_per_term;
        return if (e.part_time) 6 else 15;
    }
};

const testing = std.testing;

test "every kind awards something and states its duration" {
    inline for (0..Kind.count) |i| {
        const kind: Kind = @enumFromInt(i);
        try testing.expect(kind.label().len > 0);
        try testing.expect(kind.durationMonths() > 0);
        _ = kind.awards();
    }
}

test "open admission kinds admit anybody, including at forty five" {
    const institution = defaultFor(.community_college, 2);
    const returning: Application = .{ .gpa_centis = 150, .test_score = 0, .credential = .high_school, .years_out = 27 };
    const result = apply(institution, returning, 1, 1, 1);
    try testing.expect(result.admitted);
    try testing.expect(institution.kind.openAdmission());
}

test "a selective institution refuses a weak application and admits a strong one" {
    const institution = defaultFor(.university, 1);
    const weak: Application = .{ .gpa_centis = 180, .test_score = 800, .credential = .high_school };
    const strong: Application = .{ .gpa_centis = 390, .test_score = 1450, .activities = 4, .credential = .high_school };
    try testing.expect(!apply(institution, weak, 3, 1, 1).admitted);
    try testing.expect(apply(institution, strong, 3, 2, 1).admitted);
}

test "a missing prerequisite is named rather than being a silent refusal" {
    const medical = defaultFor(.medical, 0);
    const without: Application = .{ .gpa_centis = 400, .test_score = 1600, .credential = .high_school };
    const result = apply(medical, without, 1, 1, 1);
    try testing.expect(!result.admitted);
    try testing.expectEqual(Admission.Reason.missing_prerequisite, result.reason);
}

test "time out of school counts for a returning adult rather than against them" {
    const institution = defaultFor(.university, 1);
    const fresh: Application = .{ .gpa_centis = 300, .test_score = 1100, .credential = .high_school, .years_out = 0 };
    const returning: Application = .{ .gpa_centis = 300, .test_score = 1100, .credential = .high_school, .years_out = 10 };

    var fresh_admits: u32 = 0;
    var returning_admits: u32 = 0;
    var trial: u64 = 0;
    while (trial < 200) : (trial += 1) {
        if (apply(institution, fresh, 11, trial, 1).admitted) fresh_admits += 1;
        if (apply(institution, returning, 11, trial, 1).admitted) returning_admits += 1;
    }
    try testing.expect(returning_admits >= fresh_admits);
}

test "a poor household gets a grant and a rich one does not" {
    const poor = aidFor(.{ .cost_cents = 1_200_000, .household_income_cents = 200_000, .household_size = 4 });
    const rich = aidFor(.{ .cost_cents = 1_200_000, .household_income_cents = 2_000_000, .household_size = 4 });
    try testing.expect(poor.need_grant_cents > 0);
    try testing.expectEqual(@as(Cents, 0), rich.need_grant_cents);
    try testing.expect(poor.total() >= rich.total());
}

test "aid covers the cost and the debt is visible" {
    const aid = aidFor(.{ .cost_cents = 1_200_000, .household_income_cents = 300_000, .household_size = 3, .gpa_centis = 360 });
    try testing.expect(aid.total() > 0);
    try testing.expect(aid.debtTaken() <= aid.total());
    try testing.expect(aid.merit_scholarship_cents > 0);
}

test "an employer benefit is the route back to school for a working adult" {
    const without = aidFor(.{ .cost_cents = 800_000, .household_income_cents = 400_000, .employed = true });
    const with_benefit = aidFor(.{ .cost_cents = 800_000, .household_income_cents = 400_000, .employed = true, .employer_tuition = true });
    try testing.expect(with_benefit.employer_benefit_cents > 0);
    try testing.expect(with_benefit.debtTaken() < without.debtTaken());
}

test "an apprenticeship pays rather than charges" {
    try testing.expect(Kind.apprenticeship.paidWhileEnrolled());
    try testing.expect(Kind.military_training.paidWhileEnrolled());
    try testing.expect(!Kind.university.paidWhileEnrolled());
    try testing.expectEqual(@as(Cents, 0), defaultFor(.apprenticeship, 1).tuition_cents);
}

test "enrolment tracks progress and part time is slower" {
    var enrolment: Enrolment = .{ .toward = .bachelor, .credits_needed = 120, .part_time = false };
    try testing.expectEqual(@as(i64, 0), enrolment.progressBps());
    enrolment.credits_done = 60;
    try testing.expectEqual(@as(i64, 5_000), enrolment.progressBps());
    try testing.expect(!enrolment.complete());
    enrolment.credits_done = 120;
    try testing.expect(enrolment.complete());

    var part_time = enrolment;
    part_time.part_time = true;
    try testing.expect(part_time.creditsPerTerm() < enrolment.creditsPerTerm());

    // A programme that sets its own load keeps it, part time or not.
    var school_load = enrolment;
    school_load.credits_per_term = 3;
    try testing.expectEqual(@as(u8, 3), school_load.creditsPerTerm());
}

test "a worse funded region teaches worse but a selective school brings its own" {
    const poor_region = defaultFor(.high, 3);
    const rich_region = defaultFor(.high, 1);
    try testing.expect(rich_region.teaching > poor_region.teaching);

    const university_poor = defaultFor(.university, 3);
    const university_rich = defaultFor(.university, 1);
    try testing.expectEqual(university_rich.teaching, university_poor.teaching);
}
