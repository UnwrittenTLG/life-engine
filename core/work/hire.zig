//! Getting the job: the search, the application, the automated screen, the
//! interview, the offer, the negotiation and the first day.
//!
//! The silent rejection is modelled deliberately. Most applications are never
//! answered, and a simulation that always replies would be lying about the
//! thing every applicant actually experiences.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const traits_mod = @import("../person/traits.zig");
const career = @import("career.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

/// How the opening was found. A referral materially changes the outcome, which
/// is how the social system pays off economically.
pub const Channel = enum(u8) {
    job_board = 0,
    store_sign,
    referral,
    recruiter,
    walk_in,
    rehire,
    programme,

    pub fn label(c: Channel) []const u8 {
        return switch (c) {
            .job_board => "a job board",
            .store_sign => "a sign in the window",
            .referral => "somebody who works there",
            .recruiter => "a recruiter",
            .walk_in => "walking in",
            .rehire => "a former employer",
            .programme => "a workforce programme",
        };
    }

    /// What the channel is worth, in the unit interval, before anything about
    /// the candidate is read.
    pub fn strength(c: Channel) Fx {
        return switch (c) {
            .job_board => fixed.fromBps(1500),
            .store_sign => fixed.fromBps(4000),
            .referral => fixed.fromBps(7500),
            .recruiter => fixed.fromBps(6000),
            .walk_in => fixed.fromBps(3000),
            .rehire => fixed.fromBps(8000),
            .programme => fixed.fromBps(5500),
        };
    }
};

pub const Stage = enum(u8) {
    searching = 0,
    applied,
    screened_out,
    interview_offered,
    interviewed,
    offered,
    rejected,
    accepted,
    onboarding,
    employed,
    withdrew,

    pub fn label(s: Stage) []const u8 {
        return switch (s) {
            .searching => "searching",
            .applied => "applied",
            .screened_out => "screened out",
            .interview_offered => "an interview offered",
            .interviewed => "interviewed",
            .offered => "an offer made",
            .rejected => "rejected",
            .accepted => "accepted",
            .onboarding => "onboarding",
            .employed => "employed",
            .withdrew => "withdrew",
        };
    }

    pub fn finished(s: Stage) bool {
        return s == .employed or s == .rejected or s == .screened_out or s == .withdrew;
    }
};

pub const Application = struct {
    occupation_id: u16 = career.no_occupation,
    channel: Channel = .job_board,
    /// What the applicant committed to being available for, which the schedule
    /// system will hold them to.
    availability_hours: u8 = 40,
    availability_nights: bool = false,
    availability_weekends: bool = false,
    /// A reference inside the business, as a relationship closeness.
    inside_closeness: Fx = 0,
    stage: Stage = .searching,
    /// Days since it was submitted, which is how a silent rejection reads.
    days_waiting: u16 = 0,
};

/// The automated screen. Credential, licence, age, record and availability,
/// decided before any person reads it. This is the stage most applicants never
/// get past and never hear about.
pub fn screen(
    occupation: career.Occupation,
    candidate: career.Candidate,
    application: Application,
) bool {
    if (career.gapFor(occupation, candidate) != .none) return false;
    if (application.availability_hours + 8 < occupation.hours_per_week) return false;
    const needs_nights = occupation.shift == .overnight or occupation.shift == .rotating;
    if (needs_nights and !application.availability_nights) return false;
    return true;
}

/// Days an unanswered application waits before it is a refusal in all but
/// name. A host shows the state; the engine does not pretend a reply arrives.
pub const silence_days: u16 = 21;

pub fn silentlyRejected(application: Application) bool {
    return application.stage == .applied and application.days_waiting >= silence_days;
}

/// Whoever is doing the hiring. A person, with a mood and their own biases,
/// which is why the same candidate does not always get the same answer.
pub const Interviewer = struct {
    warmth: Fx = fixed.half,
    conscientiousness: Fx = fixed.half,
    mood: Fx = fixed.half,
    /// How much this person already knows the candidate.
    familiarity: Fx = 0,
    /// A bias the engine carries so discrimination can be modelled honestly as
    /// a worse outcome at a specific interaction with a specific actor.
    bias: Fx = 0,
};

pub const Interview = struct {
    /// How much the candidate prepared, in the unit interval.
    preparation: Fx = 0,
    /// Social aptitude, which is what an interview mostly reads.
    social: Fx = fixed.half,
    relevant_experience_months: u16 = 0,
    /// Needs and health arrive here: nobody interviews well on no sleep.
    composure: Fx = fixed.half,
    missed: bool = false,
};

pub const Result = struct {
    passed: bool = false,
    score: Fx = 0,
    /// Why, in terms a host can show without inventing anything.
    reason: Reason = .offered,

    pub const Reason = enum(u8) {
        offered = 0,
        missed_the_interview,
        underprepared,
        experience_too_thin,
        somebody_else_was_picked,
        the_room_went_badly,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .offered => "an offer",
                .missed_the_interview => "the interview was missed",
                .underprepared => "the preparation showed",
                .experience_too_thin => "the experience was too thin for this role",
                .somebody_else_was_picked => "somebody else was picked",
                .the_room_went_badly => "the room went badly",
            };
        }
    };
};

pub fn interview(
    occupation: career.Occupation,
    application: Application,
    candidate: Interview,
    interviewer: Interviewer,
    seed: u64,
    subject: u64,
    tick: u64,
) Result {
    if (candidate.missed) return .{ .reason = .missed_the_interview };

    const experience = fixed.unit(fixed.div(
        fixed.fromInt(@intCast(@min(candidate.relevant_experience_months, 120))),
        fixed.fromInt(120),
    ));

    var value = fixed.fromBps(2000);
    value += fixed.mul(candidate.preparation, fixed.fromBps(2500));
    value += fixed.mul(candidate.social, fixed.fromBps(2000));
    value += fixed.mul(experience, fixed.fromBps(2000));
    value += fixed.mul(candidate.composure, fixed.fromBps(1000));
    value += fixed.mul(application.channel.strength(), fixed.fromBps(1500));
    value += fixed.mul(application.inside_closeness, fixed.fromBps(1000));
    value += fixed.mul(interviewer.familiarity, fixed.fromBps(800));

    // The interviewer's own day, which the candidate has no control over.
    value += fixed.mul(interviewer.mood - fixed.half, fixed.fromBps(1200));
    value -= fixed.mul(interviewer.bias, fixed.fromBps(2500));

    const h = rng.derive(seed, subject, tick, .relation_response);
    value = fixed.unit(value + rng.nudge(h, fixed.fromBps(800)));

    // The bar rises with what the role pays and what it supervises.
    var bar = fixed.fromBps(4500);
    if (occupation.reports > 0) bar += fixed.fromBps(800);
    if (occupation.credential != .none) bar += fixed.fromBps(500);

    if (value >= bar) return .{ .passed = true, .score = value, .reason = .offered };

    const reason: Result.Reason = if (candidate.preparation < fixed.fromBps(2500))
        .underprepared
    else if (experience < fixed.fromBps(2000) and occupation.experience_months > 0)
        .experience_too_thin
    else if (value >= bar - fixed.fromBps(500))
        .somebody_else_was_picked
    else
        .the_room_went_badly;
    return .{ .score = value, .reason = reason };
}

pub const Offer = struct {
    occupation_id: u16 = career.no_occupation,
    monthly_wage_cents: Cents = 0,
    hours_per_week: u8 = 40,
    shift: career.Shift = .day,
    start_in_days: u16 = 7,
    health_insurance: bool = false,
    paid_leave_days: u8 = 0,
    /// Set when a negotiation went badly enough to lose the offer, which is a
    /// real risk and is why negotiating is a decision rather than free money.
    withdrawn: bool = false,
};

pub fn offerFor(
    occupation: career.Occupation,
    candidate: career.Candidate,
    result: Result,
    hours: u8,
) Offer {
    // The interview score shifts the opening wage a little, as it does in life.
    const performance = fixed.unit(fixed.fromBps(4000) + fixed.mul(result.score, fixed.fromBps(3000)));
    return .{
        .occupation_id = occupation.id,
        .monthly_wage_cents = career.monthlyWageCents(occupation, candidate, performance, hours),
        .hours_per_week = hours,
        .shift = occupation.shift,
        .health_insurance = occupation.health_insurance,
        .paid_leave_days = occupation.paid_leave_days,
    };
}

/// Asking for more. A real chance of a better number and a real chance of
/// losing the offer, which is what makes it a decision.
pub fn negotiate(
    offer: Offer,
    ask_bps: i64,
    candidate_leverage: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) Offer {
    var out = offer;
    const h = rng.derive(seed, subject, tick, .relation_response);
    const reasonable = ask_bps <= 1200;
    const chance_of_yes = fixed.unit(
        (if (reasonable) fixed.fromBps(5500) else fixed.fromBps(2000)) +
            fixed.mul(candidate_leverage, fixed.fromBps(3000)),
    );

    if (rng.chance(h, chance_of_yes)) {
        out.monthly_wage_cents += @divTrunc(offer.monthly_wage_cents * ask_bps, 10_000);
        return out;
    }

    // An unreasonable ask with no leverage can end it.
    if (!reasonable and candidate_leverage < fixed.fromBps(2500)) {
        if (rng.chance(rng.stream(h, 1), fixed.fromBps(2500))) out.withdrawn = true;
    }
    return out;
}

/// The first weeks: paperwork, orientation, training and a badge. Performance
/// starts low and climbs, which is why quitting in week three is a real
/// decision rather than a neutral one.
pub const Onboarding = struct {
    days_remaining: u16 = 14,
    training_done_bps: i64 = 0,

    pub fn advance(o: *Onboarding, days: u16) void {
        const moved = @min(days, o.days_remaining);
        o.days_remaining -= moved;
        o.training_done_bps = @min(o.training_done_bps + @as(i64, moved) * 700, 10_000);
    }

    pub fn complete(o: Onboarding) bool {
        return o.days_remaining == 0;
    }

    /// What a new hire can actually do, which the shift system reads.
    pub fn capability(o: Onboarding) Fx {
        return fixed.fromBps(@intCast(@min(3_000 + @divTrunc(o.training_done_bps * 7, 10), 10_000)));
    }
};

const testing = std.testing;

fn qualifiedFor(occupation: career.Occupation) career.Candidate {
    var candidate: career.Candidate = .{ .age_years = 30, .total_experience_months = 240, .family_experience_months = 240 };
    candidate.credential.award(.professional);
    candidate.credential.award(.doctorate);
    if (occupation.licence != .none) candidate.credential.grantLicence(occupation.licence);
    return candidate;
}

test "the screen reads the gap and the availability" {
    const stocker = career.byId(6).?;
    const candidate = qualifiedFor(stocker);

    // Nights are the job. Somebody who cannot work them is screened out before
    // a person ever reads the application.
    try testing.expect(!screen(stocker, candidate, .{ .availability_nights = false }));
    try testing.expect(screen(stocker, candidate, .{ .availability_nights = true }));

    // And part time availability does not fill a full time role.
    try testing.expect(!screen(stocker, candidate, .{ .availability_hours = 12, .availability_nights = true }));
}

test "an unanswered application becomes a refusal in all but name" {
    var application: Application = .{ .stage = .applied, .days_waiting = 5 };
    try testing.expect(!silentlyRejected(application));
    application.days_waiting = silence_days;
    try testing.expect(silentlyRejected(application));

    application.stage = .interview_offered;
    try testing.expect(!silentlyRejected(application));
}

test "a referral beats a job board for the same candidate" {
    const cashier = career.byId(3).?;
    const candidate: Interview = .{ .preparation = fixed.half, .social = fixed.half, .composure = fixed.half };

    var board_passes: u32 = 0;
    var referral_passes: u32 = 0;
    var trial: u64 = 0;
    while (trial < 300) : (trial += 1) {
        if (interview(cashier, .{ .channel = .job_board }, candidate, .{}, 7, trial, 1).passed) board_passes += 1;
        if (interview(cashier, .{ .channel = .referral, .inside_closeness = fixed.fromBps(7000) }, candidate, .{}, 7, trial, 1).passed) referral_passes += 1;
    }
    try testing.expect(referral_passes > board_passes);
}

test "a missed interview and an underprepared one are told apart" {
    const cashier = career.byId(3).?;
    const missed = interview(cashier, .{}, .{ .missed = true }, .{}, 1, 1, 1);
    try testing.expectEqual(Result.Reason.missed_the_interview, missed.reason);
    try testing.expect(!missed.passed);

    const unprepared = interview(cashier, .{}, .{ .preparation = 0, .social = fixed.fromBps(2000) }, .{}, 1, 2, 1);
    try testing.expectEqual(Result.Reason.underprepared, unprepared.reason);
}

test "preparation and composure carry an interview" {
    const cashier = career.byId(3).?;
    const ready: Interview = .{ .preparation = fixed.one, .social = fixed.fromBps(7000), .composure = fixed.one };
    const exhausted: Interview = .{ .preparation = fixed.one, .social = fixed.fromBps(7000), .composure = 0 };
    const ready_result = interview(cashier, .{ .channel = .walk_in }, ready, .{}, 5, 1, 1);
    const tired_result = interview(cashier, .{ .channel = .walk_in }, exhausted, .{}, 5, 1, 1);
    try testing.expect(ready_result.score > tired_result.score);
    try testing.expect(ready_result.passed);
}

test "an interviewer's bias is a worse outcome at one interaction" {
    const cashier = career.byId(3).?;
    const candidate: Interview = .{ .preparation = fixed.fromBps(7000), .social = fixed.fromBps(6000), .composure = fixed.fromBps(7000) };

    var fair_passes: u32 = 0;
    var biased_passes: u32 = 0;
    var trial: u64 = 0;
    while (trial < 300) : (trial += 1) {
        if (interview(cashier, .{ .channel = .walk_in }, candidate, .{}, 3, trial, 1).passed) fair_passes += 1;
        if (interview(cashier, .{ .channel = .walk_in }, candidate, .{ .bias = fixed.fromBps(8000) }, 3, trial, 1).passed) biased_passes += 1;
    }
    try testing.expect(fair_passes > biased_passes);
    // And the route around it stays open: another employer, another room.
    try testing.expect(biased_passes < fair_passes);
}

test "an offer carries the wage, the shift and the benefits" {
    const nurse = career.byId(41).?;
    const candidate = qualifiedFor(nurse);
    const result: Result = .{ .passed = true, .score = fixed.fromBps(7000) };
    const offer = offerFor(nurse, candidate, result, 40);
    try testing.expect(offer.monthly_wage_cents > 0);
    try testing.expect(offer.health_insurance);
    try testing.expectEqual(career.Shift.rotating, offer.shift);
}

test "negotiating can win more and can lose the offer" {
    const offer: Offer = .{ .monthly_wage_cents = 400_000 };

    var improved: u32 = 0;
    var withdrawn: u32 = 0;
    var trial: u64 = 0;
    while (trial < 400) : (trial += 1) {
        const modest = negotiate(offer, 800, fixed.half, 11, trial, 1);
        if (modest.monthly_wage_cents > offer.monthly_wage_cents) improved += 1;
        const greedy = negotiate(offer, 4000, 0, 11, trial, 2);
        if (greedy.withdrawn) withdrawn += 1;
    }
    try testing.expect(improved > 100);
    try testing.expect(withdrawn > 0);
}

test "onboarding takes time and a new hire starts weaker" {
    var onboarding: Onboarding = .{};
    const starting = onboarding.capability();
    try testing.expect(!onboarding.complete());
    onboarding.advance(14);
    try testing.expect(onboarding.complete());
    try testing.expect(onboarding.capability() > starting);
    try testing.expect(onboarding.capability() <= fixed.one);
}

test "every stage and channel has a name a host can show" {
    inline for (0..11) |i| {
        const stage: Stage = @enumFromInt(i);
        try testing.expect(stage.label().len > 0);
    }
    inline for (0..7) |i| {
        const channel: Channel = @enumFromInt(i);
        try testing.expect(channel.label().len > 0);
        try testing.expect(channel.strength() > 0);
    }
}
