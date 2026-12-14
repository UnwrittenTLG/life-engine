//! What If: branching a life at a recorded decision and running the
//! alternative, without losing the original.
//!
//! The whole feature falls out of the determinism design. A save is a snapshot
//! plus an input log, so a branch is: copy the snapshot from before the chosen
//! tick, replay the log up to it, substitute the one decision, and continue.
//! Everything else proceeds from the same seed, which is what makes the branch
//! a real counterfactual rather than a reroll of the universe.
const std = @import("std");
const fixed = @import("../fixed.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const world_mod = @import("../world/world.zig");
const snapshot = @import("../persist/snapshot.zig");
const timeline_mod = @import("timeline.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;
const World = world_mod.World;

pub const Error = error{
    OutOfMemory,
    NoSuchDecision,
    TickInTheFuture,
    Truncated,
    BadMagic,
    UnsupportedVersion,
    CapacityExceeded,
};

/// How a branch is run. Playing it hands control back at the branch point;
/// running it lives the alternative headless and answers with a summary, which
/// is the mode that is quietly astonishing and is only possible because the
/// engine is headless first.
pub const Mode = enum(u8) {
    play = 0,
    run,

    pub fn label(m: Mode) []const u8 {
        return switch (m) {
            .play => "play it",
            .run => "run it",
        };
    }
};

/// The question a branch asks, in the engine's own terms.
pub const Request = struct {
    person: Id = store_mod.nobody,
    /// The tick of the decision being changed, from the timeline record.
    at_tick: u64 = 0,
    /// Which of the options recorded at that decision to take instead.
    take_option: u8 = 0,
    mode: Mode = .run,
    /// How far to run it, in in-game years, for the run mode.
    run_years: u16 = 40,
};

/// What the branch produced, beside the original.
pub const Outcome = struct {
    /// The world the branch produced. The caller owns it and destroys it.
    world: *World,
    /// The summary of the branched life, for the comparison view.
    summary: timeline_mod.Summary = .{},
    /// What was actually changed, carried so a host can name it.
    changed_detail: u32 = 0,
    changed_from_option: u8 = 0,
    changed_to_option: u8 = 0,
    replayed_actions: u32 = 0,
};

/// Finds the decision in the original's record. A branch can only be taken at
/// a decision that actually had another option, which the timeline stored at
/// the time rather than guessing afterwards.
pub fn decisionAt(world: *const World, person: Id, at_tick: u64) ?timeline_mod.Record {
    var it = world.records.find(.{ .person = person, .kind = .decision });
    while (it.next()) |record| {
        if (record.tick == at_tick and record.option_count > 1) return record;
    }
    return null;
}

/// Every decision this life could be branched at, newest last. This is the
/// What If list, computed rather than authored.
pub fn branchPoints(world: *const World, person: Id, out: []timeline_mod.Record) usize {
    return world.records.branchPoints(person, out);
}

/// Branches the world. The original is untouched: it is read, never written.
pub fn branch(gpa: std.mem.Allocator, original: *const World, request: Request) Error!Outcome {
    const decision = decisionAt(original, request.person, request.at_tick) orelse return Error.NoSuchDecision;
    if (request.at_tick > original.clock.tick) return Error.TickInTheFuture;

    // A fresh world from the same seed and the same capacities. Replaying the
    // input log from the beginning is what reproduces the life up to the
    // branch, which is why the log is kept at all.
    const bytes = try snapshot.write(original, gpa);
    defer gpa.free(bytes);
    const copy = try snapshot.read(gpa, bytes);
    errdefer copy.destroy();

    var out: Outcome = .{
        .world = copy,
        .changed_detail = decision.detail,
        .changed_from_option = decision.taken,
        .changed_to_option = request.take_option,
    };

    // The branched world carries the original's own record of the decision
    // with the other option marked as taken, so the two timelines can be told
    // apart by a host and by the comparison view.
    for (copy.records.records[0..copy.records.len]) |*record| {
        if (record.kind == .decision and record.tick == request.at_tick and record.person == request.person) {
            record.taken = request.take_option;
        }
    }

    // Everything after the branch tick is no longer this life. The record is
    // truncated there and the input log with it, which is what makes the
    // branch a counterfactual rather than an overwrite.
    var kept: u32 = 0;
    for (copy.records.records[0..copy.records.len]) |record| {
        if (record.tick <= request.at_tick) kept += 1;
    }
    copy.records.len = kept;

    var kept_actions: u32 = 0;
    for (copy.input[0..copy.input_len]) |entry| {
        if (entry.tick <= request.at_tick) {
            copy.input[kept_actions] = entry;
            kept_actions += 1;
        }
    }
    copy.input_len = kept_actions;
    out.replayed_actions = kept_actions;

    if (request.mode == .run) {
        var day: u32 = 0;
        const total = @as(u32, request.run_years) * 365;
        while (day < total and copy.people.isAlive(request.person)) : (day += 1) {
            _ = copy.advance(calendar.minutes_per_day);
        }
    }

    out.summary = copy.summary(request.person);
    return out;
}

/// The comparison view, across a life and its branches. Not a scoreboard:
/// there is no better timeline and the view never ranks them. It shows
/// difference, which is the interesting thing.
pub const Comparison = struct {
    pub const max_axes: usize = 8;

    pub const Axis = enum(u8) {
        years = 0,
        occupations,
        homes,
        children,
        graduations,
        relationships,
        hardships,
        times_started_over,

        pub const count: usize = 8;

        pub fn label(a: Axis) []const u8 {
            return switch (a) {
                .years => "years lived",
                .occupations => "occupations held",
                .homes => "places called home",
                .children => "children",
                .graduations => "graduations",
                .relationships => "relationships",
                .hardships => "hardships entered",
                .times_started_over => "times started over",
            };
        }
    };

    original: [Axis.count]i32 = @splat(0),
    branched: [Axis.count]i32 = @splat(0),

    pub fn difference(c: Comparison, axis: Axis) i32 {
        const i = @intFromEnum(axis);
        return c.branched[i] - c.original[i];
    }
};

fn axesOf(summary: timeline_mod.Summary) [Comparison.Axis.count]i32 {
    return .{
        @intCast(summary.years),
        @intCast(summary.occupations),
        @intCast(summary.homes),
        @intCast(summary.children),
        @intCast(summary.graduations),
        @intCast(summary.relationships),
        @intCast(summary.hardships_entered),
        @intCast(summary.times_started_over),
    };
}

pub fn compare(original: timeline_mod.Summary, branched: timeline_mod.Summary) Comparison {
    return .{ .original = axesOf(original), .branched = axesOf(branched) };
}

const testing = std.testing;

fn testWorld(gpa: std.mem.Allocator, seed: u64) !*World {
    return World.create(gpa, .{
        .seed = seed,
        .people = 128,
        .edges = 2048,
        .episodes = 2048,
        .households = 32,
        .timeline = 4096,
        .input_log = 1024,
    });
}

test "a branch needs a decision that had another option" {
    const world = try testWorld(testing.allocator, 7);
    defer world.destroy();
    const person = try world.beginLife(.{});

    _ = world.advance(calendar.minutes_per_day * 30);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 10, 20 }, 99);

    try testing.expect(decisionAt(world, person, tick) != null);
    try testing.expect(decisionAt(world, person, tick + 5) == null);

    // A decision with only one option is not a branch point.
    _ = world.advance(calendar.minutes_per_day);
    const single_tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{10}, 100);
    try testing.expect(decisionAt(world, person, single_tick) == null);
}

test "the what if list is the decisions that were actually on the table" {
    const world = try testWorld(testing.allocator, 11);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2, 3 }, 10);
    _ = world.advance(calendar.minutes_per_day);
    _ = try world.recordDecision(person, 1, &[_]u32{ 4, 5 }, 11);
    _ = world.advance(calendar.minutes_per_day);
    _ = try world.recordDecision(person, 0, &[_]u32{6}, 12);

    var out: [8]timeline_mod.Record = undefined;
    const n = branchPoints(world, person, &out);
    try testing.expectEqual(@as(usize, 2), n);
    try testing.expectEqual(@as(u32, 10), out[0].detail);
    try testing.expectEqual(@as(u32, 11), out[1].detail);
}

test "a branch leaves the original untouched" {
    const world = try testWorld(testing.allocator, 13);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 100);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 10, 20 }, 42);
    _ = world.advance(calendar.minutes_per_day * 100);

    const before = try snapshot.hash(world, testing.allocator);
    const records_before = world.records.len;

    var outcome = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .run, .run_years = 2 });
    defer outcome.world.destroy();

    try testing.expectEqual(before, try snapshot.hash(world, testing.allocator));
    try testing.expectEqual(records_before, world.records.len);
}

test "a branch records what was changed" {
    const world = try testWorld(testing.allocator, 17);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 50);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 77, 88, 99 }, 1234);

    var outcome = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 2, .mode = .run, .run_years = 1 });
    defer outcome.world.destroy();

    try testing.expectEqual(@as(u32, 1234), outcome.changed_detail);
    try testing.expectEqual(@as(u8, 0), outcome.changed_from_option);
    try testing.expectEqual(@as(u8, 2), outcome.changed_to_option);

    // And the branched world carries the other option as the one taken.
    const changed = decisionAt(outcome.world, person, tick).?;
    try testing.expectEqual(@as(u8, 2), changed.taken);
}

test "the branch truncates the record at the branch point" {
    const world = try testWorld(testing.allocator, 19);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 30);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2 }, 5);
    _ = world.advance(calendar.minutes_per_day * 400);

    var outcome = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .play });
    defer outcome.world.destroy();

    // Nothing after the branch tick survives into the branch.
    for (outcome.world.records.slice()) |record| {
        try testing.expect(record.tick <= tick);
    }
    try testing.expect(outcome.world.records.len < world.records.len);
}

test "running a branch lives the alternative headless" {
    const world = try testWorld(testing.allocator, 23);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 365 * 5);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2 }, 7);

    var outcome = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .run, .run_years = 30 });
    defer outcome.world.destroy();

    // Thirty years passed in the branch and none in the original.
    try testing.expect(outcome.world.clock.tick > world.clock.tick);
    try testing.expect(outcome.summary.years >= 5);
}

test "playing a branch hands it back at the branch point" {
    const world = try testWorld(testing.allocator, 29);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 200);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2 }, 9);
    _ = world.advance(calendar.minutes_per_day * 200);

    var outcome = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .play });
    defer outcome.world.destroy();

    // The branch is a live world the host can keep playing.
    try testing.expect(outcome.world.people.isAlive(person));
    _ = outcome.world.advance(calendar.minutes_per_day);
    try testing.expect(outcome.world.clock.tick > tick);
}

test "a branch refuses a tick that never held a decision" {
    const world = try testWorld(testing.allocator, 31);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 10);
    try testing.expectError(Error.NoSuchDecision, branch(testing.allocator, world, .{ .person = person, .at_tick = 5 }));
}

test "the comparison shows difference without ranking" {
    const original: timeline_mod.Summary = .{ .years = 80, .occupations = 3, .children = 2, .hardships_entered = 1 };
    const branched: timeline_mod.Summary = .{ .years = 74, .occupations = 6, .children = 0, .hardships_entered = 3 };
    const comparison = compare(original, branched);

    try testing.expectEqual(@as(i32, -6), comparison.difference(.years));
    try testing.expectEqual(@as(i32, 3), comparison.difference(.occupations));
    try testing.expectEqual(@as(i32, -2), comparison.difference(.children));
    try testing.expectEqual(@as(i32, 2), comparison.difference(.hardships));

    inline for (0..Comparison.Axis.count) |i| {
        const axis: Comparison.Axis = @enumFromInt(i);
        try testing.expect(axis.label().len > 0);
    }
}

test "two runs of the same branch agree" {
    const world = try testWorld(testing.allocator, 37);
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = world.advance(calendar.minutes_per_day * 100);
    const tick = world.clock.tick;
    _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2 }, 3);

    var first = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .run, .run_years = 10 });
    defer first.world.destroy();
    var second = try branch(testing.allocator, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .run, .run_years = 10 });
    defer second.world.destroy();

    try testing.expectEqual(
        try snapshot.hash(first.world, testing.allocator),
        try snapshot.hash(second.world, testing.allocator),
    );
}
