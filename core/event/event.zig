//! The event table: what the simulation schedules and what arrives unplanned.
//! One shape for both, because a wedding and a layoff reach the rest of the
//! engine the same way.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const hardship_mod = @import("hardship.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;

pub const Kind = enum(u8) {
    none = 0,
    // Scheduled: the simulation put them on the calendar.
    school_term_start,
    school_term_end,
    graduation,
    payday,
    rent_due,
    bill_due,
    appointment,
    shift_start,
    review_due,
    recertification_due,
    court_date,
    election_day,
    birthday,
    holiday,
    reunion,
    // Unplanned: they arrive.
    layoff,
    promotion,
    accident,
    illness_onset,
    windfall,
    inheritance,
    eviction_notice,
    arrest,
    breakup,
    proposal,
    pregnancy,
    birth,
    death_in_family,
    car_breakdown,
    appliance_failure,
    rent_increase,
    scam_attempt,
    natural_disaster,
    reconnection,
    opportunity_offered,

    pub const count: usize = 36;

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .none => "nothing",
            .school_term_start => "a term starting",
            .school_term_end => "a term ending",
            .graduation => "a graduation",
            .payday => "payday",
            .rent_due => "rent due",
            .bill_due => "a bill due",
            .appointment => "an appointment",
            .shift_start => "a shift starting",
            .review_due => "a review due",
            .recertification_due => "a benefit to prove again",
            .court_date => "a court date",
            .election_day => "an election",
            .birthday => "a birthday",
            .holiday => "a holiday",
            .reunion => "somebody from before",
            .layoff => "a layoff",
            .promotion => "a promotion",
            .accident => "an accident",
            .illness_onset => "an illness",
            .windfall => "unexpected money",
            .inheritance => "an inheritance",
            .eviction_notice => "an eviction notice",
            .arrest => "an arrest",
            .breakup => "a relationship ending",
            .proposal => "a proposal",
            .pregnancy => "a pregnancy",
            .birth => "a birth",
            .death_in_family => "a death in the family",
            .car_breakdown => "the car breaking down",
            .appliance_failure => "something in the house failing",
            .rent_increase => "the rent going up",
            .scam_attempt => "somebody trying it on",
            .natural_disaster => "a disaster",
            .reconnection => "getting back in touch",
            .opportunity_offered => "an opportunity",
        };
    }

    pub fn scheduled(k: Kind) bool {
        return @intFromEnum(k) <= @intFromEnum(Kind.reunion);
    }

    /// Whether missing it has a consequence, which is what makes a deadline a
    /// deadline rather than a notification.
    pub fn hasDeadline(k: Kind) bool {
        return switch (k) {
            .rent_due, .bill_due, .appointment, .shift_start, .court_date, .recertification_due, .school_term_start => true,
            else => false,
        };
    }

    /// The pressure this event adds, for the ones that add one. The hardship
    /// table reads these rather than inventing its own.
    pub fn pressure(k: Kind) ?hardship_mod.Pressure {
        return switch (k) {
            .layoff => .lost_work,
            .accident, .illness_onset => .health_event,
            .eviction_notice => .housing_cost_burden,
            .arrest, .court_date => .legal_event,
            .breakup => .relationship_breakdown,
            .death_in_family => .bereavement_event,
            .rent_increase => .housing_cost_burden,
            .natural_disaster => .regional_shock,
            .scam_attempt => .no_savings_buffer,
            .car_breakdown => .no_transport,
            .pregnancy, .birth => .care_obligation,
            else => null,
        };
    }

    /// And the ones that take a pressure away, because a simulation that only
    /// adds them is a simulation with one direction.
    pub fn relieves(k: Kind) ?hardship_mod.Pressure {
        return switch (k) {
            .promotion => .income_below_costs,
            .windfall, .inheritance => .no_savings_buffer,
            .reconnection, .reunion => .no_support_network,
            .opportunity_offered => .lost_work,
            else => null,
        };
    }
};

pub const Event = struct {
    kind: Kind = .none,
    person: Id = store_mod.nobody,
    other: Id = store_mod.nobody,
    /// When it is due, in engine minutes.
    at_minute: u64 = 0,
    /// After this it is missed, for the kinds that can be.
    expires_minute: u64 = 0,
    place: u32 = 0,
    detail: u32 = 0,
    /// What the host must answer, if anything. Zero means nothing to decide.
    options: u8 = 0,
    handled: bool = false,
};

/// How likely an unplanned event is per coarse tick, before anything about the
/// person is read. Deliberately low: a life where something happens every week
/// is not a life.
pub fn baseRateBps(kind: Kind) i64 {
    return switch (kind) {
        .layoff => 6,
        .promotion => 8,
        .accident => 5,
        .illness_onset => 0, // the health module owns this one
        .windfall => 4,
        .inheritance => 1,
        .eviction_notice => 3,
        .arrest => 2,
        .breakup => 10,
        .proposal => 4,
        .pregnancy => 6,
        .death_in_family => 3,
        .car_breakdown => 14,
        .appliance_failure => 9,
        .rent_increase => 22,
        .scam_attempt => 12,
        .natural_disaster => 2,
        .reconnection => 7,
        .opportunity_offered => 9,
        else => 0,
    };
}

/// What the person's own circumstances do to that rate.
pub const Modifiers = struct {
    /// Below one makes it less likely, above makes it more.
    employed: bool = true,
    has_vehicle: bool = false,
    renting: bool = false,
    in_relationship: bool = false,
    has_partner_wanting_children: bool = false,
    region_shock: Fx = 0,
    isolation: Fx = 0,
    liquid_cents: i64 = 0,
    age_years: u16 = 30,
    tier_distance: u8 = 0,
};

fn applicable(kind: Kind, modifiers: Modifiers) bool {
    return switch (kind) {
        .layoff, .promotion => modifiers.employed,
        .car_breakdown => modifiers.has_vehicle,
        .eviction_notice, .rent_increase => modifiers.renting,
        .breakup, .proposal => modifiers.in_relationship,
        .pregnancy => modifiers.in_relationship and modifiers.age_years >= 18 and modifiers.age_years <= 45,
        .reconnection => modifiers.isolation > fixed.fromBps(3000),
        .inheritance => modifiers.age_years >= 25,
        else => true,
    };
}

fn scaledRate(kind: Kind, modifiers: Modifiers) i64 {
    var rate = baseRateBps(kind);
    if (rate == 0) return 0;
    switch (kind) {
        .layoff => rate += @divTrunc(@as(i64, fixed.toBps(modifiers.region_shock)) * 30, 10_000),
        .natural_disaster => rate += @divTrunc(@as(i64, fixed.toBps(modifiers.region_shock)) * 20, 10_000),
        .scam_attempt => if (modifiers.age_years >= 65) {
            rate *= 2;
        },
        .eviction_notice => if (modifiers.liquid_cents < 50_000) {
            rate *= 3;
        },
        .appliance_failure, .car_breakdown => if (modifiers.liquid_cents < 100_000) {
            rate += @divTrunc(rate, 2);
        },
        else => {},
    }
    return rate;
}

/// Rolls the unplanned events for one coarse tick. Answers at most one, which
/// keeps a day from becoming a soap opera, and is deterministic.
pub fn rollUnplanned(modifiers: Modifiers, seed: u64, subject: u64, tick: u64) Kind {
    // People further from the player get a thinner event stream, which is the
    // cadence ladder reaching into the event system rather than around it.
    const thinning: i64 = switch (modifiers.tier_distance) {
        0 => 1,
        1, 2 => 2,
        else => 4,
    };

    var total: i64 = 0;
    inline for (0..Kind.count) |i| {
        const kind: Kind = @enumFromInt(i);
        if (!kind.scheduled() and applicable(kind, modifiers)) total += scaledRate(kind, modifiers);
    }
    if (total <= 0) return .none;

    const h = rng.derive(seed, subject, tick, .household_event);
    const draw = rng.below(h, 10_000 * @as(u64, @intCast(thinning)));
    if (draw >= total) return .none;

    var running: i64 = 0;
    var pick: i64 = @intCast(draw);
    inline for (0..Kind.count) |i| {
        const kind: Kind = @enumFromInt(i);
        if (!kind.scheduled() and applicable(kind, modifiers)) {
            running = scaledRate(kind, modifiers);
            if (pick < running) return kind;
            pick -= running;
        }
    }
    return .none;
}

/// The scheduled events a day produces, from the calendar rather than a roll.
pub fn scheduledFor(
    minute: u64,
    pay_period: calendar.PayPeriod,
    enrolled: bool,
    employed: bool,
    out: []Kind,
) usize {
    var n: usize = 0;
    const date = calendar.dateOfMinute(minute);

    if (calendar.isPayday(pay_period, minute) and employed and n < out.len) {
        out[n] = .payday;
        n += 1;
    }
    if (date.day == 1 and n < out.len) {
        out[n] = .rent_due;
        n += 1;
    }
    if (date.day == 15 and n < out.len) {
        out[n] = .bill_due;
        n += 1;
    }
    if (calendar.holidayOn(date) != null and n < out.len) {
        out[n] = .holiday;
        n += 1;
    }
    if (enrolled and n < out.len) {
        if (date.month == 8 and date.day == 15) {
            out[n] = .school_term_start;
            n += 1;
        } else if (date.month == 5 and date.day == 25) {
            out[n] = .school_term_end;
            n += 1;
        }
    }
    // The first tuesday after the first monday in november, which is the rule
    // rather than a date.
    if (date.month == 11 and date.day >= 2 and date.day <= 8 and
        calendar.weekdayOfMinute(minute) == .tuesday and n < out.len)
    {
        out[n] = .election_day;
        n += 1;
    }
    return n;
}

const testing = std.testing;

test "every kind is named and classified" {
    inline for (0..Kind.count) |i| {
        const kind: Kind = @enumFromInt(i);
        try testing.expect(kind.label().len > 0);
    }
    try testing.expect(Kind.payday.scheduled());
    try testing.expect(!Kind.layoff.scheduled());
    try testing.expect(Kind.rent_due.hasDeadline());
    try testing.expect(!Kind.holiday.hasDeadline());
}

test "events map onto the pressures the hardship table reads" {
    try testing.expectEqual(hardship_mod.Pressure.lost_work, Kind.layoff.pressure().?);
    try testing.expectEqual(hardship_mod.Pressure.bereavement_event, Kind.death_in_family.pressure().?);
    try testing.expect(Kind.payday.pressure() == null);

    // And some take a pressure away, so the system has two directions.
    try testing.expectEqual(hardship_mod.Pressure.no_savings_buffer, Kind.windfall.relieves().?);
    try testing.expectEqual(hardship_mod.Pressure.no_support_network, Kind.reunion.relieves().?);
}

test "most days nothing unplanned happens" {
    const modifiers: Modifiers = .{ .employed = true, .renting = true, .has_vehicle = true };
    var quiet: u32 = 0;
    var day: u64 = 0;
    while (day < 2000) : (day += 1) {
        if (rollUnplanned(modifiers, 1, 1, day) == .none) quiet += 1;
    }
    try testing.expect(quiet > 1700);
    try testing.expect(quiet < 2000);
}

test "an event a person cannot have does not happen to them" {
    const no_car_no_job: Modifiers = .{ .employed = false, .has_vehicle = false, .renting = false, .in_relationship = false };
    var day: u64 = 0;
    while (day < 4000) : (day += 1) {
        const kind = rollUnplanned(no_car_no_job, 3, 1, day);
        try testing.expect(kind != .car_breakdown);
        try testing.expect(kind != .layoff);
        try testing.expect(kind != .promotion);
        try testing.expect(kind != .eviction_notice);
        try testing.expect(kind != .breakup);
    }
}

test "circumstances move the odds the way they should" {
    const stable: Modifiers = .{ .employed = true, .renting = true, .liquid_cents = 2_000_000 };
    const precarious: Modifiers = .{ .employed = true, .renting = true, .liquid_cents = 1_000 };

    var stable_notices: u32 = 0;
    var precarious_notices: u32 = 0;
    var day: u64 = 0;
    while (day < 6000) : (day += 1) {
        if (rollUnplanned(stable, 5, 1, day) == .eviction_notice) stable_notices += 1;
        if (rollUnplanned(precarious, 5, 1, day) == .eviction_notice) precarious_notices += 1;
    }
    try testing.expect(precarious_notices > stable_notices);
}

test "a regional shock makes layoffs more likely" {
    const calm: Modifiers = .{ .employed = true };
    const shocked: Modifiers = .{ .employed = true, .region_shock = fixed.one };

    var calm_layoffs: u32 = 0;
    var shocked_layoffs: u32 = 0;
    var day: u64 = 0;
    while (day < 8000) : (day += 1) {
        if (rollUnplanned(calm, 7, 1, day) == .layoff) calm_layoffs += 1;
        if (rollUnplanned(shocked, 7, 1, day) == .layoff) shocked_layoffs += 1;
    }
    try testing.expect(shocked_layoffs > calm_layoffs);
}

test "distance thins the event stream rather than stopping it" {
    const near: Modifiers = .{ .employed = true, .renting = true, .tier_distance = 0 };
    const far: Modifiers = .{ .employed = true, .renting = true, .tier_distance = 4 };

    var near_events: u32 = 0;
    var far_events: u32 = 0;
    var day: u64 = 0;
    while (day < 4000) : (day += 1) {
        if (rollUnplanned(near, 9, 1, day) != .none) near_events += 1;
        if (rollUnplanned(far, 9, 1, day) != .none) far_events += 1;
    }
    try testing.expect(near_events > far_events);
    try testing.expect(far_events > 0);
}

test "the calendar produces the scheduled events" {
    const first = calendar.minuteOfDate(.{ .year = 2026, .month = 9, .day = 1 });
    var out: [8]Kind = undefined;
    const n = scheduledFor(first, .biweekly, true, true, &out);
    var saw_rent = false;
    for (out[0..n]) |kind| {
        if (kind == .rent_due) saw_rent = true;
    }
    try testing.expect(saw_rent);

    const term = calendar.minuteOfDate(.{ .year = 2026, .month = 8, .day = 15 });
    const m = scheduledFor(term, .monthly, true, false, &out);
    var saw_term = false;
    for (out[0..m]) |kind| {
        if (kind == .school_term_start) saw_term = true;
    }
    try testing.expect(saw_term);
}

test "election day is the first tuesday after the first monday" {
    // In 2026 that is the third of november.
    const polling = calendar.minuteOfDate(.{ .year = 2026, .month = 11, .day = 3 });
    var out: [8]Kind = undefined;
    const n = scheduledFor(polling, .monthly, false, false, &out);
    var saw_election = false;
    for (out[0..n]) |kind| {
        if (kind == .election_day) saw_election = true;
    }
    try testing.expect(saw_election);

    const not_polling = calendar.minuteOfDate(.{ .year = 2026, .month = 11, .day = 10 });
    const m = scheduledFor(not_polling, .monthly, false, false, &out);
    for (out[0..m]) |kind| try testing.expect(kind != .election_day);
}

test "rolling is deterministic" {
    const modifiers: Modifiers = .{ .employed = true, .renting = true, .has_vehicle = true };
    var day: u64 = 0;
    while (day < 200) : (day += 1) {
        try testing.expectEqual(
            rollUnplanned(modifiers, 42, 7, day),
            rollUnplanned(modifiers, 42, 7, day),
        );
    }
}
