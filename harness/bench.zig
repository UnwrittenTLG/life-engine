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

const Case = struct {
    name: []const u8,
    small: u64,
    large: u64,
    ratio_limit: f64,
    /// What the population multiple was between the two measurements.
    population_multiple: f64,
};

fn report(case: Case) bool {
    const small: f64 = @floatFromInt(@max(case.small, 1));
    const large: f64 = @floatFromInt(@max(case.large, 1));
    const ratio = large / small;
    const ok = ratio <= case.ratio_limit;
    std.debug.print("  {s:<44} {d:>9} ns -> {d:>9} ns  x{d:.2} (limit x{d:.2}) {s}\n", .{
        case.name,
        case.small,
        case.large,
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
    var fine_small: u64 = 0;
    var fine_large: u64 = 0;
    for ([_]u32{ 60, 600 }, 0..) |population, which| {
        const world = try World.create(gpa, .{ .seed = 1, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 4096 });
        defer world.destroy();
        const focus = try world.beginLife(.{ .region = 1 });
        _ = focus;
        try populate(world, population, 3);

        var warm: u32 = 0;
        while (warm < 64) : (warm += 1) _ = world.advance(1);
        const start = std.Io.Timestamp.now(io, .awake);
        var i: u32 = 0;
        while (i < 2048) : (i += 1) _ = world.advance(1);
        const elapsed = nanosSince(io, start) / 2048;
        if (which == 0) fine_small = elapsed else fine_large = elapsed;
    }
    if (!report(.{ .name = "fine tick against distant population", .small = fine_small, .large = fine_large, .ratio_limit = 2.0, .population_multiple = 10 })) failures += 1;

    // A coarse tick is linear in the named people and nothing worse. Ten times
    // the population is allowed about ten times the cost, with headroom.
    var coarse_small: u64 = 0;
    var coarse_large: u64 = 0;
    for ([_]u32{ 60, 600 }, 0..) |population, which| {
        const world = try World.create(gpa, .{ .seed = 2, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 65535 });
        defer world.destroy();
        try populate(world, population, 2);

        var warm: u32 = 0;
        while (warm < 8) : (warm += 1) _ = world.advance(calendar.minutes_per_day);
        const start = std.Io.Timestamp.now(io, .awake);
        var i: u32 = 0;
        while (i < 128) : (i += 1) _ = world.advance(calendar.minutes_per_day);
        const elapsed = nanosSince(io, start) / 128;
        if (which == 0) coarse_small = elapsed else coarse_large = elapsed;
    }
    if (!report(.{ .name = "coarse tick against named population", .small = coarse_small, .large = coarse_large, .ratio_limit = 16.0, .population_multiple = 10 })) failures += 1;

    // A relationship read is bounded by the degree cap, not by how many people
    // exist, so the same read against ten times the population must not move.
    var edge_small: u64 = 0;
    var edge_large: u64 = 0;
    for ([_]u32{ 60, 600 }, 0..) |population, which| {
        const world = try World.create(gpa, .{ .seed = 3, .people = population + 16, .edges = population * 8, .episodes = population * 8, .households = population, .timeline = 4096 });
        defer world.destroy();
        const person = try world.beginLife(.{ .region = 1 });
        try populate(world, population, 1);
        const mother = world.people.mother[world.people.resolve(person).?];

        const start = std.Io.Timestamp.now(io, .awake);
        var i: u32 = 0;
        var sink: u64 = 0;
        while (i < 100_000) : (i += 1) {
            if (world.edges.get(&world.people, person, mother, world.today())) |edge| sink +%= @intCast(edge.closeness);
        }
        std.mem.doNotOptimizeAway(sink);
        const elapsed = nanosSince(io, start) / 100_000;
        if (which == 0) edge_small = elapsed else edge_large = elapsed;
    }
    if (!report(.{ .name = "relationship read against population", .small = edge_small, .large = edge_large, .ratio_limit = 2.0, .population_multiple = 10 })) failures += 1;

    // A whole lifetime, headless, is the number the entire project is built
    // on: it has to be fast enough that ten thousand of them are a test.
    {
        const world = try World.create(gpa, .{ .seed = 4, .people = 128, .edges = 2048, .episodes = 4096, .households = 32, .timeline = 16384 });
        defer world.destroy();
        const person = try world.beginLife(.{ .region = 1 });
        const start = std.Io.Timestamp.now(io, .awake);
        var day: u32 = 0;
        while (day < 365 * 90) : (day += 1) _ = world.advance(calendar.minutes_per_day);
        const elapsed = nanosSince(io, start);
        _ = person;
        const ms = elapsed / 1_000_000;
        std.debug.print("  {s:<44} {d} ms for ninety years\n", .{ "one lifetime, headless", ms });
        if (ms > 1000) {
            std.debug.print("bench: a lifetime took longer than a second, which breaks the fuzzer\n", .{});
            failures += 1;
        }
    }

    std.debug.print("bench: 4 measurements, {d} failures\n", .{failures});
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
