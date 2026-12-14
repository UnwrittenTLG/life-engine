//! The running scenario leak gate. A full lifetime, with every subsystem in
//! it, under a leak checking allocator that reports at teardown.
//!
//! The unit tests prove no tested path leaks. This proves the real thing does
//! not either: a world created, a life lived to its end, saved, restored,
//! branched, and every one of them destroyed.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    const gpa = debug.allocator();

    var scenarios: u32 = 0;

    // One whole life, lived out.
    {
        const world = try World.create(gpa, .{
            .seed = 909,
            .people = 256,
            .edges = 4096,
            .episodes = 8192,
            .households = 64,
            .timeline = 65535,
            .input_log = 4096,
        });
        defer world.destroy();
        const person = try world.beginLife(.{ .region = 1 });

        var year: u32 = 0;
        while (year < 120 and world.people.isAlive(person)) : (year += 1) {
            var day: u32 = 0;
            while (day < 365 and world.people.isAlive(person)) : (day += 1) {
                world.act(person, .{ .kind = .sleep }) catch {};
                world.act(person, .{ .kind = .eat }) catch {};
                world.input_len = 0;
                _ = life.living.advance(world, calendar.minutes_per_day);
            }
        }
        scenarios += 1;

        // Saved, restored, and the restore destroyed.
        const bytes = try life.snapshot.write(world, gpa);
        defer gpa.free(bytes);
        const restored = try life.snapshot.read(gpa, bytes);
        restored.destroy();
        scenarios += 1;
    }

    // A branch, which allocates a whole second world.
    {
        const world = try World.create(gpa, .{ .seed = 911, .people = 128, .edges = 2048, .episodes = 2048, .households = 32, .timeline = 8192, .input_log = 1024 });
        defer world.destroy();
        const person = try world.beginLife(.{ .region = 2 });
        var day: u32 = 0;
        while (day < 400) : (day += 1) _ = life.living.advance(world, calendar.minutes_per_day);
        const tick = world.clock.tick;
        _ = try world.recordDecision(person, 0, &[_]u32{ 1, 2 }, 7);

        var outcome = try life.branch.branch(gpa, world, .{ .person = person, .at_tick = tick, .take_option = 1, .mode = .run, .run_years = 5 });
        outcome.world.destroy();
        scenarios += 1;
    }

    // A world that was filled to its bounds, which is where a pool leak hides.
    {
        const world = try World.create(gpa, .{ .seed = 913, .people = 64, .edges = 128, .episodes = 128, .households = 8, .timeline = 256, .input_log = 32, .events = 8 });
        defer world.destroy();
        var made: u32 = 0;
        while (made < 100) : (made += 1) {
            _ = world.beginLife(.{ .region = 1 }) catch break;
        }
        var day: u32 = 0;
        while (day < 2000) : (day += 1) _ = life.living.advance(world, calendar.minutes_per_day);
        scenarios += 1;
    }

    const leaked = debug.deinit() == .leak;
    std.debug.print("leak: {d} running scenarios, {s}\n", .{ scenarios, if (leaked) "LEAKED" else "clean" });
    if (leaked) std.process.exit(1);
}
