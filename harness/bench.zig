//! The Big-O gate. Every claim in the engine's own notes about what a tick
//! costs is measured here, at the population sizes the design targets, and a
//! change that makes a hot path asymptotically worse fails even when the
//! absolute number still looks fine at the test size.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;
const Id = life.store.Id;

fn nanosSince(io: std.Io, from: std.Io.Timestamp) u64 {
    const to = std.Io.Timestamp.now(io, .awake);
    const delta = from.durationTo(to);
    return @intCast(@max(delta.nanoseconds, 0));
}

fn populate(world: *World, people: u32, distance: u8) !void {
    var made: u32 = 0;
    while (made < people) : (made += 3) {
        const person = world.beginLife(.{ .region = 1 }) catch break;
        const idx = world.people.resolve(person).?;
        world.setDistance(person, distance);
        world.setDistance(world.people.mother[idx], distance);
        world.setDistance(world.people.father[idx], distance);
    }
}

/// The cost of one step at each population, measured interleaved. Two numbers
/// taken minutes apart answer how the machine drifted as much as how the
/// engine scales, so each attempt measures both sizes back to back and the
/// best attempt wins: a scheduler can only ever make a window look slower.
fn interleaved(
    worlds: [2]*World,
    io: std.Io,
    step_minutes: u64,
    iterations: u32,
    attempts: u32,
    inside_one_day: bool,
) [2]u64 {
    var best: [2]u64 = @splat(std.math.maxInt(u64));
    var attempt: u32 = 0;
    while (attempt < attempts) : (attempt += 1) {
        for (worlds, 0..) |world, which| {
            // A day boundary is the coarse pass, so a window that claims to
            // measure the fine cadence starts at midnight and ends before the
            // next one.
            if (inside_one_day) {
                _ = world.advance(calendar.minutes_per_day - world.clock.now % calendar.minutes_per_day);
                var warm: u32 = 0;
                while (warm < 64) : (warm += 1) _ = world.advance(step_minutes);
            }
            const start = std.Io.Timestamp.now(io, .awake);
            var i: u32 = 0;
            while (i < iterations) : (i += 1) {
                const due = world.advance(step_minutes);
                if (inside_one_day) std.debug.assert(due.days == 0);
            }
            best[which] = @min(best[which], nanosSince(io, start));
        }
    }
    return best;
}

const Case = struct {
    name: []const u8,
    /// The whole measured window, undivided: a per-operation cost rounded to
    /// whole nanoseconds quantises a ratio and reports an artifact.
    small: u64,
    large: u64,
    /// Operations inside each window, for the printed per-operation cost.
    ops: u64,
    ratio_limit: f64,
    /// What the population multiple was between the two measurements.
    population_multiple: f64,
};

fn report(case: Case) bool {
    const small: f64 = @floatFromInt(@max(case.small, 1));
    const large: f64 = @floatFromInt(@max(case.large, 1));
    const ops: f64 = @floatFromInt(@max(case.ops, 1));
    const ratio = large / small;
    const ok = ratio <= case.ratio_limit;
    std.debug.print("  {s:<44} {d:>9.1} ns -> {d:>9.1} ns  x{d:.2} (limit x{d:.2}) {s}\n", .{
        case.name,
        small / ops,
        large / ops,
        ratio,
        case.ratio_limit,
        if (ok) "ok" else "OVER",
    });
    return ok;
}

pub fn run(gpa: std.mem.Allocator, io: std.Io) !u32 {
    var failures: u32 = 0;
    std.debug.print("bench: scaling\n", .{});

    // A fine tick costs the people present, and nothing for the rest of the
    // country. Ten times the distant population must not move it.
    var fine: [2]u64 = undefined;
    {
        var worlds: [2]*World = undefined;
        for ([_]u32{ 60, 600 }, 0..) |population, which| {
            worlds[which] = try World.create(gpa, .{ .seed = 1, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 4096 });
            _ = try worlds[which].beginLife(.{ .region = 1 });
            try populate(worlds[which], population, 3);
        }
        defer for (worlds) |world| world.destroy();
        fine = interleaved(worlds, io, 1, 1024, 8, true);
    }
    if (!report(.{ .name = "fine tick against distant population", .small = fine[0], .large = fine[1], .ops = 1024, .ratio_limit = 2.0, .population_multiple = 10 })) failures += 1;

    // A coarse tick is linear in the named people and nothing worse. Ten times
    // the population is allowed about ten times the cost, with headroom.
    var coarse: [2]u64 = undefined;
    {
        var worlds: [2]*World = undefined;
        for ([_]u32{ 60, 600 }, 0..) |population, which| {
            worlds[which] = try World.create(gpa, .{ .seed = 2, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 65535 });
            try populate(worlds[which], population, 2);
        }
        defer for (worlds) |world| world.destroy();
        coarse = interleaved(worlds, io, calendar.minutes_per_day, 128, 8, false);
    }
    if (!report(.{ .name = "coarse tick against named population", .small = coarse[0], .large = coarse[1], .ops = 128, .ratio_limit = 16.0, .population_multiple = 10 })) failures += 1;

    // A relationship read is bounded by the degree cap, not by how many people
    // exist, so the same read against ten times the population must not move.
    var edge: [2]u64 = @splat(std.math.maxInt(u64));
    {
        var worlds: [2]*World = undefined;
        var mothers: [2]Id = undefined;
        var people: [2]Id = undefined;
        for ([_]u32{ 60, 600 }, 0..) |population, which| {
            worlds[which] = try World.create(gpa, .{ .seed = 3, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 4096 });
            people[which] = try worlds[which].beginLife(.{ .region = 1 });
            try populate(worlds[which], population, 1);
            mothers[which] = worlds[which].people.mother[worlds[which].people.resolve(people[which]).?];
        }
        defer for (worlds) |world| world.destroy();

        var attempt: u32 = 0;
        while (attempt < 12) : (attempt += 1) {
            for (worlds, 0..) |world, which| {
                const begin = std.Io.Timestamp.now(io, .awake);
                var i: u32 = 0;
                var sink: u64 = 0;
                while (i < 100_000) : (i += 1) {
                    if (world.edges.get(&world.people, people[which], mothers[which], world.today())) |found| sink +%= @intCast(found.closeness);
                }
                std.mem.doNotOptimizeAway(sink);
                edge[which] = @min(edge[which], nanosSince(io, begin));
            }
        }
    }
    if (!report(.{ .name = "relationship read against population", .small = edge[0], .large = edge[1], .ops = 100_000, .ratio_limit = 2.0, .population_multiple = 10 })) failures += 1;

    // A whole lifetime, headless, is the number the entire project is built
    // on: it has to be fast enough that ten thousand of them are a test.
    {
        var best_ms: u64 = std.math.maxInt(u64);
        var attempt: u32 = 0;
        while (attempt < 3) : (attempt += 1) {
            const world = try World.create(gpa, .{ .seed = 4, .people = 128, .edges = 2048, .episodes = 4096, .households = 32, .timeline = 16384 });
            defer world.destroy();
            _ = try world.beginLife(.{ .region = 1 });
            const begin = std.Io.Timestamp.now(io, .awake);
            var day: u32 = 0;
            while (day < 365 * 90) : (day += 1) _ = world.advance(calendar.minutes_per_day);
            best_ms = @min(best_ms, nanosSince(io, begin) / 1_000_000);
        }
        std.debug.print("  {s:<44} {d} ms for ninety years\n", .{ "one lifetime, headless", best_ms });
        // Ten thousand of these is a test rather than an overnight job, and
        // the headroom above the measured cost is for a slower machine.
        if (best_ms > 250) {
            std.debug.print("bench: a lifetime took longer than a quarter second, which breaks the fuzzer\n", .{});
            failures += 1;
        }
    }

    return failures;
}

pub fn main(init: std.process.Init) !u8 {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) std.debug.print("bench: leaked\n", .{});
    }
    const failures = try run(debug.allocator(), init.io);
    return if (failures == 0) 0 else 1;
}
