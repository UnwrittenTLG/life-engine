//! The zero allocation gate. A simulation that quietly allocates inside a tick
//! is a simulation whose worst case nobody has measured, so the steady state
//! is asserted to allocate nothing at all.
//!
//! Capacity is taken once at create. Everything after that comes out of the
//! pools, and this gate is what proves it rather than the comment that says so.
const std = @import("std");
const life = @import("core");
const counting = @import("counting.zig");
const World = life.world.World;
const calendar = life.calendar;

const config: life.world.Config = .{
    .seed = 606,
    .people = 256,
    .edges = 4096,
    .episodes = 8192,
    .households = 64,
    .timeline = 65535,
    .input_log = 4096,
};

pub fn run(gpa: std.mem.Allocator) !u32 {
    var failures: u32 = 0;

    var counter: counting.Counter = .{ .backing = gpa };
    const counted = counter.allocator();

    const world = try World.create(counted, config);
    defer world.destroy();

    // Warmup: the first ticks touch pools and lists for the first time, and a
    // one time touch is not a steady state.
    const person = try world.beginLife(.{ .region = 1 });
    var warm: u32 = 0;
    while (warm < 400) : (warm += 1) _ = life.living.advance(world, calendar.minutes_per_day);

    // A fine tick, which is what a host runs many of per second.
    counter.arm();
    var minute: u32 = 0;
    while (minute < 2048) : (minute += 1) _ = world.advance(1);
    counter.disarm();
    if (counter.total() != 0) {
        std.debug.print("zeroalloc: a fine tick allocated {d} times\n", .{counter.total()});
        failures += 1;
    } else {
        std.debug.print("zeroalloc: 2048 fine ticks, {d} allocations\n", .{counter.total()});
    }

    // A coarse tick, with every lived subsystem in it: money, school, work,
    // health, hardship, events.
    counter.arm();
    var day: u32 = 0;
    while (day < 365 * 20) : (day += 1) _ = life.living.advance(world, calendar.minutes_per_day);
    counter.disarm();
    if (counter.total() != 0) {
        std.debug.print("zeroalloc: a lived day allocated {d} times\n", .{counter.total()});
        failures += 1;
    } else {
        std.debug.print("zeroalloc: twenty lived years, {d} allocations\n", .{counter.total()});
    }

    // Actions, memories and relationships, which take from pools rather than
    // from the allocator.
    counter.arm();
    var action: u32 = 0;
    while (action < 2048) : (action += 1) {
        world.act(person, .{ .kind = .eat }) catch {};
        world.act(person, .{ .kind = .talk, .target = world.people.mother[world.people.resolve(person).?] }) catch {};
        world.input_len = 0;
    }
    counter.disarm();
    if (counter.total() != 0) {
        std.debug.print("zeroalloc: an action allocated {d} times\n", .{counter.total()});
        failures += 1;
    } else {
        std.debug.print("zeroalloc: 4096 actions, {d} allocations\n", .{counter.total()});
    }

    // And the resident set does not grow: every pool is bounded, so a hundred
    // more years costs nothing.
    counter.arm();
    var year: u32 = 0;
    while (year < 100) : (year += 1) {
        var inner: u32 = 0;
        while (inner < 365) : (inner += 1) _ = life.living.advance(world, calendar.minutes_per_day);
    }
    counter.disarm();
    if (counter.total() != 0) {
        std.debug.print("zeroalloc: a hundred years allocated {d} times, {d} bytes\n", .{ counter.total(), counter.bytes_allocated });
        failures += 1;
    } else {
        std.debug.print("zeroalloc: a hundred more years, {d} allocations\n", .{counter.total()});
    }

    std.debug.print("zeroalloc: 4 measurements, {d} failures\n", .{failures});
    return failures;
}

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) {
            std.debug.print("zeroalloc: leaked\n", .{});
            std.process.exit(1);
        }
    }
    const failures = try run(debug.allocator());
    if (failures != 0) std.process.exit(1);
}
