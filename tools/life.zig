//! The life command. Drives the engine with no host at all, which is how a
//! person sees what the simulation does before any of it is drawn.
const std = @import("std");
const life = @import("core");
const World = life.world.World;
const calendar = life.calendar;

const usage =
    \\life - drive the simulation with no renderer
    \\
    \\  life run [seed] [region]     live one life and print it
    \\  life sheet [seed]            print one person's page at twenty
    \\  life timeline [seed]         print a whole life's record
    \\  life regions                 print the regions and their indices
    \\  life abi                     print the ABI version and surface
    \\
;

fn worldFor(gpa: std.mem.Allocator, seed: u64) !*World {
    return World.create(gpa, .{
        .seed = seed,
        .people = 256,
        .edges = 4096,
        .episodes = 8192,
        .households = 64,
        .timeline = 16384,
        .input_log = 1024,
    });
}

fn runYears(world: *World, person: life.store.Id, years: u32) void {
    var day: u32 = 0;
    while (day < years * 365 and world.people.isAlive(person)) : (day += 1) {
        _ = life.living.advance(world, calendar.minutes_per_day);
        if (world.people.isAlive(person)) {
            world.act(person, .{ .kind = .sleep }) catch {};
            world.act(person, .{ .kind = .eat }) catch {};
            world.input_len = 0;
        }
    }
}

fn printSheet(world: *const World, person: life.store.Id) void {
    const card = world.sheet(person) orelse {
        std.debug.print("no such person\n", .{});
        return;
    };
    const date = calendar.dateOfMinute(world.now());
    std.debug.print(
        \\{s} {s}
        \\  {d}-{d:0>2}-{d:0>2}, age {d}, {s}
        \\  region {d}, household {d}, {d} relationships, {d} memories
        \\  needs pressing {d}, penalty {d}%, isolation {d}%
        \\
    , .{
        life.names.givenName(card.given_name),
        life.names.familyName(card.family_name),
        date.year,
        date.month,
        date.day,
        card.age_years,
        life.aging.stageLabel(card.stage),
        card.region,
        card.household,
        card.relationships,
        card.memories,
        card.needs_pressing,
        @divTrunc(life.fixed.toBps(card.performance_penalty), 100),
        @divTrunc(life.fixed.toBps(card.isolation), 100),
    });

    std.debug.print("  traits\n", .{});
    for (card.traits, 0..) |value, i| {
        std.debug.print("    {s:<20} {d:>3}%\n", .{
            life.traits.label(@enumFromInt(i)),
            @divTrunc(life.fixed.toBps(value), 100),
        });
    }
    std.debug.print("  milestones\n", .{});
    var any = false;
    inline for (0..life.aging.Milestone.count) |i| {
        if (life.aging.has(card.milestones, @enumFromInt(i))) {
            std.debug.print("    {s}\n", .{life.aging.milestoneLabel(@enumFromInt(i))});
            any = true;
        }
    }
    if (!any) std.debug.print("    none yet\n", .{});
}

pub fn main(init: std.process.Init) !u8 {
    var debug: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (debug.deinit() == .leak) std.debug.print("life: leaked\n", .{});
    }
    const gpa = debug.allocator();

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    _ = args.next();
    const command = args.next() orelse {
        std.debug.print("{s}", .{usage});
        return 1;
    };
    const seed: u64 = if (args.next()) |text| std.fmt.parseInt(u64, text, 10) catch 1 else 1;
    const region: u16 = if (args.next()) |text| std.fmt.parseInt(u16, text, 10) catch 1 else 1;

    if (std.mem.eql(u8, command, "regions")) {
        std.debug.print("region  kind         wage  rent  school  care   car   openings\n", .{});
        for (life.region.defaults) |r| {
            std.debug.print("{d:>6}  {s:<12} {d:>4}% {d:>4}% {d:>5}% {d:>5}% {d:>4}% {d:>9}\n", .{
                r.id,
                r.kind.label(),
                @divTrunc(life.fixed.toBps(r.wage_index), 100),
                @divTrunc(life.fixed.toBps(r.rent_index), 100),
                @divTrunc(life.fixed.toBps(r.school_index), 100),
                @divTrunc(life.fixed.toBps(r.care_index), 100),
                @divTrunc(life.fixed.toBps(r.car_dependence), 100),
                r.openings_per_thousand,
            });
        }
        return 0;
    }

    if (std.mem.eql(u8, command, "abi")) {
        const version = life.abi.life_abi_version();
        std.debug.print("life abi {d}.{d}\n", .{ version >> 16, version & 0xffff });
        var i: u32 = 0;
        while (i < life.abi.life_abi_struct_count()) : (i += 1) {
            std.debug.print("  {s:<48} {d} bytes\n", .{
                std.mem.span(life.abi.life_abi_struct_name(i).?),
                life.abi.life_abi_struct_bytes(i),
            });
        }
        std.debug.print("  {d} operations\n", .{life.abi.abi_functions.len});
        return 0;
    }

    if (std.mem.eql(u8, command, "run")) {
        const world = try worldFor(gpa, seed);
        defer world.destroy();
        const person = try world.beginLife(.{ .region = region });
        var last = life.store.Stage.birth;
        var year: u32 = 0;
        while (year < 120 and world.people.isAlive(person)) : (year += 1) {
            runYears(world, person, 1);
            if (world.sheet(person)) |card| {
                if (card.stage != last) {
                    last = card.stage;
                    std.debug.print("{d}  age {d:>3}  {s}\n", .{
                        calendar.dateOfMinute(world.now()).year,
                        card.age_years,
                        life.aging.stageLabel(card.stage),
                    });
                }
            }
        }
        const summary = world.summary(person);
        const idx = world.people.resolve(person).?;
        std.debug.print("\n{d} years, {s}, {d} moments recorded\n", .{
            summary.years,
            life.mortality.causeLabel(@enumFromInt(world.people.death_cause[idx])),
            world.records.len,
        });
        return 0;
    }

    if (std.mem.eql(u8, command, "sheet")) {
        const world = try worldFor(gpa, seed);
        defer world.destroy();
        const person = try world.beginLife(.{ .region = region });
        runYears(world, person, 20);
        printSheet(world, person);
        return 0;
    }

    if (std.mem.eql(u8, command, "timeline")) {
        const world = try worldFor(gpa, seed);
        defer world.destroy();
        const person = try world.beginLife(.{ .region = region });
        var year: u32 = 0;
        while (year < 120 and world.people.isAlive(person)) : (year += 1) runYears(world, person, 1);

        for (world.records.slice()) |record| {
            if (record.person != person) continue;
            const date = calendar.dateOfMinute(record.minute);
            std.debug.print("{d}-{d:0>2}-{d:0>2}  age {d:>3}  {s}", .{
                date.year,
                date.month,
                date.day,
                record.age_years,
                life.timeline.Kind.label(record.kind),
            });
            if (record.kind == .milestone) {
                std.debug.print(": {s}", .{life.aging.milestoneLabel(@enumFromInt(record.detail))});
            } else if (record.kind == .stage_change) {
                std.debug.print(": {s}", .{life.aging.stageLabel(@enumFromInt(record.detail))});
            } else if (record.kind == .died) {
                std.debug.print(": {s}", .{life.mortality.causeLabel(@enumFromInt(record.detail))});
            }
            std.debug.print("\n", .{});
        }
        return 0;
    }

    std.debug.print("{s}", .{usage});
    return 1;
}
