//! Workplace culture as mechanics rather than flavour text. The schedule that
//! changes on you, the coworker who makes a bad job tolerable, the manager who
//! writes your review, the layoff that is not personal, and the promotion you
//! have to keep working through being refused.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const career = @import("career.zig");
const shift_mod = @import("shift.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;

/// What happens at work that is not the work. Each one is an event the world
/// turns into a relationship change, a memory, or both.
pub const Incident = enum(u8) {
    none = 0,
    schedule_changed,
    asked_to_cover,
    break_room_talk,
    running_joke,
    gossip,
    difficult_customer,
    manager_unfair,
    manager_fair,
    praised_publicly,
    blamed_publicly,
    overtime_offered,
    overtime_mandated,
    request_off_denied,
    promotion_refused,
    coworker_quit,
    coworker_hired,
    layoff_announced,
    transfer_offered,
    union_drive,
    safety_incident,
    discount_used,

    pub const count: usize = 22;

    pub fn label(i: Incident) []const u8 {
        return switch (i) {
            .none => "an ordinary shift",
            .schedule_changed => "the schedule changed after it was posted",
            .asked_to_cover => "asked to cover a call out",
            .break_room_talk => "a break room conversation",
            .running_joke => "a joke that stuck",
            .gossip => "something went round the floor",
            .difficult_customer => "a customer who would not be helped",
            .manager_unfair => "the manager was unfair",
            .manager_fair => "the manager was fair about something hard",
            .praised_publicly => "praised in front of the crew",
            .blamed_publicly => "blamed in front of the crew",
            .overtime_offered => "overtime offered",
            .overtime_mandated => "overtime mandated",
            .request_off_denied => "a request off denied",
            .promotion_refused => "a promotion refused",
            .coworker_quit => "a coworker quit",
            .coworker_hired => "somebody new started",
            .layoff_announced => "layoffs announced",
            .transfer_offered => "a transfer offered",
            .union_drive => "a union drive",
            .safety_incident => "a safety incident",
            .discount_used => "the discount came in useful",
        };
    }

    /// How good or bad it is for the person it happens to, in the unit
    /// interval where half is neutral.
    pub fn valence(i: Incident) Fx {
        return switch (i) {
            .none, .break_room_talk, .coworker_hired, .gossip => fixed.half,
            .running_joke, .manager_fair, .praised_publicly, .discount_used => fixed.fromBps(8000),
            .overtime_offered, .transfer_offered, .union_drive => fixed.fromBps(6000),
            .asked_to_cover, .schedule_changed => fixed.fromBps(3500),
            .difficult_customer, .coworker_quit => fixed.fromBps(3000),
            .manager_unfair, .request_off_denied, .overtime_mandated => fixed.fromBps(2000),
            .blamed_publicly, .promotion_refused, .safety_incident, .layoff_announced => fixed.fromBps(1500),
        };
    }

    /// Whether it moves a relationship with a specific coworker rather than
    /// with the job itself.
    pub fn isSocial(i: Incident) bool {
        return switch (i) {
            .break_room_talk, .running_joke, .gossip, .coworker_quit, .coworker_hired, .asked_to_cover => true,
            else => false,
        };
    }
};

/// The state of one workplace, which several people can share.
pub const Workplace = struct {
    /// How the crew is getting on, which the shift performance reads.
    morale: Fx = fixed.half,
    /// How much the manager is liked, which is not the same thing.
    manager_fairness: Fx = fixed.half,
    turnover_bps: i64 = 2000,
    /// Set when the business is cutting, which makes a layoff possible.
    under_pressure: bool = false,
    union_present: bool = false,
    /// How far a union drive has got, in the unit interval.
    organising: Fx = 0,
};

/// Picks what happens on a shift. One roll, weighted by the workplace and the
/// occupation, so a quiet job is mostly quiet and a hard one is not.
pub fn incidentFor(
    occupation: career.Occupation,
    workplace: Workplace,
    seed: u64,
    subject: u64,
    tick: u64,
) Incident {
    const h = rng.derive(seed, subject, tick, .household_event);

    // Most shifts are ordinary, which is the honest default.
    if (!rng.chance(h, fixed.fromBps(3500))) return .none;

    const pick = rng.below(rng.stream(h, 1), 100);
    const unfair = workplace.manager_fairness < fixed.fromBps(4000);
    const pressured = workplace.under_pressure;

    return switch (pick) {
        0...11 => .break_room_talk,
        12...18 => if (occupation.customer_facing) .difficult_customer else .safety_incident,
        19...25 => .asked_to_cover,
        26...32 => .schedule_changed,
        33...38 => .gossip,
        39...44 => .running_joke,
        45...50 => if (unfair) .manager_unfair else .manager_fair,
        51...55 => if (unfair) .request_off_denied else .praised_publicly,
        56...60 => if (pressured) .overtime_mandated else .overtime_offered,
        61...65 => if (unfair) .blamed_publicly else .discount_used,
        66...71 => .coworker_quit,
        72...77 => .coworker_hired,
        78...82 => if (pressured) .layoff_announced else .transfer_offered,
        83...87 => if (workplace.organising > 0 or unfair) .union_drive else .break_room_talk,
        88...93 => if (occupation.injury_rate > 0) .safety_incident else .break_room_talk,
        else => .none,
    };
}

/// Applying for the promotion. The interview is with somebody who already
/// knows you, which cuts both ways, and a refusal is something the person has
/// to keep working through rather than a door closing.
pub const PromotionBid = struct {
    target_occupation_id: u16 = career.no_occupation,
    months_in_role: u16 = 0,
    average_performance: Fx = fixed.half,
    manager_opinion: Fx = fixed.half,
    attendance_occurrences: u8 = 0,
    /// How many other people want it, which is the part nobody controls.
    other_candidates: u8 = 0,
};

pub const PromotionOutcome = struct {
    promoted: bool = false,
    reason: Reason = .promoted,
    /// What the person should work on, which is what makes a refusal usable.
    told_to_improve: Reason = .promoted,

    pub const Reason = enum(u8) {
        promoted = 0,
        not_long_enough,
        performance_not_there,
        attendance_in_the_way,
        manager_did_not_back_it,
        somebody_else_got_it,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .promoted => "promoted",
                .not_long_enough => "not long enough in the role",
                .performance_not_there => "the performance is not there yet",
                .attendance_in_the_way => "the attendance record is in the way",
                .manager_did_not_back_it => "the manager did not back it",
                .somebody_else_got_it => "somebody else got it",
            };
        }
    };
};

pub fn applyForPromotion(
    bid: PromotionBid,
    candidate: career.Candidate,
    seed: u64,
    subject: u64,
    tick: u64,
) PromotionOutcome {
    const target = career.byId(bid.target_occupation_id) orelse return .{ .reason = .somebody_else_got_it };
    const gap = career.gapFor(target, candidate);
    if (gap != .none) {
        return .{ .reason = switch (gap) {
            .needs_experience => .not_long_enough,
            else => .performance_not_there,
        } };
    }

    if (bid.months_in_role < 6) return .{ .reason = .not_long_enough, .told_to_improve = .not_long_enough };
    if (bid.attendance_occurrences >= 3) return .{ .reason = .attendance_in_the_way, .told_to_improve = .attendance_in_the_way };
    if (bid.average_performance < fixed.fromBps(5000)) return .{ .reason = .performance_not_there, .told_to_improve = .performance_not_there };
    if (bid.manager_opinion < fixed.fromBps(3500)) return .{ .reason = .manager_did_not_back_it, .told_to_improve = .manager_did_not_back_it };

    // Then it is the field. More candidates, longer odds, and nobody's fault.
    const strength = fixed.unit(
        fixed.mul(bid.average_performance, fixed.fromBps(6000)) +
            fixed.mul(bid.manager_opinion, fixed.fromBps(4000)),
    );
    const field = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(bid.other_candidates, 8))), fixed.fromInt(8)));
    const odds = fixed.unit(strength - fixed.mul(field, fixed.fromBps(4500)));

    const h = rng.derive(seed, subject, tick, .relation_response);
    if (rng.chance(h, odds)) return .{ .promoted = true };
    return .{ .reason = .somebody_else_got_it, .told_to_improve = .promoted };
}

/// Layoffs: a store level or company level event, not personal, with no
/// warning. Who goes is seniority and performance, and sometimes neither.
pub fn layoffSelects(
    months_in_role: u16,
    average_performance: Fx,
    workplace: Workplace,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (!workplace.under_pressure) return false;
    const seniority = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(months_in_role, 120))), fixed.fromInt(120)));
    const protection = fixed.unit(
        fixed.mul(seniority, fixed.fromBps(4500)) + fixed.mul(average_performance, fixed.fromBps(4000)),
    );
    const exposure = fixed.unit(fixed.one - protection);
    const h = rng.derive(seed, subject, tick, .household_event);
    return rng.chance(h, fixed.mul(exposure, fixed.fromBps(2500)));
}

/// Unionisation, where the region and the employer allow it. A modelled
/// process with real mechanics and no editorial: the engine reports what the
/// drive did and leaves the view of it to the player.
pub fn organiseStep(
    workplace: *Workplace,
    participating_share: Fx,
    employer_resistance: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (workplace.union_present) return false;
    const h = rng.derive(seed, subject, tick, .household_event);
    const momentum = fixed.mul(participating_share, fixed.fromBps(1500));
    const pushback = fixed.mul(employer_resistance, fixed.fromBps(1000));
    workplace.organising = fixed.unit(workplace.organising + momentum - pushback);
    if (workplace.organising >= fixed.fromBps(6000) and rng.chance(h, fixed.fromBps(3000))) {
        workplace.union_present = true;
        workplace.organising = 0;
        return true;
    }
    return false;
}

/// What a union changes, once it is there.
pub fn unionEffect(workplace: Workplace) struct { wage_bps: i64, discipline_protection: Fx, schedule_stability: Fx } {
    if (!workplace.union_present) return .{ .wage_bps = 0, .discipline_protection = 0, .schedule_stability = 0 };
    return .{ .wage_bps = 1_100, .discipline_protection = fixed.fromBps(6000), .schedule_stability = fixed.fromBps(5500) };
}

/// Workplace romance between consenting adults, with a policy, and with
/// consequences when it ends. The age and kinship rules are the relationship
/// system's and are not reachable from here.
pub const RomancePolicy = enum(u8) {
    permitted = 0,
    disclosure_required,
    forbidden_across_reporting_line,

    pub fn label(p: RomancePolicy) []const u8 {
        return switch (p) {
            .permitted => "permitted",
            .disclosure_required => "permitted if disclosed",
            .forbidden_across_reporting_line => "not permitted across a reporting line",
        };
    }
};

pub fn romanceAllowedAtWork(policy: RomancePolicy, one_supervises_the_other: bool, disclosed: bool) bool {
    return switch (policy) {
        .permitted => true,
        .disclosure_required => disclosed,
        .forbidden_across_reporting_line => !one_supervises_the_other,
    };
}

const testing = std.testing;

test "most shifts are ordinary" {
    const cashier = career.byId(3).?;
    var ordinary: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (incidentFor(cashier, .{}, 1, 1, trial) == .none) ordinary += 1;
    }
    try testing.expect(ordinary > 600);
    try testing.expect(ordinary < 900);
}

test "an unfair manager produces a different floor from a fair one" {
    const cashier = career.byId(3).?;
    var unfair_count: u32 = 0;
    var fair_count: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        const bad = incidentFor(cashier, .{ .manager_fairness = 0 }, 5, 1, trial);
        const good = incidentFor(cashier, .{ .manager_fairness = fixed.one }, 5, 1, trial);
        if (bad == .manager_unfair or bad == .blamed_publicly or bad == .request_off_denied) unfair_count += 1;
        if (good == .manager_fair or good == .praised_publicly or good == .discount_used) fair_count += 1;
    }
    try testing.expect(unfair_count > 20);
    try testing.expect(fair_count > 20);
}

test "a pressured business mandates overtime and announces layoffs" {
    const stocker = career.byId(6).?;
    var mandated: u32 = 0;
    var announced: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        const incident = incidentFor(stocker, .{ .under_pressure = true }, 9, 1, trial);
        if (incident == .overtime_mandated) mandated += 1;
        if (incident == .layoff_announced) announced += 1;
    }
    try testing.expect(mandated > 0);
    try testing.expect(announced > 0);
}

test "every incident has a name and a valence" {
    inline for (0..Incident.count) |i| {
        const incident: Incident = @enumFromInt(i);
        try testing.expect(incident.label().len > 0);
        try testing.expect(incident.valence() >= 0 and incident.valence() <= fixed.one);
    }
}

test "a promotion refusal says what to work on" {
    var candidate: career.Candidate = .{ .age_years = 25, .total_experience_months = 24, .family_experience_months = 24 };
    candidate.credential.award(.high_school);

    const too_soon = applyForPromotion(.{ .target_occupation_id = 15, .months_in_role = 2 }, candidate, 1, 1, 1);
    try testing.expectEqual(PromotionOutcome.Reason.not_long_enough, too_soon.reason);
    try testing.expectEqual(PromotionOutcome.Reason.not_long_enough, too_soon.told_to_improve);

    const attendance = applyForPromotion(.{ .target_occupation_id = 15, .months_in_role = 18, .attendance_occurrences = 4 }, candidate, 1, 1, 1);
    try testing.expectEqual(PromotionOutcome.Reason.attendance_in_the_way, attendance.reason);

    const unbacked = applyForPromotion(.{ .target_occupation_id = 15, .months_in_role = 18, .average_performance = fixed.fromBps(8000), .manager_opinion = 0 }, candidate, 1, 1, 1);
    try testing.expectEqual(PromotionOutcome.Reason.manager_did_not_back_it, unbacked.reason);
}

test "a strong bid is promoted and a crowded field is not anybody's fault" {
    var candidate: career.Candidate = .{ .age_years = 25, .total_experience_months = 24, .family_experience_months = 24 };
    candidate.credential.award(.high_school);
    const strong: PromotionBid = .{
        .target_occupation_id = 15,
        .months_in_role = 24,
        .average_performance = fixed.fromBps(9000),
        .manager_opinion = fixed.fromBps(9000),
    };

    var promoted: u32 = 0;
    var crowded_promoted: u32 = 0;
    var trial: u64 = 0;
    while (trial < 300) : (trial += 1) {
        if (applyForPromotion(strong, candidate, 3, trial, 1).promoted) promoted += 1;
        var crowded = strong;
        crowded.other_candidates = 8;
        if (applyForPromotion(crowded, candidate, 3, trial, 1).promoted) crowded_promoted += 1;
    }
    try testing.expect(promoted > 200);
    try testing.expect(crowded_promoted < promoted);
    try testing.expect(crowded_promoted > 0);
}

test "layoffs only happen under pressure and seniority protects" {
    try testing.expect(!layoffSelects(6, fixed.half, .{}, 1, 1, 1));

    var junior_hits: u32 = 0;
    var senior_hits: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        if (layoffSelects(3, fixed.fromBps(3000), .{ .under_pressure = true }, 7, trial, 1)) junior_hits += 1;
        if (layoffSelects(120, fixed.fromBps(9000), .{ .under_pressure = true }, 7, trial, 1)) senior_hits += 1;
    }
    try testing.expect(junior_hits > senior_hits);
    try testing.expect(junior_hits > 0);
}

test "a union drive builds, can be resisted, and changes the job when it wins" {
    var workplace: Workplace = .{ .manager_fairness = fixed.fromBps(2000) };
    var step: u32 = 0;
    while (step < 40 and !workplace.union_present) : (step += 1) {
        _ = organiseStep(&workplace, fixed.fromBps(8000), fixed.fromBps(2000), 5, 1, step);
    }
    try testing.expect(workplace.union_present);
    const effect = unionEffect(workplace);
    try testing.expect(effect.wage_bps > 0);
    try testing.expect(effect.schedule_stability > 0);

    // Hard resistance holds a drive back.
    var resisted: Workplace = .{};
    var i: u32 = 0;
    while (i < 20) : (i += 1) _ = organiseStep(&resisted, fixed.fromBps(3000), fixed.one, 5, 2, i);
    try testing.expect(!resisted.union_present);
    try testing.expectEqual(@as(i64, 0), unionEffect(resisted).wage_bps);
}

test "the romance policy is read rather than assumed" {
    try testing.expect(romanceAllowedAtWork(.permitted, true, false));
    try testing.expect(!romanceAllowedAtWork(.disclosure_required, false, false));
    try testing.expect(romanceAllowedAtWork(.disclosure_required, false, true));
    try testing.expect(!romanceAllowedAtWork(.forbidden_across_reporting_line, true, true));
    try testing.expect(romanceAllowedAtWork(.forbidden_across_reporting_line, false, false));
}
