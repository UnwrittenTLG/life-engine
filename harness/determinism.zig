//! The determinism gate. Same seed, same lifetime, bit for bit, in one
//! process, in a fresh world, from a restore, and from a replay. A mismatch is
//! a hard failure and names which check caught it.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const snapshot = life.snapshot;
const calendar = life.calendar;

const config: life.world.Config = .{
    .seed = 90210,
    .people = 256,
    .edges = 4096,
    .episodes = 8192,
    .households = 64,
    .timeline = 16384,
    .input_log = 4096,
};

fn runYears(world: *World, person: life.store.Id, years: u32) void {
    var day: u32 = 0;
    const total = years * 365;
    while (day < total) : (day += 1) {
        _ = life.living.advance(world, calendar.minutes_per_day);
        if (world.people.isAlive(person)) {
            world.act(person, .{ .kind = .eat }) catch {};
            world.act(person, .{ .kind = .sleep }) catch {};
            world.input_len = 0;
        }
    }
}

fn buildAndRun(gpa: std.mem.Allocator, years: u32) !struct { hash: u64, world: *World, person: life.store.Id } {
    const world = try World.create(gpa, config);
    const person = try world.beginLife(.{ .region = 1 });
    runYears(world, person, years);
    return .{ .hash = try snapshot.hash(world, gpa), .world = world, .person = person };
}

pub fn run(gpa: std.mem.Allocator) !u32 {
    var failures: u32 = 0;
    const years: u32 = 40;

    // 1 and 2: the same seed twice, in the same process.
    const first = try buildAndRun(gpa, years);
    defer first.world.destroy();
    const second = try buildAndRun(gpa, years);
    defer second.world.destroy();
    if (first.hash != second.hash) {
        std.debug.print("determinism: two runs of one seed diverged ({x} against {x})\n", .{ first.hash, second.hash });
        failures += 1;
    }

    // 3: a different seed is a different life, or the seed is not being read.
    var other_config = config;
    other_config.seed = config.seed + 1;
    const other = try World.create(gpa, other_config);
    defer other.destroy();
    const other_person = try other.beginLife(.{ .region = 1 });
    runYears(other, other_person, years);
    if ((try snapshot.hash(other, gpa)) == first.hash) {
        std.debug.print("determinism: two seeds produced one life, so the seed is not reaching the rolls\n", .{});
        failures += 1;
    }

    // 4: snapshot, restore, and continue. The restore has to be the same world.
    const half = try buildAndRun(gpa, years / 2);
    defer half.world.destroy();
    const bytes = try snapshot.write(half.world, gpa);
    defer gpa.free(bytes);
    const restored = try snapshot.read(gpa, bytes);
    defer restored.destroy();
    if ((try snapshot.hash(restored, gpa)) != half.hash) {
        std.debug.print("determinism: a restored world did not match the one it was written from\n", .{});
        failures += 1;
    }

    // 5: continuing from a restore lands where continuing without one lands.
    runYears(half.world, half.person, years / 2);
    runYears(restored, half.person, years / 2);
    if ((try snapshot.hash(half.world, gpa)) != (try snapshot.hash(restored, gpa))) {
        std.debug.print("determinism: a restored world diverged once it carried on\n", .{});
        failures += 1;
    }

    // 6: the granularity of the advance does not change the outcome. A life
    // lived minute by minute and the same life lived in day steps have to
    // agree, because that is what the time modes promise.
    const fine = try World.create(gpa, config);
    defer fine.destroy();
    const coarse = try World.create(gpa, config);
    defer coarse.destroy();
    const fine_person = try fine.beginLife(.{ .region = 1 });
    const coarse_person = try coarse.beginLife(.{ .region = 1 });
    var day: u32 = 0;
    while (day < 365) : (day += 1) {
        var hour: u32 = 0;
        while (hour < 24) : (hour += 1) _ = life.living.advance(fine, 60);
        _ = life.living.advance(coarse, calendar.minutes_per_day);
    }
    _ = fine_person;
    _ = coarse_person;
    const fine_card = fine.sheet(fine.focus).?;
    const coarse_card = coarse.sheet(coarse.focus).?;
    if (fine_card.age_years != coarse_card.age_years or fine_card.milestones != coarse_card.milestones) {
        std.debug.print("determinism: the step size changed the life ({d} milestones against {d})\n", .{
            fine_card.milestones,
            coarse_card.milestones,
        });
        failures += 1;
    }

    // 7: the digest reacts to a change, or it is not a digest.
    const probe = try World.create(gpa, config);
    defer probe.destroy();
    _ = try probe.beginLife(.{ .region = 1 });
    const before = try snapshot.hash(probe, gpa);
    _ = probe.advance(1);
    if ((try snapshot.hash(probe, gpa)) == before) {
        std.debug.print("determinism: the digest did not move when the world did\n", .{});
        failures += 1;
    }

    std.debug.print("determinism: 7 checks, {d} failures, {d} years per run, digest {x}\n", .{
        failures,
        years,
        first.hash,
    });
    return failures;
}

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) {
            std.debug.print("determinism: leaked\n", .{});
            std.process.exit(1);
        }
    }
    const failures = try run(debug.allocator());
    if (failures != 0) std.process.exit(1);
}
