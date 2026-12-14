//! The shift: a schedule posted a pay period ahead and changed on you,
//! attendance counted in occurrences, tasks performed, a review written by a
//! person, and a discipline ladder with an appeal at every rung.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const needs_mod = @import("../person/needs.zig");
const traits_mod = @import("../person/traits.zig");
const career = @import("career.zig");
const ledger = @import("../money/ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

/// A week of shifts, posted ahead and held as seven days of start and length.
/// Fixed size, so a schedule costs nothing to carry.
pub const Week = struct {
    /// Minute of the day each shift starts, or no_shift.
    start: [7]u16 = @splat(no_shift),
    hours: [7]u8 = @splat(0),
    /// Set when the employer changed the week after posting it, which is the
    /// single most disruptive thing a schedule does to a household.
    changed_after_posting: bool = false,

    pub const no_shift: u16 = std.math.maxInt(u16);

    pub fn scheduledHours(w: Week) u16 {
        var total: u16 = 0;
        for (w.hours) |h| total += h;
        return total;
    }

    pub fn worksOn(w: Week, weekday: calendar.Weekday) bool {
        return w.start[@intFromEnum(weekday)] != no_shift;
    }

    pub fn nights(w: Week) u8 {
        var count: u8 = 0;
        for (w.start) |start| {
            if (start != no_shift and (start >= 22 * 60 or start < 5 * 60)) count += 1;
        }
        return count;
    }
};

/// Builds a week from the occupation's own shape. Deterministic from the seed,
/// so a reload posts the same schedule.
pub fn postWeek(
    occupation: career.Occupation,
    hours_per_week: u8,
    seed: u64,
    subject: u64,
    tick: u64,
) Week {
    var week: Week = .{};
    if (hours_per_week == 0) return week;

    const days_wanted: u8 = @max(@min((hours_per_week + 7) / 8, 6), 1);
    const per_day: u8 = @intCast(@min(@as(u16, hours_per_week) / days_wanted, 12));

    const start_minute: u16 = switch (occupation.shift) {
        .day => 8 * 60,
        .evening => 15 * 60,
        .overnight => 22 * 60,
        .split => 6 * 60,
        .on_call => 9 * 60,
        .rotating => blk: {
            const h = rng.derive(seed, subject, tick, .schedule_jitter);
            break :blk switch (rng.below(h, 3)) {
                0 => 7 * 60,
                1 => 15 * 60,
                else => 23 * 60,
            };
        },
    };

    // Which days, chosen from the seed, with weekends included where the role
    // is customer facing because that is when a shop is busiest.
    var placed: u8 = 0;
    var day: u8 = 0;
    while (day < 7 and placed < days_wanted) : (day += 1) {
        const h = rng.stream(rng.derive(seed, subject, tick, .schedule_jitter), day);
        const weekend = day == @intFromEnum(calendar.Weekday.saturday) or day == @intFromEnum(calendar.Weekday.sunday);
        const wanted = if (weekend) occupation.customer_facing or rng.chance(h, fixed.fromBps(3000)) else true;
        if (!wanted) continue;
        week.start[day] = start_minute;
        week.hours[day] = per_day;
        placed += 1;
    }
    // If the week came up short, fill from the front rather than shorting the
    // person their hours.
    day = 0;
    while (placed < days_wanted and day < 7) : (day += 1) {
        if (week.start[day] == Week.no_shift) {
            week.start[day] = start_minute;
            week.hours[day] = per_day;
            placed += 1;
        }
    }
    return week;
}

/// Attendance, counted the way employers actually count it. Points expire,
/// which is what makes a bad month survivable and a bad year not.
pub const Attendance = struct {
    occurrences: u8 = 0,
    /// Days since the oldest occurrence, so points roll off.
    days_since_oldest: u16 = 0,
    approved_absences: u8 = 0,
    paid_leave_remaining: u8 = 0,

    pub const termination_threshold: u8 = 5;
    pub const rolloff_days: u16 = 180;

    pub fn missShift(a: *Attendance, approved: bool) void {
        if (approved) {
            a.approved_absences += 1;
            if (a.paid_leave_remaining > 0) a.paid_leave_remaining -= 1;
            return;
        }
        a.occurrences +|= 1;
        a.days_since_oldest = 0;
    }

    pub fn advanceDays(a: *Attendance, days: u16) void {
        a.days_since_oldest +|= days;
        if (a.days_since_oldest >= rolloff_days and a.occurrences > 0) {
            a.occurrences -= 1;
            a.days_since_oldest = 0;
        }
    }

    pub fn atRisk(a: Attendance) bool {
        return a.occurrences + 1 >= termination_threshold;
    }

    pub fn terminable(a: Attendance) bool {
        return a.occurrences >= termination_threshold;
    }
};

/// What a worked shift produces, and what it costs.
pub const Outcome = struct {
    hours_worked: u8 = 0,
    overtime_hours: u8 = 0,
    /// How well it went, in the unit interval.
    performance: Fx = 0,
    gross_cents: Cents = 0,
    tips_cents: Cents = 0,
    /// An incident on the floor, which a review and a safety record read.
    injury: bool = false,
    /// A customer interaction that went badly, including the ones where the
    /// worker was in the wrong.
    difficult_customer: bool = false,
};

pub const Conditions = struct {
    capability: Fx = fixed.half,
    /// From the needs system: an eight hour shift on no sleep goes badly.
    needs_penalty: Fx = 0,
    conscientiousness: Fx = fixed.half,
    key_aptitude: Fx = fixed.half,
    /// How the crew is getting on, which is a workplace property.
    crew_morale: Fx = fixed.half,
    /// Whether somebody called out and this person was asked to cover.
    covering: bool = false,
};

pub fn work(
    occupation: career.Occupation,
    hours: u8,
    hourly_cents: Cents,
    conditions: Conditions,
    seed: u64,
    subject: u64,
    tick: u64,
) Outcome {
    var out: Outcome = .{ .hours_worked = hours };

    var value = fixed.fromBps(2500);
    value += fixed.mul(conditions.capability, fixed.fromBps(2500));
    value += fixed.mul(conditions.key_aptitude, fixed.fromBps(2000));
    value += fixed.mul(conditions.conscientiousness, fixed.fromBps(1500));
    value += fixed.mul(conditions.crew_morale, fixed.fromBps(1000));
    value -= fixed.mul(conditions.needs_penalty, fixed.fromBps(4000));

    const h = rng.derive(seed, subject, tick, .schedule_jitter);
    out.performance = fixed.unit(value + rng.nudge(h, fixed.fromBps(600)));

    // Overtime past forty, paid at the rule the occupation declares. A salary
    // pays nothing for it, which is the whole difference and is felt as time
    // rather than money.
    if (hours > 40) out.overtime_hours = hours - 40;
    const base_hours = hours - out.overtime_hours;

    out.gross_cents = switch (occupation.wage) {
        .salary => 0,
        else => @as(Cents, base_hours) * hourly_cents +
            @divTrunc(@as(Cents, out.overtime_hours) * hourly_cents * 15, 10),
    };

    if (occupation.wage == .tipped) {
        // Tips move with the shift, the place and how the person is doing.
        const base_tip = @divTrunc(@as(Cents, hours) * hourly_cents, 2);
        const scaled = @divTrunc(base_tip * @as(Cents, fixed.toBps(out.performance)), 5_000);
        out.tips_cents = @max(scaled + @divTrunc(@as(Cents, @intCast(rng.below(rng.stream(h, 2), 4_000))), 1), 0);
    }

    // The floor: a tipped worker has to reach the minimum, and the employer
    // makes up the difference when they do not.
    if (occupation.wage == .tipped) {
        const floor = @as(Cents, hours) * career.federal_minimum_hourly_cents;
        const total = out.gross_cents + out.tips_cents;
        if (total < floor) out.gross_cents += floor - total;
    }

    if (occupation.injury_rate > 0) {
        const risk = fixed.mul(occupation.injury_rate, fixed.unit(fixed.one - fixed.mul(conditions.capability, fixed.fromBps(5000))));
        out.injury = rng.chance(rng.stream(h, 3), fixed.mul(risk, fixed.fromBps(300)));
    }
    if (occupation.customer_facing) {
        out.difficult_customer = rng.chance(rng.stream(h, 4), fixed.fromBps(1200));
    }
    return out;
}

/// A performance review, written by a person, out of what accumulated.
pub const Review = struct {
    rating: Rating = .meets,
    raise_bps: i64 = 0,
    promotion_offered: bool = false,
    coaching: bool = false,

    pub const Rating = enum(u8) {
        unsatisfactory = 0,
        below,
        meets,
        exceeds,
        outstanding,

        pub fn label(r: Rating) []const u8 {
            return switch (r) {
                .unsatisfactory => "unsatisfactory",
                .below => "below expectations",
                .meets => "meets expectations",
                .exceeds => "exceeds expectations",
                .outstanding => "outstanding",
            };
        }
    };
};

pub fn review(
    average_performance: Fx,
    attendance: Attendance,
    manager_opinion: Fx,
    months_in_role: u16,
) Review {
    var out: Review = .{};

    var value = fixed.mul(average_performance, fixed.fromBps(6500));
    value += fixed.mul(manager_opinion, fixed.fromBps(2500));
    value += fixed.mul(fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(months_in_role, 60))), fixed.fromInt(60))), fixed.fromBps(1000));
    const attendance_cost = fixed.mul(
        fixed.unit(fixed.div(fixed.fromInt(attendance.occurrences), fixed.fromInt(Attendance.termination_threshold))),
        fixed.fromBps(3000),
    );
    value = fixed.unit(value - attendance_cost);

    out.rating = if (value < fixed.fromBps(3000))
        .unsatisfactory
    else if (value < fixed.fromBps(4500))
        .below
    else if (value < fixed.fromBps(7000))
        .meets
    else if (value < fixed.fromBps(8500))
        .exceeds
    else
        .outstanding;

    out.raise_bps = switch (out.rating) {
        .unsatisfactory => 0,
        .below => 100,
        .meets => 250,
        .exceeds => 400,
        .outstanding => 600,
    };
    out.coaching = out.rating == .unsatisfactory or out.rating == .below;
    out.promotion_offered = out.rating == .outstanding and months_in_role >= 12 and attendance.occurrences <= 1;
    return out;
}

/// The discipline ladder. Every rung has an appeal, and the process is
/// documented rather than arbitrary, because being fired without one is a
/// different story from being fired with one.
pub const Discipline = enum(u8) {
    none = 0,
    coaching,
    first_written,
    final_written,
    suspension,
    termination,

    pub fn label(d: Discipline) []const u8 {
        return switch (d) {
            .none => "nothing on file",
            .coaching => "a coaching conversation",
            .first_written => "a first written warning",
            .final_written => "a final written warning",
            .suspension => "a suspension",
            .termination => "termination",
        };
    }

    pub fn next(d: Discipline) Discipline {
        return switch (d) {
            .none => .coaching,
            .coaching => .first_written,
            .first_written => .final_written,
            .final_written => .suspension,
            .suspension => .termination,
            .termination => .termination,
        };
    }

    pub fn appealable(d: Discipline) bool {
        return d != .none;
    }

    /// Good work clears the file, one rung at a time.
    pub fn clear(d: Discipline) Discipline {
        return switch (d) {
            .none, .coaching => .none,
            .first_written => .coaching,
            .final_written => .first_written,
            .suspension => .final_written,
            .termination => .termination,
        };
    }
};

/// How a job ended, which decides what happens next: unemployment insurance
/// reads this exactly.
pub const Separation = enum(u8) {
    none = 0,
    resigned,
    laid_off,
    dismissed_for_cause,
    dismissed_for_attendance,
    position_eliminated,
    transferred,
    promoted_out,
    retired,
    business_closed,

    pub fn label(s: Separation) []const u8 {
        return switch (s) {
            .none => "still employed",
            .resigned => "resigned",
            .laid_off => "laid off",
            .dismissed_for_cause => "dismissed for cause",
            .dismissed_for_attendance => "dismissed over attendance",
            .position_eliminated => "the position was eliminated",
            .transferred => "transferred",
            .promoted_out => "promoted",
            .retired => "retired",
            .business_closed => "the business closed",
        };
    }

    /// Whether unemployment insurance will pay. Losing work through no fault
    /// of your own is the test, and the engine applies it rather than guessing.
    pub fn qualifiesForUnemployment(s: Separation) bool {
        return switch (s) {
            .laid_off, .position_eliminated, .business_closed => true,
            else => false,
        };
    }
};

const testing = std.testing;

test "a posted week matches the hours and the shift" {
    const stocker = career.byId(6).?;
    const week = postWeek(stocker, 40, 7, 1, 1);
    try testing.expect(week.scheduledHours() >= 32);
    try testing.expect(week.scheduledHours() <= 48);
    try testing.expect(week.nights() > 0);

    const day_job = career.byId(31).?;
    const day_week = postWeek(day_job, 40, 7, 1, 1);
    try testing.expectEqual(@as(u8, 0), day_week.nights());
}

test "a posted week is the same week on a reload" {
    const cashier = career.byId(3).?;
    const first = postWeek(cashier, 32, 99, 5, 3);
    const second = postWeek(cashier, 32, 99, 5, 3);
    try testing.expectEqualSlices(u16, &first.start, &second.start);
    try testing.expectEqualSlices(u8, &first.hours, &second.hours);
}

test "part time and full time post different weeks" {
    const cashier = career.byId(3).?;
    const part = postWeek(cashier, 16, 1, 1, 1);
    const full = postWeek(cashier, 40, 1, 1, 1);
    try testing.expect(part.scheduledHours() < full.scheduledHours());
    try testing.expectEqual(@as(u16, 0), postWeek(cashier, 0, 1, 1, 1).scheduledHours());
}

test "attendance points accumulate, roll off, and have a threshold" {
    var attendance: Attendance = .{};
    var i: u8 = 0;
    while (i < 4) : (i += 1) attendance.missShift(false);
    try testing.expect(attendance.atRisk());
    try testing.expect(!attendance.terminable());
    attendance.missShift(false);
    try testing.expect(attendance.terminable());

    // Six months of showing up clears one.
    attendance.advanceDays(Attendance.rolloff_days);
    try testing.expect(!attendance.terminable());

    // An approved absence is not an occurrence, which is why asking matters.
    var careful: Attendance = .{ .paid_leave_remaining = 2 };
    careful.missShift(true);
    try testing.expectEqual(@as(u8, 0), careful.occurrences);
    try testing.expectEqual(@as(u8, 1), careful.paid_leave_remaining);
}

test "a shift pays its hours and overtime at the rule" {
    const stocker = career.byId(6).?;
    const plain = work(stocker, 8, 2_000, .{}, 1, 1, 1);
    try testing.expectEqual(@as(Cents, 16_000), plain.gross_cents);

    const long = work(stocker, 48, 2_000, .{}, 1, 1, 2);
    try testing.expectEqual(@as(u8, 8), long.overtime_hours);
    try testing.expect(long.gross_cents > 48 * 2_000);
}

test "a salary pays nothing extra for the hours, which is felt as time" {
    const engineer = career.byId(31).?;
    const long = work(engineer, 60, 0, .{}, 1, 1, 1);
    try testing.expectEqual(@as(Cents, 0), long.gross_cents);
    try testing.expectEqual(@as(u8, 20), long.overtime_hours);
}

test "a tipped shift reaches the floor even on a bad night" {
    const server = career.byId(21).?;
    const bad_night = work(server, 8, 1_100, .{ .capability = 0, .needs_penalty = fixed.one }, 1, 1, 1);
    const total = bad_night.gross_cents + bad_night.tips_cents;
    try testing.expect(total >= 8 * career.federal_minimum_hourly_cents);
}

test "needs and capability move how a shift goes" {
    const stocker = career.byId(6).?;
    const rested = work(stocker, 8, 2_000, .{ .capability = fixed.one, .needs_penalty = 0 }, 3, 1, 1);
    const wrecked = work(stocker, 8, 2_000, .{ .capability = fixed.one, .needs_penalty = fixed.one }, 3, 1, 1);
    try testing.expect(rested.performance > wrecked.performance);
}

test "a review reads performance, attendance and the manager" {
    const clean: Attendance = .{};
    const good = review(fixed.fromBps(9000), clean, fixed.fromBps(9000), 24);
    try testing.expect(@intFromEnum(good.rating) >= @intFromEnum(Review.Rating.exceeds));
    try testing.expect(good.raise_bps > 0);

    const poor_attendance: Attendance = .{ .occurrences = 4 };
    const hurt = review(fixed.fromBps(9000), poor_attendance, fixed.fromBps(9000), 24);
    try testing.expect(@intFromEnum(hurt.rating) < @intFromEnum(good.rating));

    const disliked = review(fixed.fromBps(9000), clean, 0, 24);
    try testing.expect(@intFromEnum(disliked.rating) < @intFromEnum(good.rating));
}

test "an unsatisfactory review coaches rather than only punishing" {
    const bad = review(fixed.fromBps(1000), .{ .occurrences = 3 }, fixed.fromBps(2000), 6);
    try testing.expectEqual(Review.Rating.unsatisfactory, bad.rating);
    try testing.expect(bad.coaching);
    try testing.expectEqual(@as(i64, 0), bad.raise_bps);
    try testing.expect(!bad.promotion_offered);
}

test "the discipline ladder has an appeal at every rung and can be cleared" {
    var step = Discipline.none;
    var rungs: u32 = 0;
    while (step != .termination and rungs < 10) : (rungs += 1) {
        step = step.next();
        try testing.expect(step.appealable());
    }
    try testing.expectEqual(Discipline.termination, step);

    try testing.expectEqual(Discipline.first_written, Discipline.final_written.clear());
    try testing.expectEqual(Discipline.none, Discipline.coaching.clear());
}

test "unemployment reads how the job ended" {
    try testing.expect(Separation.laid_off.qualifiesForUnemployment());
    try testing.expect(Separation.business_closed.qualifiesForUnemployment());
    try testing.expect(!Separation.resigned.qualifiesForUnemployment());
    try testing.expect(!Separation.dismissed_for_cause.qualifiesForUnemployment());
    inline for (0..10) |i| {
        const separation: Separation = @enumFromInt(i);
        try testing.expect(separation.label().len > 0);
    }
}
