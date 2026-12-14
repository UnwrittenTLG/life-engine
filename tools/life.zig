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
    \\  life map [seed]              print what is reachable from here
    \\  life content                 run the content gate and print its report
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

fn bps(value: life.fixed.Fx) i32 {
    return @divTrunc(life.fixed.toBps(value), 100);
}

fn printMoney(world: *const World, person: life.store.Id) void {
    var money: life.abi.MoneyView = .{};
    if (life.abi.life_person_money(world, person, &money) != .ok) return;
    std.debug.print(
        \\  money
        \\    liquid        ${d}
        \\    debt          ${d}
        \\    net worth     ${d}
        \\    this month    ${d} in, ${d} out
        \\    lifetime      ${d} in, ${d} out
        \\    credit        {d} ({s}), {s}
        \\    cover         {s}
        \\
    , .{
        @divTrunc(money.liquid_cents, 100),
        @divTrunc(money.debt_cents, 100),
        @divTrunc(money.net_worth_cents, 100),
        @divTrunc(money.month_income_cents, 100),
        @divTrunc(money.month_expense_cents, 100),
        @divTrunc(money.lifetime_income_cents, 100),
        @divTrunc(money.lifetime_expense_cents, 100),
        money.credit_score,
        life.credit.Band.label(@enumFromInt(money.credit_band)),
        life.credit.Delinquency.label(@enumFromInt(money.delinquency)),
        life.care.Coverage.label(@enumFromInt(money.coverage)),
    });
}

fn printWork(world: *const World, person: life.store.Id) void {
    var work: life.abi.WorkView = .{};
    if (life.abi.life_person_work(world, person, &work) != .ok) return;
    std.debug.print(
        \\  work
        \\    {s}, {d} hours a week on the {s} shift
        \\    ${d} a month, {d} months in the role, {d} months of experience
        \\    performance {d}%, the manager {d}%, {d} attendance points
        \\
    , .{
        std.mem.span(life.abi.life_occupation_title(work.occupation_id)),
        work.hours_per_week,
        life.career.Shift.label(@enumFromInt(work.shift)),
        @divTrunc(work.monthly_wage_cents, 100),
        work.months_in_role,
        work.total_experience_months,
        bps(work.performance),
        bps(work.manager_opinion),
        work.attendance_occurrences,
    });
}

fn printEducation(world: *const World, person: life.store.Id) void {
    var education: life.abi.EducationView = .{};
    if (life.abi.life_person_education(world, person, &education) != .ok) return;
    std.debug.print("  education\n    holds {s}, GPA {d}.{d:0>2}, {d} credits, {d} courses, {d} failed\n", .{
        std.mem.span(life.abi.life_credential_label(education.credential)),
        education.gpa_centis / 100,
        education.gpa_centis % 100,
        education.credits_earned,
        education.courses_taken,
        education.failures,
    });
    if (education.enrolled != 0) {
        std.debug.print("    enrolled in {s} toward {s}, {d}% through{s}\n", .{
            life.school.Kind.label(@enumFromInt(education.institution_kind)),
            std.mem.span(life.abi.life_credential_label(education.toward)),
            @divTrunc(education.progress_bps, 100),
            if (education.part_time != 0) ", part time" else "",
        });
    } else if (education.left_early != 0) {
        std.debug.print("    left a programme early, and the credits are still held\n", .{});
    }
}

fn printHealth(world: *const World, person: life.store.Id) void {
    var health: life.abi.HealthView = .{};
    if (life.abi.life_person_health(world, person, &health) != .ok) return;
    std.debug.print("  health\n    mood {d}%, stress {d}%, chronic load {d}%, {d} conditions over a life\n", .{
        bps(health.mood),
        bps(health.stress),
        bps(health.chronic_load),
        health.conditions_had,
    });
    var any = false;
    var i: u8 = 1;
    while (i < 32) : (i += 1) {
        if (health.active_mask & (@as(u32, 1) << @intCast(i)) != 0) {
            std.debug.print("    {s}{s}\n", .{
                std.mem.span(life.abi.life_condition_label(i)),
                if (health.treated_mask & (@as(u32, 1) << @intCast(i)) != 0) ", in treatment" else ", untreated",
            });
            any = true;
        }
    }
    if (!any) std.debug.print("    nothing active\n", .{});
}

fn printHardship(world: *const World, person: life.store.Id) void {
    var hardship: life.abi.HardshipView = .{};
    if (life.abi.life_person_hardship(world, person, &hardship) != .ok) return;
    if (hardship.hardship == 0) {
        std.debug.print("  hardship\n    nothing, and {d} left behind\n", .{hardship.exits_taken});
        return;
    }
    std.debug.print("  hardship\n    {s}, {d} months in\n", .{
        std.mem.span(life.abi.life_hardship_label(hardship.hardship)),
        hardship.months_in,
    });
    if (hardship.months_until_compounding != 0xffff) {
        std.debug.print("    {d} months before it gets worse\n", .{hardship.months_until_compounding});
    }
    std.debug.print("    ways out\n", .{});
    var i: u8 = 0;
    while (i < hardship.exit_count) : (i += 1) {
        const working = hardship.working_exit > 0 and hardship.exits[i] == hardship.working_exit - 1;
        std.debug.print("      {s}{s}\n", .{
            std.mem.span(life.abi.life_exit_label(hardship.exits[i])),
            if (working) "  <- working this one" else "",
        });
    }
}

fn printMap(world: *const World, person: life.store.Id) void {
    var routes: [32]life.abi.RouteView = undefined;
    const n = life.abi.life_world_life_map(world, person, &routes, routes.len);
    std.debug.print("  what is reachable from here\n", .{});
    for (routes[0..n]) |route| {
        std.debug.print("    {s:<34} {d:>3} months", .{
            std.mem.span(life.abi.life_life_state_label(route.destination)),
            route.total_months,
        });
        if (route.total_money_cents > 0) std.debug.print(", ${d}", .{@divTrunc(route.total_money_cents, 100)});
        if (route.forgone_income_cents > 0) std.debug.print(", ${d} given up", .{@divTrunc(route.forgone_income_cents, 100)});
        if (route.risk_bps > 0) std.debug.print(", {d}% risk", .{@divTrunc(route.risk_bps, 100)});
        if (route.obstacle != 0) {
            std.debug.print(", the hard part is {s}", .{life.lifemap.Edge.Obstacle.label(@enumFromInt(route.obstacle))});
        }
        std.debug.print("\n", .{});
    }
    if (n == 0) std.debug.print("    nothing, which is a defect\n", .{});
}

fn printFamily(world: *const World, person: life.store.Id) void {
    var family: life.abi.FamilyView = .{};
    if (life.abi.life_person_family(world, person, &family) != .ok) return;
    std.debug.print("  family\n    {s}", .{std.mem.span(life.abi.life_marital_label(family.status))});
    if (family.years_married > 0) std.debug.print(", {d} years", .{family.years_married});
    if (family.spouse != 0) std.debug.print(", met at {s}", .{std.mem.span(life.abi.life_meeting_label(family.met_at))});
    std.debug.print("\n", .{});
    if (family.children_total > 0) {
        std.debug.print("    {d} children, {d} under eighteen\n", .{ family.children_total, family.children_under_eighteen });
    }
    if (family.child_support_cents > 0 or family.arrears_cents > 0) {
        std.debug.print("    child support ${d} a month, {s}", .{
            @divTrunc(family.child_support_cents, 100),
            std.mem.span(life.abi.life_custody_label(family.custody)),
        });
        if (family.arrears_cents > 0) std.debug.print(", ${d} behind", .{@divTrunc(family.arrears_cents, 100)});
        if (family.enforced != 0) std.debug.print(", being enforced", .{});
        std.debug.print("\n", .{});
    }
    if (family.ended_minute > 0) {
        std.debug.print("    it ended over {s}\n", .{std.mem.span(life.abi.life_grounds_label(family.grounds))});
    }
}

fn printStanding(world: *const World, person: life.store.Id) void {
    var standing: life.abi.StandingView = .{};
    if (life.abi.life_person_standing(world, person, &standing) != .ok) return;
    std.debug.print("  how they are spoken of\n", .{});
    var i: u8 = 0;
    while (i < 8) : (i += 1) {
        std.debug.print("    {s:<16} {d:>3}%\n", .{
            std.mem.span(life.abi.life_circle_label(i)),
            bps(standing.value[i]),
        });
    }
}

fn printCare(world: *const World, person: life.store.Id) void {
    var placement: life.abi.PlacementView = .{};
    if (life.abi.life_person_placement(world, person, &placement) != .ok) return;
    if (placement.months_in_care == 0) return;
    std.debug.print("  a childhood in care\n    {s}, {s}, {d} placements over {d} months\n", .{
        std.mem.span(life.abi.life_placement_label(placement.kind)),
        std.mem.span(life.abi.life_care_reason_label(placement.reason)),
        placement.placements,
        placement.months_in_care,
    });
    std.debug.print("    leaving care: {d}% without housing in a year, {d}% with a credential\n", .{
        @divTrunc(placement.homeless_within_a_year_bps, 100),
        @divTrunc(placement.has_credential_bps, 100),
    });
    var i: u8 = 0;
    while (i < placement.support_count) : (i += 1) {
        std.debug.print("      {s}\n", .{std.mem.span(life.abi.life_care_support_label(placement.supports[i]))});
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

    printMoney(world, person);
    printWork(world, person);
    printEducation(world, person);
    printHealth(world, person);
    printFamily(world, person);
    printCare(world, person);
    printHardship(world, person);
    printStanding(world, person);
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

    if (std.mem.eql(u8, command, "content")) {
        var report: life.content.Report = .{};
        life.content.validateAll(&report, true);
        for (report.slice()) |finding| {
            std.debug.print("{s}: {s} at {d}\n", .{
                finding.kind.label(),
                finding.problem.label(),
                finding.entry_id,
            });
        }
        std.debug.print("content: {d} entries checked, {d} findings, {d} fatal\n", .{
            report.checked,
            report.len,
            report.fatal_count,
        });
        return if (report.clean()) 0 else 1;
    }

    if (std.mem.eql(u8, command, "map")) {
        const world = try worldFor(gpa, seed);
        defer world.destroy();
        const person = try world.beginLife(.{ .region = region });
        runYears(world, person, 25);
        printSheet(world, person);
        printMap(world, person);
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
