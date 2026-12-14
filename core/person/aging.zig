//! Stages and development. A stage boundary is a smoothed transition rather
//! than a birthday switch, and a milestone met early or late is a modifier and
//! a memory, never a failure.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("store.zig");
const traits_mod = @import("traits.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Stage = store_mod.Stage;
const Id = store_mod.Id;

/// Default age bounds per stage, in whole years. A person can be
/// developmentally ahead or behind; these are where the simulation changes
/// what it offers, not what a person is.
pub fn stageForAge(years: u32) Stage {
    return switch (years) {
        0 => .birth,
        1...4 => .toddler,
        5...10 => .childhood,
        11...13 => .preteen,
        14...17 => .teenager,
        18...24 => .young_adult,
        25...39 => .adulthood,
        40...59 => .middle_age,
        60...74 => .senior,
        else => .old_age,
    };
}

pub fn stageLabel(s: Stage) []const u8 {
    return switch (s) {
        .birth => "birth",
        .toddler => "toddler",
        .childhood => "childhood",
        .preteen => "preteen",
        .teenager => "teenager",
        .young_adult => "young adult",
        .adulthood => "adulthood",
        .middle_age => "middle age",
        .senior => "senior",
        .old_age => "old age",
        .ended => "ended",
    };
}

/// How much agency a stage carries, in the unit interval. A child is not a
/// small adult: the feeling of being a child is the feeling of arguing with
/// someone who outranks you, and this number is where that lives.
pub fn agency(s: Stage) Fx {
    return switch (s) {
        .birth => 0,
        .toddler => fixed.fromBps(800),
        .childhood => fixed.fromBps(2200),
        .preteen => fixed.fromBps(3800),
        .teenager => fixed.fromBps(6000),
        .young_adult => fixed.fromBps(9200),
        .adulthood, .middle_age => fixed.one,
        .senior => fixed.fromBps(9600),
        .old_age => fixed.fromBps(8400),
        .ended => 0,
    };
}

/// Whether a stage may hold a romantic relationship at all. Hard code, in one
/// place, failing closed. Content cannot widen it and a mod cannot reach it.
pub fn romanceAllowed(s: Stage) bool {
    return switch (s) {
        .young_adult, .adulthood, .middle_age, .senior, .old_age => true,
        else => false,
    };
}

/// The minimum age in whole years at which the engine will permit a romantic
/// edge to exist. Checked alongside the stage, so neither alone can be wrong.
pub const romance_min_years: u32 = 18;

pub const Milestone = enum(u5) {
    head_control = 0,
    first_steps,
    first_words,
    toilet_trained,
    first_friend,
    reading,
    riding_a_bike,
    first_chore,
    first_allowance,
    puberty,
    first_crush,
    first_job,
    learner_permit,
    driving_licence,
    first_heartbreak,
    moved_out,

    pub const count: usize = 16;
};

/// The window a milestone normally falls in, in whole months, and the aptitude
/// it reads. Outside the window it still happens; it just carries a different
/// memory and a different modifier.
const Window = struct {
    from_months: u32,
    to_months: u32,
    reads: ?traits_mod.Aptitude = null,
};

fn windowOf(m: Milestone) Window {
    return switch (m) {
        .head_control => .{ .from_months = 2, .to_months = 5 },
        .first_steps => .{ .from_months = 9, .to_months = 18, .reads = .physical },
        .first_words => .{ .from_months = 10, .to_months = 20, .reads = .verbal },
        .toilet_trained => .{ .from_months = 22, .to_months = 42 },
        .first_friend => .{ .from_months = 36, .to_months = 72, .reads = .social },
        .reading => .{ .from_months = 60, .to_months = 96, .reads = .verbal },
        .riding_a_bike => .{ .from_months = 60, .to_months = 108, .reads = .physical },
        .first_chore => .{ .from_months = 60, .to_months = 120 },
        .first_allowance => .{ .from_months = 72, .to_months = 132 },
        .puberty => .{ .from_months = 120, .to_months = 180 },
        .first_crush => .{ .from_months = 120, .to_months = 192, .reads = .social },
        .first_job => .{ .from_months = 180, .to_months = 264 },
        .learner_permit => .{ .from_months = 180, .to_months = 300 },
        .driving_licence => .{ .from_months = 192, .to_months = 360 },
        .first_heartbreak => .{ .from_months = 168, .to_months = 300, .reads = .social },
        .moved_out => .{ .from_months = 216, .to_months = 420 },
    };
}

pub fn milestoneLabel(m: Milestone) []const u8 {
    return switch (m) {
        .head_control => "head control",
        .first_steps => "first steps",
        .first_words => "first words",
        .toilet_trained => "toilet trained",
        .first_friend => "first friend",
        .reading => "reading",
        .riding_a_bike => "riding a bike",
        .first_chore => "first chore",
        .first_allowance => "first allowance",
        .puberty => "puberty",
        .first_crush => "first crush",
        .first_job => "first job",
        .learner_permit => "learner permit",
        .driving_licence => "driving licence",
        .first_heartbreak => "first heartbreak",
        .moved_out => "moved out",
    };
}

pub fn has(mask: u32, m: Milestone) bool {
    return mask & (@as(u32, 1) << @intFromEnum(m)) != 0;
}

fn mark(mask: *u32, m: Milestone) void {
    mask.* |= @as(u32, 1) << @intFromEnum(m);
}

pub fn ageMonths(born_minute: u64, now: u64) u32 {
    if (now <= born_minute) return 0;
    const a = calendar.dateOfMinute(born_minute);
    const b = calendar.dateOfMinute(now);
    var months: i32 = (b.year - a.year) * 12 + (@as(i32, b.month) - @as(i32, a.month));
    if (b.day < a.day) months -= 1;
    return @intCast(@max(months, 0));
}

pub fn ageYears(born_minute: u64, now: u64) u32 {
    return calendar.yearsBetween(born_minute, now);
}

pub const Change = struct {
    stage_changed: bool = false,
    stage: Stage = .birth,
    /// The milestones that landed on this tick, as a mask, so a caller writes
    /// one memory per bit without a second pass over the window table.
    milestones: u32 = 0,
};

/// Advances a person's development by one coarse tick. Milestones inside their
/// window fire on a seeded roll weighted by the aptitude they read, and a
/// milestone past its window fires with rising certainty rather than never.
pub fn advance(st: *Store, id: Id, now: u64, seed: u64, tick: u64) Change {
    const idx = st.resolve(id) orelse return .{};
    if (st.state[idx] != .alive) return .{};

    var change: Change = .{};
    const years = ageYears(st.born_minute[idx], now);
    const months = ageMonths(st.born_minute[idx], now);

    const want = stageForAge(years);
    if (want != st.stage[idx]) {
        st.stage[idx] = want;
        change.stage_changed = true;
    }
    change.stage = want;

    var mask = st.milestones[idx];
    inline for (0..Milestone.count) |i| {
        const m: Milestone = @enumFromInt(i);
        if (!has(mask, m)) {
            const w = windowOf(m);
            if (months >= w.from_months) {
                const span = @max(w.to_months - w.from_months, 1);
                const through = @min(months - w.from_months, span);
                // Inside the window the odds rise with how far through it the
                // person is; past it they rise fast, because a milestone that
                // can never arrive is a stuck simulation rather than a story.
                var p = fixed.div(fixed.fromInt(@intCast(through + 1)), fixed.fromInt(@intCast(span + 1)));
                if (months > w.to_months) p = fixed.fromBps(4000);
                if (w.reads) |apt| {
                    const a = st.aptitudesOf(idx)[@intFromEnum(apt)];
                    p = fixed.mul(p, fixed.fromBps(6000) + fixed.mul(a, fixed.fromBps(8000)));
                }
                const h = rng.derive(seed, id +% (@as(u64, i) << 56), tick, .milestone);
                if (rng.chance(h, fixed.unit(fixed.mul(p, fixed.fromBps(1200))))) {
                    mark(&mask, m);
                    change.milestones |= @as(u32, 1) << @intCast(i);
                }
            }
        }
    }
    st.milestones[idx] = mask;
    return change;
}

test "stages cover every age with no gap" {
    var year: u32 = 0;
    var last = Stage.birth;
    while (year < 130) : (year += 1) {
        const s = stageForAge(year);
        try std.testing.expect(@intFromEnum(s) >= @intFromEnum(last));
        last = s;
    }
    try std.testing.expectEqual(Stage.birth, stageForAge(0));
    try std.testing.expectEqual(Stage.teenager, stageForAge(16));
    try std.testing.expectEqual(Stage.old_age, stageForAge(99));
}

test "romance is adults only and the two checks agree" {
    try std.testing.expect(!romanceAllowed(.teenager));
    try std.testing.expect(!romanceAllowed(.preteen));
    try std.testing.expect(romanceAllowed(.young_adult));
    var year: u32 = 0;
    while (year < romance_min_years) : (year += 1) {
        try std.testing.expect(!romanceAllowed(stageForAge(year)));
    }
}

test "age in months and years tracks the calendar" {
    const born = calendar.minuteOfDate(.{ .year = 2000, .month = 3, .day = 20 });
    try std.testing.expectEqual(@as(u32, 0), ageMonths(born, born));
    try std.testing.expectEqual(@as(u32, 11), ageMonths(born, calendar.minuteOfDate(.{ .year = 2001, .month = 3, .day = 19 })));
    try std.testing.expectEqual(@as(u32, 12), ageMonths(born, calendar.minuteOfDate(.{ .year = 2001, .month = 3, .day = 20 })));
    try std.testing.expectEqual(@as(u32, 1), ageYears(born, calendar.minuteOfDate(.{ .year = 2001, .month = 3, .day = 20 })));
}

test "a childhood reaches every early milestone" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const start = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const child = try st.spawn(start);
    const idx = st.resolve(child).?;

    var day: u64 = 0;
    while (day < 365 * 19) : (day += 1) {
        const now = start + day * calendar.minutes_per_day;
        _ = advance(&st, child, now, 1234, day);
    }
    const mask = st.milestones[idx];
    inline for (0..Milestone.count) |i| {
        const m: Milestone = @enumFromInt(i);
        try std.testing.expect(has(mask, m));
    }
}

test "milestones fire inside a plausible window" {
    var st = try Store.init(std.testing.allocator, 4);
    defer st.deinit();
    const start = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const child = try st.spawn(start);

    var first_steps_month: ?u32 = null;
    var day: u64 = 0;
    while (day < 365 * 4) : (day += 1) {
        const now = start + day * calendar.minutes_per_day;
        const change = advance(&st, child, now, 77, day);
        if (change.milestones & (@as(u32, 1) << @intFromEnum(Milestone.first_steps)) != 0) {
            first_steps_month = ageMonths(start, now);
        }
    }
    try std.testing.expect(first_steps_month != null);
    try std.testing.expect(first_steps_month.? >= 9);
    try std.testing.expect(first_steps_month.? <= 30);
}

test "development is deterministic from the seed" {
    const start = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    var masks: [2]u32 = undefined;
    for (&masks) |*slot| {
        var st = try Store.init(std.testing.allocator, 4);
        defer st.deinit();
        const child = try st.spawn(start);
        var day: u64 = 0;
        while (day < 365 * 8) : (day += 1) {
            _ = advance(&st, child, start + day * calendar.minutes_per_day, 4242, day);
        }
        slot.* = st.milestones[st.resolve(child).?];
    }
    try std.testing.expectEqual(masks[0], masks[1]);
}

test "agency rises through childhood and never exceeds one" {
    try std.testing.expect(agency(.toddler) < agency(.childhood));
    try std.testing.expect(agency(.childhood) < agency(.teenager));
    try std.testing.expect(agency(.teenager) < agency(.adulthood));
    try std.testing.expectEqual(fixed.one, agency(.adulthood));
}
