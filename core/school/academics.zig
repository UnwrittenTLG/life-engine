//! Coursework. A grade comes from aptitude, study time, attendance, sleep,
//! stress and teaching quality, which is six systems feeding one number, and
//! that is the point of the whole subsystem.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const traits_mod = @import("../person/traits.zig");
const needs_mod = @import("../person/needs.zig");
const Fx = fixed.Fx;

pub const Subject = enum(u8) {
    english = 0,
    mathematics,
    science,
    history,
    language,
    arts,
    physical_education,
    vocational,
    computing,
    health,
    business,
    law,
    medicine,
    research,

    pub const count: usize = 14;

    pub fn label(s: Subject) []const u8 {
        return switch (s) {
            .english => "english",
            .mathematics => "mathematics",
            .science => "science",
            .history => "history",
            .language => "language",
            .arts => "arts",
            .physical_education => "physical education",
            .vocational => "vocational",
            .computing => "computing",
            .health => "health",
            .business => "business",
            .law => "law",
            .medicine => "medicine",
            .research => "research",
        };
    }

    /// The aptitude a subject reads. One aptitude per subject keeps the
    /// relationship legible to a player looking at their own character sheet.
    pub fn reads(s: Subject) traits_mod.Aptitude {
        return switch (s) {
            .english, .history, .language, .law => .verbal,
            .mathematics, .computing, .business => .quantitative,
            .science, .research, .medicine => .quantitative,
            .arts => .artistic,
            .physical_education => .physical,
            .vocational => .manual,
            .health => .social,
        };
    }
};

pub const Course = struct {
    id: u32 = 0,
    subject: Subject = .english,
    /// How hard it is, in the unit interval.
    difficulty: Fx = fixed.half,
    credits: u8 = 3,
    /// Hours a week it expects outside the classroom.
    study_hours_expected: u8 = 6,
};

/// A letter, because that is what a transcript carries and what a player reads.
pub const Grade = enum(u8) {
    f = 0,
    d,
    c,
    b,
    a,

    pub fn points(g: Grade) u8 {
        return switch (g) {
            .f => 0,
            .d => 1,
            .c => 2,
            .b => 3,
            .a => 4,
        };
    }

    pub fn label(g: Grade) []const u8 {
        return switch (g) {
            .f => "F",
            .d => "D",
            .c => "C",
            .b => "B",
            .a => "A",
        };
    }

    pub fn passing(g: Grade) bool {
        return g != .f;
    }

    fn fromScore(value: Fx) Grade {
        if (value >= fixed.fromBps(9000)) return .a;
        if (value >= fixed.fromBps(8000)) return .b;
        if (value >= fixed.fromBps(7000)) return .c;
        if (value >= fixed.fromBps(6000)) return .d;
        return .f;
    }
};

/// Everything that goes into a grade, assembled by the caller so the function
/// stays pure and the Life Map can ask what a term would do.
pub const Conditions = struct {
    aptitude: Fx = fixed.half,
    /// Hours a week actually studied, against what the course expects.
    study_hours: u8 = 0,
    /// Share of classes attended, in the unit interval.
    attendance: Fx = fixed.one,
    /// Sleep and stress arrive from the needs and health systems.
    rested: Fx = fixed.one,
    stress: Fx = 0,
    /// The institution's own quality, which is where regional inequality
    /// actually bites.
    teaching: Fx = fixed.half,
    conscientiousness: Fx = fixed.half,
    /// Support at home, which is a household property rather than a personal one.
    household_support: Fx = fixed.half,
};

/// The score a set of conditions produces for a course. Deterministic apart
/// from one seeded term, which is the part that makes a bad week possible for
/// a good student.
pub fn score(course: Course, conditions: Conditions, seed: u64, subject_id: u64, tick: u64) Fx {
    const expected: Fx = fixed.fromInt(@intCast(@max(course.study_hours_expected, 1)));
    const actual: Fx = fixed.fromInt(@intCast(conditions.study_hours));
    const effort = fixed.unit(fixed.div(actual, expected));

    // Aptitude and effort are the two halves, with effort able to carry a
    // weak aptitude and aptitude able to carry a light week, but neither able
    // to carry both.
    const ability = fixed.mul(conditions.aptitude, fixed.fromBps(4500));
    const work = fixed.mul(effort, fixed.fromBps(4000));
    const discipline = fixed.mul(conditions.conscientiousness, fixed.fromBps(800));
    const taught = fixed.mul(conditions.teaching, fixed.fromBps(1200));
    const supported = fixed.mul(conditions.household_support, fixed.fromBps(600));

    var value = fixed.fromBps(3000) + ability + work + discipline + taught + supported;

    // What takes it away.
    value -= fixed.mul(course.difficulty, fixed.fromBps(2500));
    // Not being there is the single most expensive thing a student can do,
    // which is why the transcript carries absences at all.
    value -= fixed.mul(fixed.one - conditions.attendance, fixed.fromBps(5500));
    value -= fixed.mul(fixed.one - conditions.rested, fixed.fromBps(1800));
    value -= fixed.mul(conditions.stress, fixed.fromBps(1500));

    const h = rng.derive(seed, subject_id, tick, .development);
    value += rng.nudge(h, fixed.fromBps(500));
    return fixed.unit(value);
}

pub fn grade(course: Course, conditions: Conditions, seed: u64, subject_id: u64, tick: u64) Grade {
    return Grade.fromScore(score(course, conditions, seed, subject_id, tick));
}

/// A transcript, held per person. Fixed size, because a grade point average is
/// a running total rather than a list of courses.
pub const Transcript = struct {
    credits_attempted: u16 = 0,
    credits_earned: u16 = 0,
    /// Grade points times credits, so the average is one division.
    quality_points: u32 = 0,
    courses_taken: u16 = 0,
    failures: u16 = 0,
    /// The best standardised test result, which admissions reads.
    test_score: u16 = 0,
    /// Activities and clubs, which admissions also reads and which cost time.
    activities: u8 = 0,
    absences: u16 = 0,
    disciplinary: u8 = 0,

    /// On a four point scale, in hundredths, so 350 is a 3.50.
    pub fn gpaCentis(t: Transcript) u16 {
        if (t.credits_attempted == 0) return 0;
        return @intCast(@divTrunc(@as(u32, t.quality_points) * 100, t.credits_attempted));
    }

    pub fn record(t: *Transcript, course: Course, result: Grade) void {
        t.credits_attempted += course.credits;
        t.courses_taken += 1;
        t.quality_points += @as(u32, result.points()) * course.credits;
        if (result.passing()) {
            t.credits_earned += course.credits;
        } else {
            t.failures += 1;
        }
    }

    /// Retaking replaces the failure rather than averaging with it, which is
    /// what most institutions actually do and what keeps a bad year survivable.
    pub fn retake(t: *Transcript, course: Course, result: Grade) void {
        if (t.failures > 0 and result.passing()) {
            t.failures -= 1;
            t.credits_earned += course.credits;
            t.quality_points += @as(u32, result.points()) * course.credits;
            t.credits_attempted += course.credits;
        } else {
            t.record(course, result);
        }
    }

    pub fn goodStanding(t: Transcript) bool {
        return t.gpaCentis() >= 200 or t.credits_attempted < 12;
    }
};

/// How study competes with everything else. This is the best piece of gameplay
/// in the education system and it needs no minigame: there are only so many
/// hours, and work, sleep, friendship and study all want them.
pub const Week = struct {
    pub const total_hours: u8 = 168;

    sleep_hours: u8 = 56,
    school_hours: u8 = 30,
    work_hours: u8 = 0,
    study_hours: u8 = 0,
    social_hours: u8 = 0,
    chore_hours: u8 = 7,

    pub fn committed(w: Week) u16 {
        return @as(u16, w.sleep_hours) + w.school_hours + w.work_hours + w.study_hours + w.social_hours + w.chore_hours;
    }

    pub fn feasible(w: Week) bool {
        return w.committed() <= total_hours;
    }

    pub fn freeHours(w: Week) u8 {
        const used = w.committed();
        return if (used >= total_hours) 0 else @intCast(total_hours - used);
    }

    /// How rested the week leaves a person, which the grade reads.
    pub fn rested(w: Week) Fx {
        const ideal: Fx = fixed.fromInt(56);
        const got: Fx = fixed.fromInt(@intCast(w.sleep_hours));
        return fixed.unit(fixed.div(got, ideal));
    }
};

const testing = std.testing;

test "a grade rises with aptitude and with study" {
    const course: Course = .{ .subject = .mathematics, .difficulty = fixed.half, .credits = 3, .study_hours_expected = 6 };
    const weak = score(course, .{ .aptitude = fixed.fromBps(2000), .study_hours = 1 }, 1, 1, 1);
    const able = score(course, .{ .aptitude = fixed.fromBps(9000), .study_hours = 1 }, 1, 1, 1);
    const working = score(course, .{ .aptitude = fixed.fromBps(2000), .study_hours = 12 }, 1, 1, 1);
    try testing.expect(able > weak);
    try testing.expect(working > weak);
}

test "effort carries a weak aptitude and neither carries a missed term" {
    const course: Course = .{ .subject = .english, .difficulty = fixed.half, .study_hours_expected = 6 };
    const present = grade(course, .{ .aptitude = fixed.fromBps(3000), .study_hours = 12, .attendance = fixed.one, .teaching = fixed.half }, 7, 1, 1);
    const absent = grade(course, .{ .aptitude = fixed.fromBps(9000), .study_hours = 12, .attendance = fixed.fromBps(2000), .teaching = fixed.half }, 7, 1, 1);
    try testing.expect(present.passing());
    try testing.expect(@intFromEnum(absent) < @intFromEnum(present));
}

test "sleep and stress cost a grade" {
    const course: Course = .{ .difficulty = fixed.half, .study_hours_expected = 6 };
    const rested = score(course, .{ .aptitude = fixed.half, .study_hours = 6, .rested = fixed.one, .stress = 0 }, 3, 1, 1);
    const exhausted = score(course, .{ .aptitude = fixed.half, .study_hours = 6, .rested = fixed.fromBps(3000), .stress = fixed.fromBps(8000) }, 3, 1, 1);
    try testing.expect(exhausted < rested);
}

test "teaching quality is where regional inequality bites" {
    const course: Course = .{ .difficulty = fixed.half, .study_hours_expected = 6 };
    const funded = score(course, .{ .aptitude = fixed.half, .study_hours = 6, .teaching = fixed.fromBps(9000) }, 5, 1, 1);
    const starved = score(course, .{ .aptitude = fixed.half, .study_hours = 6, .teaching = fixed.fromBps(2000) }, 5, 1, 1);
    try testing.expect(funded > starved);

    // But it never closes the door: the same student with more study still
    // clears the course in the worse school.
    const harder = grade(course, .{ .aptitude = fixed.half, .study_hours = 18, .teaching = fixed.fromBps(2000) }, 5, 1, 1);
    try testing.expect(harder.passing());
}

test "a transcript averages correctly and a retake repairs a failure" {
    var transcript: Transcript = .{};
    const course: Course = .{ .credits = 3 };
    transcript.record(course, .a);
    transcript.record(course, .b);
    try testing.expectEqual(@as(u16, 350), transcript.gpaCentis());
    try testing.expectEqual(@as(u16, 6), transcript.credits_earned);

    transcript.record(course, .f);
    try testing.expectEqual(@as(u16, 1), transcript.failures);
    const after_failure = transcript.gpaCentis();
    transcript.retake(course, .b);
    try testing.expectEqual(@as(u16, 0), transcript.failures);
    try testing.expect(transcript.gpaCentis() > after_failure);
    try testing.expectEqual(@as(u16, 9), transcript.credits_earned);
}

test "good standing has a floor and a grace period" {
    var transcript: Transcript = .{};
    try testing.expect(transcript.goodStanding());
    const course: Course = .{ .credits = 3 };
    var i: u32 = 0;
    while (i < 6) : (i += 1) transcript.record(course, .f);
    try testing.expect(!transcript.goodStanding());
}

test "a week has only so many hours" {
    var week: Week = .{ .sleep_hours = 56, .school_hours = 30, .study_hours = 14, .social_hours = 14, .chore_hours = 7 };
    try testing.expect(week.feasible());
    try testing.expect(week.freeHours() > 0);

    // Thirty hours of work a week is where a teenager's grades go.
    week.work_hours = 30;
    try testing.expect(week.feasible());
    week.work_hours = 60;
    try testing.expect(!week.feasible());

    week = .{ .sleep_hours = 28 };
    try testing.expect(week.rested() < fixed.one);
}

test "every subject reads an aptitude and has a name" {
    inline for (0..Subject.count) |i| {
        const s: Subject = @enumFromInt(i);
        try testing.expect(s.label().len > 0);
        _ = s.reads();
    }
}

test "grading is deterministic from its inputs" {
    const course: Course = .{ .difficulty = fixed.half };
    const conditions: Conditions = .{ .aptitude = fixed.half, .study_hours = 6 };
    try testing.expectEqual(
        grade(course, conditions, 99, 5, 3),
        grade(course, conditions, 99, 5, 3),
    );
}
