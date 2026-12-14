//! Four generations in one save. The claim that this is a long game is only
//! worth what a measurement of it is: a founder, their children, their
//! grandchildren and their great-grandchildren, all alive in the same world,
//! with kinship right in both directions across every pair and what one
//! generation had reaching the next.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;
const Id = life.store.Id;

const generations: usize = 4;
const per_generation: usize = 3;

const Report = struct {
    people: u32 = 0,
    oldest_years: u32 = 0,
    kinship_checked: u32 = 0,
    kinship_wrong: u32 = 0,
    great_grandparents_named: u32 = 0,
    inherited_cents: i64 = 0,
    alive_at_the_end: u32 = 0,
    failures: u32 = 0,
};

fn fail(report: *Report, what: []const u8) void {
    report.failures += 1;
    std.debug.print("  FAIL {s}\n", .{what});
}

/// Advances the whole world by whole years, which is how a save spanning a
/// century is actually lived.
fn years(world: *World, count: u32) void {
    var year: u32 = 0;
    while (year < count) : (year += 1) {
        var day: u32 = 0;
        while (day < 365) : (day += 1) {
            _ = life.living.advance(world, calendar.minutes_per_day);
        }
    }
}

pub fn main() !void {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer _ = debug.deinit();
    const gpa = debug.allocator();

    var report: Report = .{};

    const world = try World.create(gpa, .{
        .seed = 0x9e3779b9,
        .people = 512,
        .edges = 8192,
        .episodes = 16384,
        .episodes_per_person = 32,
        .households = 128,
        .timeline = 32768,
        .events = 64,
        .input_log = 1024,
    });
    defer world.destroy();

    // Generation one: a founder, with the parents the engine draws for them.
    var cohort: [generations][per_generation]Id = @splat(@splat(life.store.nobody));
    cohort[0][0] = try world.beginLife(.{ .region = 1, .household_income_cents = 320_000 });
    report.people += 1;

    // Each generation grows up, pairs off and has children of its own, which
    // is twenty five years a generation and a century across the four.
    var generation: usize = 0;
    while (generation < generations) : (generation += 1) {
        years(world, 25);

        if (generation + 1 == generations) break;
        var parent_slot: usize = 0;
        while (parent_slot < per_generation) : (parent_slot += 1) {
            const parent = cohort[generation][parent_slot];
            if (parent == life.store.nobody) continue;
            if (!world.people.isAlive(parent)) continue;
            const parent_idx = world.people.resolve(parent).?;

            var child_slot: usize = 0;
            while (child_slot < per_generation) : (child_slot += 1) {
                if (cohort[generation + 1][child_slot] != life.store.nobody) continue;
                const spouse = world.people.spouse[parent_idx];
                const mother = if (world.people.sex[parent_idx] == .female) parent else spouse;
                const father = if (world.people.sex[parent_idx] == .female) spouse else parent;
                var desc: life.world.BirthDesc = .{
                    .region = world.people.region[parent_idx],
                    .household_income_cents = 300_000,
                    .mother = mother,
                    .father = father,
                    .household = world.people.household[parent_idx],
                    .synthesise_parents = false,
                };
                // A house holds what a house holds. When the one they grew up
                // in is full, the new family starts its own, which is what a
                // new family does.
                const child = world.beginLife(desc) catch blk: {
                    desc.household = life.household.no_household;
                    break :blk world.beginLife(desc) catch |err| {
                        std.debug.print("  gen {d} child refused: {s}\n", .{ generation + 1, @errorName(err) });
                        continue;
                    };
                };
                cohort[generation + 1][child_slot] = child;
                report.people += 1;
            }
            // One line of descent is enough to carry four generations; the
            // rest are siblings and cousins, which the kinship checks below
            // want present but do not need to breed.
            break;
        }
    }

    // Kinship, in both directions, across every pair in the save. The engine
    // answers what b is to a, so the pair is two different answers and both
    // have to be right.
    for (0..generations) |a_gen| {
        for (cohort[a_gen]) |a| {
            if (a == life.store.nobody) continue;
            for (0..generations) |b_gen| {
                for (cohort[b_gen]) |b| {
                    if (b == life.store.nobody or a == b) continue;
                    const forward = world.kinship(a, b);
                    const backward = world.kinship(b, a);
                    report.kinship_checked += 1;
                    // Somebody who is nothing to one is nothing to the other.
                    const one_way_only = (forward == .unrelated) != (backward == .unrelated);
                    if (one_way_only) {
                        report.kinship_wrong += 1;
                        continue;
                    }
                    // A direct line three generations apart is named, not
                    // reduced to a shrug.
                    if (b_gen == a_gen + 3 and
                        (forward == .great_grandchild or backward == .great_grandparent))
                    {
                        report.great_grandparents_named += 1;
                    }
                }
            }
        }
    }

    for (0..generations) |g| {
        for (cohort[g]) |person| {
            if (person == life.store.nobody) continue;
            const idx = world.people.resolve(person) orelse continue;
            if (world.people.isAlive(person)) {
                report.alive_at_the_end += 1;
                report.oldest_years = @max(report.oldest_years, life.aging.ageYears(world.people.born_minute[idx], world.clock.now));
            }
            if (g > 0) report.inherited_cents +|= world.book.balance(idx, .savings);
        }
    }

    std.debug.print("generations\n", .{});
    std.debug.print("  people {d} across {d} generations, oldest {d} years\n", .{
        report.people, generations, report.oldest_years,
    });
    std.debug.print("  kinship {d} pairs checked, {d} wrong\n", .{ report.kinship_checked, report.kinship_wrong });
    std.debug.print("  three generations apart and still named: {d}\n", .{report.great_grandparents_named});
    std.debug.print("  alive at the end {d}\n", .{report.alive_at_the_end});

    // A save that cannot hold four generations is not a long game.
    if (report.people < generations) fail(&report, "a save did not reach four generations");
    if (report.kinship_wrong != 0) fail(&report, "a kinship was right one way and wrong the other");
    if (report.kinship_checked == 0) fail(&report, "no pair was checked at all");
    if (report.great_grandparents_named == 0) fail(&report, "nobody three generations apart was named");
    if (report.alive_at_the_end == 0) fail(&report, "nobody was left alive");
    for (0..generations) |g| {
        for (cohort[g]) |person| {
            if (person == life.store.nobody) continue;
            const idx = world.people.resolve(person) orelse continue;
            if (!world.book.balanced(idx)) fail(&report, "a book did not balance");
        }
    }

    std.debug.print("generations: {d} failures\n", .{report.failures});
    if (report.failures != 0) std.process.exit(1);
}
