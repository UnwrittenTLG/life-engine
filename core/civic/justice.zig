//! Offence, arrest, charge, plea, sentence and reentry. Modelled because
//! American life contains it, with every stage reversible or survivable and a
//! documented route back from each one.
//!
//! This is not a power fantasy and it is not the fast route to money. Crime
//! here has an expected value a player can read, and it is poor.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Offence = enum(u8) {
    none = 0,
    traffic,
    petty_theft,
    shoplifting,
    trespass,
    disorderly,
    possession,
    driving_impaired,
    theft,
    fraud,
    burglary,
    assault,
    distribution,
    robbery,

    pub const count: usize = 14;

    pub fn label(o: Offence) []const u8 {
        return switch (o) {
            .none => "nothing",
            .traffic => "a traffic offence",
            .petty_theft => "petty theft",
            .shoplifting => "shoplifting",
            .trespass => "trespass",
            .disorderly => "disorderly conduct",
            .possession => "possession",
            .driving_impaired => "driving while impaired",
            .theft => "theft",
            .fraud => "fraud",
            .burglary => "burglary",
            .assault => "assault",
            .distribution => "distribution",
            .robbery => "robbery",
        };
    }

    pub fn grade(o: Offence) Grade {
        return switch (o) {
            .none => .none,
            .traffic => .infraction,
            .petty_theft, .shoplifting, .trespass, .disorderly, .possession => .misdemeanour,
            .driving_impaired, .theft => .gross_misdemeanour,
            .fraud, .burglary, .assault, .distribution => .felony,
            .robbery => .serious_felony,
        };
    }

    /// What it is worth, for the offences that are about money. The point of
    /// stating it is that the expected value is poor once the odds below are
    /// applied.
    pub fn takeCents(o: Offence) Cents {
        return switch (o) {
            .petty_theft, .shoplifting => 12_000,
            .theft => 80_000,
            .fraud => 450_000,
            .burglary => 320_000,
            .robbery => 180_000,
            .distribution => 600_000,
            else => 0,
        };
    }

    /// The chance of being caught for one instance.
    pub fn clearanceRate(o: Offence) Fx {
        return switch (o) {
            .none => 0,
            .traffic => fixed.fromBps(1200),
            .shoplifting, .petty_theft => fixed.fromBps(2200),
            .trespass, .disorderly => fixed.fromBps(4000),
            .possession => fixed.fromBps(1800),
            .driving_impaired => fixed.fromBps(1500),
            .theft => fixed.fromBps(1400),
            .fraud => fixed.fromBps(1000),
            .burglary => fixed.fromBps(1300),
            .assault => fixed.fromBps(4600),
            .distribution => fixed.fromBps(2500),
            .robbery => fixed.fromBps(3000),
        };
    }
};

pub const Grade = enum(u8) {
    none = 0,
    infraction,
    misdemeanour,
    gross_misdemeanour,
    felony,
    serious_felony,

    pub fn label(g: Grade) []const u8 {
        return switch (g) {
            .none => "nothing",
            .infraction => "an infraction",
            .misdemeanour => "a misdemeanour",
            .gross_misdemeanour => "a gross misdemeanour",
            .felony => "a felony",
            .serious_felony => "a serious felony",
        };
    }

    /// The months a conviction typically carries, before any plea.
    pub fn typicalMonths(g: Grade) u16 {
        return switch (g) {
            .none, .infraction => 0,
            .misdemeanour => 3,
            .gross_misdemeanour => 11,
            .felony => 38,
            .serious_felony => 96,
        };
    }

    pub fn fineCents(g: Grade) Cents {
        return switch (g) {
            .none => 0,
            .infraction => 22_000,
            .misdemeanour => 75_000,
            .gross_misdemeanour => 180_000,
            .felony => 400_000,
            .serious_felony => 900_000,
        };
    }
};

pub const Stage = enum(u8) {
    none = 0,
    stopped,
    arrested,
    charged,
    awaiting_trial,
    plea_offered,
    convicted,
    acquitted,
    dismissed,
    sentenced,
    incarcerated,
    on_parole,
    on_probation,
    completed,
    expunged,

    pub fn label(s: Stage) []const u8 {
        return switch (s) {
            .none => "nothing",
            .stopped => "stopped",
            .arrested => "arrested",
            .charged => "charged",
            .awaiting_trial => "awaiting trial",
            .plea_offered => "a plea offered",
            .convicted => "convicted",
            .acquitted => "acquitted",
            .dismissed => "the case dismissed",
            .sentenced => "sentenced",
            .incarcerated => "incarcerated",
            .on_parole => "on parole",
            .on_probation => "on probation",
            .completed => "the sentence completed",
            .expunged => "the record sealed",
        };
    }

    /// Whether this stage still shows up to an employer or a landlord.
    pub fn showsOnRecord(s: Stage) bool {
        return switch (s) {
            .none, .acquitted, .dismissed, .expunged, .stopped => false,
            else => true,
        };
    }
};

/// Whether a person can afford their own lawyer, which changes the outcome
/// more than almost anything else in this module.
pub const Representation = enum(u8) {
    public_defender = 0,
    retained_counsel,
    none,

    pub fn label(r: Representation) []const u8 {
        return switch (r) {
            .public_defender => "a public defender",
            .retained_counsel => "a lawyer they paid for",
            .none => "nobody",
        };
    }

    /// Caseload is the honest reason this matters: a public defender carrying
    /// two hundred cases has hours for each one.
    pub fn effectiveness(r: Representation) Fx {
        return switch (r) {
            .public_defender => fixed.fromBps(4500),
            .retained_counsel => fixed.fromBps(8000),
            .none => fixed.fromBps(1500),
        };
    }

    pub fn costCents(r: Representation) Cents {
        return switch (r) {
            .public_defender => 5_000,
            .retained_counsel => 750_000,
            .none => 0,
        };
    }
};

pub const Case = struct {
    offence: Offence = .none,
    stage: Stage = .none,
    representation: Representation = .public_defender,
    /// Bail, which is the number that decides whether somebody waits for trial
    /// at home or in a cell, and which has nothing to do with guilt.
    bail_cents: Cents = 0,
    bail_posted: bool = false,
    /// Days held before trial, which costs jobs and housing whatever the
    /// verdict turns out to be.
    days_held: u16 = 0,
    sentence_months: u16 = 0,
    months_served: u16 = 0,
    fine_cents: Cents = 0,
    prior_convictions: u8 = 0,
};

pub fn bailFor(offence: Offence, priors: u8) Cents {
    const base: Cents = switch (offence.grade()) {
        .none, .infraction => 0,
        .misdemeanour => 100_000,
        .gross_misdemeanour => 350_000,
        .felony => 1_500_000,
        .serious_felony => 5_000_000,
    };
    return base + @divTrunc(base, 2) * @as(Cents, @min(priors, 4));
}

/// The plea. Most cases end here rather than at a trial, and the offer is
/// better when the case is weaker and worse when the person cannot wait.
pub const Plea = struct {
    offered: bool = false,
    months: u16 = 0,
    fine_cents: Cents = 0,
    /// A plea to a lesser grade, which is what keeps a felony off a record.
    reduced_to: Grade = .none,
};

pub fn pleaOffer(case: Case, evidence_strength: Fx, seed: u64, subject: u64, tick: u64) Plea {
    const grade = case.offence.grade();
    if (grade == .none or grade == .infraction) return .{};

    const h = rng.derive(seed, subject, tick, .household_event);
    // A weak case and good representation buy a reduction; being held while
    // waiting pushes a person to take whatever is offered.
    const leverage = fixed.unit(
        fixed.mul(fixed.one - evidence_strength, fixed.fromBps(5000)) +
            fixed.mul(case.representation.effectiveness(), fixed.fromBps(5000)),
    );

    const reduced: Grade = if (leverage > fixed.fromBps(6000) and grade != .misdemeanour)
        @enumFromInt(@intFromEnum(grade) - 1)
    else
        grade;

    const months_full: u32 = reduced.typicalMonths();
    const discount = fixed.unit(fixed.fromBps(3000) + fixed.mul(leverage, fixed.fromBps(4000)));
    const months: u16 = @intCast(months_full - @divTrunc(months_full * @as(u32, @intCast(fixed.toBps(discount))), 10_000));

    return .{
        .offered = rng.chance(h, fixed.fromBps(9000)),
        .months = months,
        .fine_cents = reduced.fineCents(),
        .reduced_to = reduced,
    };
}

/// The trial, for the cases that go to one. Evidence and representation, with
/// a seeded term, because a jury is not a formula.
pub fn tryCase(case: Case, evidence_strength: Fx, seed: u64, subject: u64, tick: u64) Stage {
    const h = rng.derive(seed, subject, tick, .household_event);
    const defence = case.representation.effectiveness();
    const conviction_odds = fixed.unit(
        fixed.mul(evidence_strength, fixed.fromBps(7000)) +
            fixed.fromBps(2000) -
            fixed.mul(defence, fixed.fromBps(3500)),
    );
    if (rng.chance(h, conviction_odds)) return .convicted;
    return if (rng.chance(rng.stream(h, 1), fixed.fromBps(4000))) .dismissed else .acquitted;
}

/// Inside: the routine, the programmes, and the fact that education and work
/// are available and are what parole reads.
pub const Programme = enum(u8) {
    none = 0,
    education,
    vocational,
    treatment,
    work_release,
    counselling,

    pub fn label(p: Programme) []const u8 {
        return switch (p) {
            .none => "nothing",
            .education => "classes",
            .vocational => "a trade programme",
            .treatment => "a treatment programme",
            .work_release => "work release",
            .counselling => "counselling",
        };
    }

    /// What taking it is worth at a parole hearing.
    pub fn paroleWeight(p: Programme) Fx {
        return switch (p) {
            .none => 0,
            .education => fixed.fromBps(6000),
            .vocational => fixed.fromBps(6500),
            .treatment => fixed.fromBps(7000),
            .work_release => fixed.fromBps(5000),
            .counselling => fixed.fromBps(4500),
        };
    }
};

pub fn paroleGranted(
    case: Case,
    programmes_taken: u8,
    conduct: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    // Eligible after a share of the sentence, which is the usual rule.
    if (case.months_served * 100 < case.sentence_months * 50) return false;
    const h = rng.derive(seed, subject, tick, .household_event);
    const effort = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(programmes_taken, 4))), fixed.fromInt(4)));
    const odds = fixed.unit(
        fixed.mul(conduct, fixed.fromBps(4500)) +
            fixed.mul(effort, fixed.fromBps(3500)) +
            fixed.fromBps(1000),
    );
    return rng.chance(h, odds);
}

/// Reentry. The hardest part and the part other simulations leave out: an
/// address, a document, a job that will take a record, and the programmes that
/// exist to bridge all three.
pub const ReentryRoute = enum(u8) {
    reentry_programme = 0,
    employer_who_hires_records,
    trade_learned_inside,
    education_finished_inside,
    family_housing,
    transitional_housing,
    expungement,
    certificate_of_relief,

    pub const count: usize = 8;

    pub fn label(r: ReentryRoute) []const u8 {
        return switch (r) {
            .reentry_programme => "a reentry programme",
            .employer_who_hires_records => "an employer who hires with a record",
            .trade_learned_inside => "a trade learned inside",
            .education_finished_inside => "an education finished inside",
            .family_housing => "family with a spare room",
            .transitional_housing => "transitional housing",
            .expungement => "the record expunged",
            .certificate_of_relief => "a certificate of relief",
        };
    }
};

/// Which routes are open. Never empty, which is the rule the whole adversity
/// policy turns on.
pub fn reentryRoutes(grade: Grade, region_id: u16, out: []ReentryRoute) usize {
    var n: usize = 0;
    const always = [_]ReentryRoute{
        .reentry_programme,
        .employer_who_hires_records,
        .trade_learned_inside,
        .education_finished_inside,
        .transitional_housing,
    };
    for (always) |route| {
        if (n < out.len) {
            out[n] = route;
            n += 1;
        }
    }
    if (n < out.len) {
        out[n] = .family_housing;
        n += 1;
    }
    // Expungement depends on the grade and on where they are, which is the
    // honest part: it is not available everywhere for everything.
    const expungeable = grade != .serious_felony and (region_id != 0 or grade != .felony);
    if (expungeable and n < out.len) {
        out[n] = .expungement;
        n += 1;
    } else if (n < out.len) {
        out[n] = .certificate_of_relief;
        n += 1;
    }
    return n;
}

/// Whether a record can be sealed yet. Years clean since completion, by grade.
pub fn expungementEligible(grade: Grade, years_since_completion: u16, further_offences: u8) bool {
    if (further_offences > 0) return false;
    return switch (grade) {
        .none, .infraction => true,
        .misdemeanour => years_since_completion >= 3,
        .gross_misdemeanour => years_since_completion >= 5,
        .felony => years_since_completion >= 10,
        .serious_felony => false,
    };
}

/// What crime is actually worth, so a player can see that it is a poor trade.
/// Expected value of one instance: the take, less the odds of being caught
/// times what a conviction costs.
pub fn expectedValueCents(offence: Offence) Cents {
    const take = offence.takeCents();
    const caught = fixed.toBps(offence.clearanceRate());
    const grade = offence.grade();
    // The cost of a conviction: the fine, the lost wages while held or inside,
    // and the wage penalty a record carries afterwards.
    const lost_wages: Cents = @as(Cents, grade.typicalMonths()) * 280_000;
    const record_cost: Cents = switch (grade) {
        .none, .infraction => 0,
        .misdemeanour => 400_000,
        .gross_misdemeanour => 900_000,
        .felony => 4_000_000,
        .serious_felony => 9_000_000,
    };
    const cost = grade.fineCents() + lost_wages + record_cost;
    return take - @divTrunc(cost * @as(Cents, caught), 10_000);
}

const testing = std.testing;

test "every offence and stage is named and graded" {
    inline for (0..Offence.count) |i| {
        const offence: Offence = @enumFromInt(i);
        try testing.expect(offence.label().len > 0);
        if (offence != .none) try testing.expect(offence.grade() != .none);
    }
    inline for (0..15) |i| {
        const stage: Stage = @enumFromInt(i);
        try testing.expect(stage.label().len > 0);
    }
}

test "crime does not pay" {
    // Every acquisitive offence in the catalogue has a negative expected
    // value. If one ever goes positive, the simulation has become a game about
    // crime, which is explicitly not the product.
    inline for (0..Offence.count) |i| {
        const offence: Offence = @enumFromInt(i);
        if (offence.takeCents() > 0) {
            try testing.expect(expectedValueCents(offence) < 0);
        }
    }
}

test "an acquittal and a dismissal leave no record" {
    try testing.expect(!Stage.acquitted.showsOnRecord());
    try testing.expect(!Stage.dismissed.showsOnRecord());
    try testing.expect(!Stage.expunged.showsOnRecord());
    try testing.expect(Stage.convicted.showsOnRecord());
    try testing.expect(Stage.on_probation.showsOnRecord());
}

test "bail rises with the grade and with priors" {
    try testing.expectEqual(@as(Cents, 0), bailFor(.traffic, 0));
    try testing.expect(bailFor(.robbery, 0) > bailFor(.shoplifting, 0));
    try testing.expect(bailFor(.theft, 3) > bailFor(.theft, 0));
}

test "representation changes the outcome more than almost anything" {
    const case_paid: Case = .{ .offence = .theft, .representation = .retained_counsel };
    const case_public: Case = .{ .offence = .theft, .representation = .public_defender };

    var paid_convictions: u32 = 0;
    var public_convictions: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (tryCase(case_paid, fixed.fromBps(6000), 5, trial, 1) == .convicted) paid_convictions += 1;
        if (tryCase(case_public, fixed.fromBps(6000), 5, trial, 1) == .convicted) public_convictions += 1;
    }
    try testing.expect(public_convictions > paid_convictions);
    try testing.expect(Representation.retained_counsel.costCents() > Representation.public_defender.costCents());
}

test "a plea reduces the grade when the case is weak" {
    const strong_case: Case = .{ .offence = .burglary, .representation = .public_defender };
    const weak_case: Case = .{ .offence = .burglary, .representation = .retained_counsel };

    const strong = pleaOffer(strong_case, fixed.one, 1, 1, 1);
    const weak = pleaOffer(weak_case, fixed.fromBps(1000), 1, 1, 1);
    try testing.expect(@intFromEnum(weak.reduced_to) < @intFromEnum(strong.reduced_to));
    try testing.expect(weak.months <= strong.months);
}

test "parole needs time served and reads what was done inside" {
    const early: Case = .{ .sentence_months = 48, .months_served = 6 };
    try testing.expect(!paroleGranted(early, 4, fixed.one, 1, 1, 1));

    const eligible: Case = .{ .sentence_months = 48, .months_served = 30 };
    var with_programmes: u32 = 0;
    var without: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (paroleGranted(eligible, 4, fixed.fromBps(8000), 3, trial, 1)) with_programmes += 1;
        if (paroleGranted(eligible, 0, fixed.fromBps(8000), 3, trial, 1)) without += 1;
    }
    try testing.expect(with_programmes > without);
    try testing.expect(without > 0);
}

test "every grade has reentry routes and none of them is empty" {
    inline for (0..6) |i| {
        const grade: Grade = @enumFromInt(i);
        var region: u16 = 0;
        while (region < 4) : (region += 1) {
            var out: [8]ReentryRoute = undefined;
            const n = reentryRoutes(grade, region, &out);
            try testing.expect(n >= 5);
            for (out[0..n]) |route| try testing.expect(route.label().len > 0);
        }
    }
}

test "a record can be sealed except at the top of the grades" {
    try testing.expect(expungementEligible(.misdemeanour, 3, 0));
    try testing.expect(!expungementEligible(.misdemeanour, 1, 0));
    try testing.expect(!expungementEligible(.misdemeanour, 10, 1));
    try testing.expect(expungementEligible(.felony, 10, 0));
    try testing.expect(!expungementEligible(.serious_felony, 40, 0));

    // And where sealing is closed, a certificate of relief is open instead, so
    // the route is never nothing.
    var out: [8]ReentryRoute = undefined;
    const n = reentryRoutes(.serious_felony, 0, &out);
    var found = false;
    for (out[0..n]) |route| {
        if (route == .certificate_of_relief) found = true;
    }
    try testing.expect(found);
}

test "programmes inside are worth something at the hearing" {
    inline for (0..6) |i| {
        const programme: Programme = @enumFromInt(i);
        try testing.expect(programme.label().len > 0);
    }
    try testing.expect(Programme.treatment.paroleWeight() > Programme.none.paroleWeight());
}
