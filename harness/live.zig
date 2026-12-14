//! Lives one life, start to finish, with no renderer, and prints it. This is
//! the truth of the engine: if a life does not read as a life here, no amount
//! of rendering will fix it.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;
const fixed = life.fixed;

const Options = struct {
    seed: u64 = 1,
    region: u16 = 1,
    income_cents: u32 = 300_000,
    verbose: bool = true,
    max_years: u32 = 120,
};

pub fn liveOne(gpa: std.mem.Allocator, options: Options) !life.timeline.Summary {
    var world = try World.create(gpa, .{
        .seed = options.seed,
        .people = 256,
        .edges = 4096,
        .episodes = 8192,
        .episodes_per_person = 64,
        .households = 64,
        .timeline = 16384,
        .events = 256,
        .input_log = 1024,
    });
    defer world.destroy();

    const person = try world.beginLife(.{
        .region = options.region,
        .household_income_cents = options.income_cents,
    });

    var last_stage = life.store.Stage.birth;
    var year: u32 = 0;
    while (year < options.max_years and world.people.isAlive(person)) : (year += 1) {
        var day: u32 = 0;
        while (day < 365 and world.people.isAlive(person)) : (day += 1) {
            _ = life.living.advance(world, calendar.minutes_per_day);

            // A life is lived, not watched: the person eats, sleeps, washes and
            // sees the people they live with.
            if (world.people.isAlive(person)) {
                world.act(person, .{ .kind = .sleep }) catch {};
                world.act(person, .{ .kind = .eat }) catch {};
                world.act(person, .{ .kind = .wash }) catch {};
                var mates: [12]life.store.Id = undefined;
                const n = world.households.housemates(&world.people, person, &mates);
                if (n > 0) {
                    const pick = mates[@intCast(life.rng.below(
                        life.rng.derive(options.seed, person, world.clock.tick, .relation_response),
                        n,
                    ))];
                    world.act(person, .{ .kind = .talk, .target = pick }) catch {};
                }
                world.input_len = 0;
            }
        }

        if (options.verbose) {
            if (world.sheet(person)) |card| {
                if (card.stage != last_stage) {
                    last_stage = card.stage;
                    const date = calendar.dateOfMinute(world.now());
                    std.debug.print("{d}  age {d:>3}  {s}\n", .{
                        date.year,
                        card.age_years,
                        life.aging.stageLabel(card.stage),
                    });
                }
            }
        }
    }

    const summary = world.summary(person);
    if (options.verbose) {
        const idx = world.people.resolve(person).?;
        const card = world.sheet(person).?;
        const born = calendar.dateOfMinute(summary.born_minute);
        const died = calendar.dateOfMinute(if (summary.died_minute > 0) summary.died_minute else world.now());
        std.debug.print(
            \\
            \\A LIFE REMEMBERED
            \\
            \\{s} {s}
            \\{d} to {d}, {d} years
            \\
            \\cause of death      {s}
            \\places called home  {d}
            \\relationships       {d}
            \\memories held       {d}
            \\moments recorded    {d}
            \\standing            {s}
            \\
        , .{
            life.names.givenName(card.given_name),
            life.names.familyName(card.family_name),
            born.year,
            died.year,
            summary.years,
            life.mortality.causeLabel(@enumFromInt(world.people.death_cause[idx])),
            summary.homes + 1,
            card.relationships,
            card.memories,
            world.records.len,
            life.immigration.Status.label(world.papers[idx].status),
        });
    }
    return summary;
}

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) {
            std.debug.print("live: leaked\n", .{});
            std.process.exit(1);
        }
    }
    const gpa = debug.allocator();

    const summary = try liveOne(gpa, .{ .seed = 20261211 });
    if (summary.years == 0) {
        std.debug.print("live: the life did not run\n", .{});
        std.process.exit(1);
    }
    std.debug.print("live: one life, {d} years, clean\n", .{summary.years});
}
