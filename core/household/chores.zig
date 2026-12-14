//! Chores: who does them, who gets out of them, and what that does to a
//! household over years. The smallest system in the engine and one of the most
//! felt, because it is where a sibling rivalry actually lives.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const traits_mod = @import("../person/traits.zig");
const store_mod = @import("../person/store.zig");
const household_mod = @import("household.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;

pub const Chore = enum(u8) {
    dishes = 0,
    laundry,
    cleaning,
    cooking,
    rubbish,
    yard,
    repairs,
    shopping,
    childcare,
    eldercare,
    paperwork,
    pets,

    pub const count: usize = 12;

    pub fn label(c: Chore) []const u8 {
        return switch (c) {
            .dishes => "the dishes",
            .laundry => "the laundry",
            .cleaning => "the cleaning",
            .cooking => "the cooking",
            .rubbish => "the rubbish",
            .yard => "the yard",
            .repairs => "the repairs",
            .shopping => "the shopping",
            .childcare => "looking after the children",
            .eldercare => "looking after somebody older",
            .paperwork => "the paperwork",
            .pets => "the animals",
        };
    }

    /// Hours a week it takes, which is what makes an unfair split a real cost
    /// rather than a feeling.
    pub fn hoursPerWeek(c: Chore) u8 {
        return switch (c) {
            .dishes => 4,
            .laundry => 3,
            .cleaning => 5,
            .cooking => 7,
            .rubbish => 1,
            .yard => 2,
            .repairs => 2,
            .shopping => 3,
            .childcare => 20,
            .eldercare => 14,
            .paperwork => 2,
            .pets => 3,
        };
    }

    /// The youngest age that can be given it. A six year old can carry the
    /// rubbish out and cannot do the paperwork.
    pub fn minimumAge(c: Chore) u16 {
        return switch (c) {
            .rubbish, .pets => 6,
            .dishes, .laundry, .cleaning => 8,
            .yard, .shopping => 11,
            .cooking => 13,
            .childcare => 14,
            .repairs, .eldercare => 16,
            .paperwork => 18,
        };
    }

    /// How much anybody wants to do it, in the unit interval. The ones nobody
    /// wants are the ones an unfair household hands to the same person.
    pub fn appeal(c: Chore) Fx {
        return switch (c) {
            .pets => fixed.fromBps(6500),
            .cooking => fixed.fromBps(5500),
            .shopping => fixed.fromBps(5000),
            .yard, .repairs => fixed.fromBps(4000),
            .laundry, .paperwork => fixed.fromBps(3500),
            .childcare => fixed.fromBps(3000),
            .dishes, .cleaning => fixed.fromBps(2500),
            .rubbish => fixed.fromBps(2000),
            .eldercare => fixed.fromBps(1500),
        };
    }
};

/// What a household asks of its members, and who actually does it. Fixed size,
/// one entry per chore, so it costs nothing to carry.
pub const Rota = struct {
    /// Who is assigned each chore, or nobody.
    assigned: [Chore.count]Id = @splat(store_mod.nobody),
    /// How many weeks running each one has been skipped.
    skipped: [Chore.count]u8 = @splat(0),
    /// Hours each member carried last week, by their slot in the household.
    carried: [household_mod.Household.max_members]u8 = @splat(0),

    pub fn hoursFor(rota: Rota, slot: u8) u8 {
        if (slot >= rota.carried.len) return 0;
        return rota.carried[slot];
    }

    /// The gap between whoever carries the most and whoever carries the least.
    /// This is the number a resentment reads.
    pub fn imbalance(rota: Rota, members: u8) u8 {
        if (members == 0) return 0;
        var most: u8 = 0;
        var least: u8 = 255;
        var i: u8 = 0;
        while (i < members and i < rota.carried.len) : (i += 1) {
            most = @max(most, rota.carried[i]);
            least = @min(least, rota.carried[i]);
        }
        return most - @min(least, most);
    }
};

/// Assigns the week. Age gates what anybody can be given, conscientiousness
/// decides who volunteers, and whoever is left gets what nobody wanted, which
/// is how an unfair household stays unfair without anybody deciding to.
pub fn assign(
    rota: *Rota,
    st: *const store_mod.Store,
    house: *const household_mod.Household,
    now: u64,
    seed: u64,
    tick: u64,
) void {
    const aging = @import("../person/aging.zig");
    rota.carried = @splat(0);

    var chore_index: usize = 0;
    while (chore_index < Chore.count) : (chore_index += 1) {
        const chore: Chore = @enumFromInt(chore_index);

        // Who in this household could do it at all.
        var best: Id = store_mod.nobody;
        var best_slot: u8 = 0;
        var best_claim: Fx = -1;

        var member: u8 = 0;
        while (member < house.member_count) : (member += 1) {
            const person = house.members[member];
            const idx = st.resolve(person) orelse continue;
            const years = aging.ageYears(st.born_minute[idx], now);
            if (years < chore.minimumAge()) continue;

            const diligence = traits_mod.get(st.traitVec(idx), .conscientiousness);
            const warmth = traits_mod.get(st.traitVec(idx), .warmth);
            // Whoever is already carrying the most is least likely to take the
            // next one, which is the only thing stopping a rota collapsing
            // onto one person entirely.
            const already = fixed.unit(fixed.div(fixed.fromInt(@intCast(rota.carried[member])), fixed.fromInt(40)));
            const h = rng.stream(rng.derive(seed, person, tick, .household_event), @intCast(chore_index));
            const claim = fixed.unit(
                fixed.mul(diligence, fixed.fromBps(5000)) +
                    fixed.mul(warmth, fixed.fromBps(2000)) +
                    fixed.mul(chore.appeal(), fixed.fromBps(2000)) -
                    fixed.mul(already, fixed.fromBps(4500)) +
                    rng.nudge(h, fixed.fromBps(1500)),
            );
            if (claim > best_claim) {
                best_claim = claim;
                best = person;
                best_slot = member;
            }
        }

        rota.assigned[chore_index] = best;
        if (best != store_mod.nobody) {
            rota.carried[best_slot] +|= chore.hoursPerWeek();
        }
    }
}

/// Whether a chore actually got done, and what it costs when it did not.
pub fn doneThisWeek(
    rota: *Rota,
    st: *const store_mod.Store,
    chore: Chore,
    seed: u64,
    tick: u64,
) bool {
    const index = @intFromEnum(chore);
    const person = rota.assigned[index];
    const idx = st.resolve(person) orelse {
        rota.skipped[index] +|= 1;
        return false;
    };

    const diligence = traits_mod.get(st.traitVec(idx), .conscientiousness);
    const nagged = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(rota.skipped[index], 4))), fixed.fromInt(4)));
    const odds = fixed.unit(
        fixed.fromBps(3000) +
            fixed.mul(diligence, fixed.fromBps(5000)) +
            fixed.mul(chore.appeal(), fixed.fromBps(1500)) +
            fixed.mul(nagged, fixed.fromBps(2500)),
    );
    const h = rng.derive(seed, person, tick, .household_event);
    if (rng.chance(h, odds)) {
        rota.skipped[index] = 0;
        return true;
    }
    rota.skipped[index] +|= 1;
    return false;
}

/// What an unfair week does. Resentment is a tension between two specific
/// people rather than a household mood, which is why it survives a move and
/// surfaces in a conversation twenty years later.
pub const Resentment = struct {
    toward: Id = store_mod.nobody,
    tension: Fx = 0,
    /// What it is about, so a dialogue topic can name it.
    about: Chore = .dishes,
};

/// Who resents whom this week, if anybody. Answers at most one, because a week
/// in which everybody resents everybody is not a household, it is a melodrama.
pub fn resentmentFor(
    rota: Rota,
    st: *const store_mod.Store,
    house: *const household_mod.Household,
    person: Id,
) ?Resentment {
    const slot = house.indexOfMember(person) orelse return null;
    const mine = rota.hoursFor(slot);
    if (mine == 0) return null;

    // The person doing least, against the person asking.
    var lightest: Id = store_mod.nobody;
    var lightest_hours: u8 = mine;
    var member: u8 = 0;
    while (member < house.member_count) : (member += 1) {
        if (house.members[member] == person) continue;
        if (st.resolve(house.members[member]) == null) continue;
        const theirs = rota.hoursFor(member);
        if (theirs < lightest_hours) {
            lightest_hours = theirs;
            lightest = house.members[member];
        }
    }
    if (lightest == store_mod.nobody) return null;

    const gap = mine - lightest_hours;
    if (gap < 4) return null;

    // What the resentment is about: the heaviest thing this person is carrying.
    var about: Chore = .dishes;
    var heaviest: u8 = 0;
    var chore_index: usize = 0;
    while (chore_index < Chore.count) : (chore_index += 1) {
        if (rota.assigned[chore_index] != person) continue;
        const chore: Chore = @enumFromInt(chore_index);
        if (chore.hoursPerWeek() > heaviest) {
            heaviest = chore.hoursPerWeek();
            about = chore;
        }
    }

    return .{
        .toward = lightest,
        .tension = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(gap, 20))), fixed.fromInt(20))),
        .about = about,
    };
}

const testing = std.testing;

test "every chore is named, costs hours, and has an age" {
    inline for (0..Chore.count) |i| {
        const chore: Chore = @enumFromInt(i);
        try testing.expect(chore.label().len > 0);
        try testing.expect(chore.hoursPerWeek() > 0);
        try testing.expect(chore.minimumAge() >= 6);
        try testing.expect(chore.appeal() > 0);
    }
}

test "a child is given what a child can do and nothing else" {
    var st = try store_mod.Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try household_mod.Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const now: u64 = 40_000_000;
    const house_id = try registry.create(1, .renting);
    const parent = try st.spawn(now - 35 * 365 * 1440);
    const child = try st.spawn(now - 7 * 365 * 1440);
    try registry.join(&st, house_id, parent, .head);
    try registry.join(&st, house_id, child, .child);

    var rota: Rota = .{};
    assign(&rota, &st, registry.get(house_id).?, now, 1, 1);

    // The paperwork cannot land on a seven year old whatever the roll says.
    try testing.expect(rota.assigned[@intFromEnum(Chore.paperwork)] != child);
    try testing.expect(rota.assigned[@intFromEnum(Chore.cooking)] != child);
    try testing.expectEqual(parent, rota.assigned[@intFromEnum(Chore.paperwork)]);
}

test "a household with nobody old enough leaves a chore unassigned" {
    var st = try store_mod.Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try household_mod.Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const now: u64 = 40_000_000;
    const house_id = try registry.create(1, .renting);
    const toddler = try st.spawn(now - 3 * 365 * 1440);
    try registry.join(&st, house_id, toddler, .child);

    var rota: Rota = .{};
    assign(&rota, &st, registry.get(house_id).?, now, 1, 1);
    try testing.expectEqual(store_mod.nobody, rota.assigned[@intFromEnum(Chore.dishes)]);
}

test "the rota spreads the load rather than collapsing onto one person" {
    var st = try store_mod.Store.init(testing.allocator, 32);
    defer st.deinit();
    var registry = try household_mod.Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const now: u64 = 40_000_000;
    const house_id = try registry.create(1, .renting);
    var i: u32 = 0;
    while (i < 4) : (i += 1) {
        const adult = try st.spawn(now - 30 * 365 * 1440);
        try registry.join(&st, house_id, adult, if (i == 0) .head else .partner);
    }

    var rota: Rota = .{};
    assign(&rota, &st, registry.get(house_id).?, now, 7, 1);

    var carrying: u32 = 0;
    var member: u8 = 0;
    while (member < 4) : (member += 1) {
        if (rota.hoursFor(member) > 0) carrying += 1;
    }
    try testing.expect(carrying >= 3);
}

test "a diligent person does the chore and a skipped one gets nagged into it" {
    var st = try store_mod.Store.init(testing.allocator, 8);
    defer st.deinit();
    const person = try st.spawn(0);
    traits_mod.set(st.traitVecMut(st.resolve(person).?), .conscientiousness, fixed.one);

    var rota: Rota = .{};
    rota.assigned[@intFromEnum(Chore.dishes)] = person;

    var done: u32 = 0;
    var week: u64 = 0;
    while (week < 200) : (week += 1) {
        if (doneThisWeek(&rota, &st, .dishes, 3, week)) done += 1;
    }
    try testing.expect(done > 150);

    // And somebody who never does it is nagged until it happens, so a chore
    // cannot be skipped forever.
    var idle = try store_mod.Store.init(testing.allocator, 8);
    defer idle.deinit();
    const slacker = try idle.spawn(0);
    traits_mod.set(idle.traitVecMut(idle.resolve(slacker).?), .conscientiousness, 0);
    var slack_rota: Rota = .{};
    slack_rota.assigned[@intFromEnum(Chore.rubbish)] = slacker;

    var ever: bool = false;
    week = 0;
    while (week < 100) : (week += 1) {
        if (doneThisWeek(&slack_rota, &idle, .rubbish, 5, week)) ever = true;
    }
    try testing.expect(ever);
}

test "an unfair split produces a resentment toward a specific person" {
    var st = try store_mod.Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try household_mod.Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const now: u64 = 40_000_000;
    const house_id = try registry.create(1, .renting);
    const worker = try st.spawn(now - 30 * 365 * 1440);
    const idler = try st.spawn(now - 28 * 365 * 1440);
    try registry.join(&st, house_id, worker, .head);
    try registry.join(&st, house_id, idler, .partner);

    var rota: Rota = .{};
    rota.assigned[@intFromEnum(Chore.cooking)] = worker;
    rota.assigned[@intFromEnum(Chore.cleaning)] = worker;
    rota.carried[0] = 12;
    rota.carried[1] = 1;

    const resentment = resentmentFor(rota, &st, registry.get(house_id).?, worker).?;
    try testing.expectEqual(idler, resentment.toward);
    try testing.expect(resentment.tension > 0);
    try testing.expectEqual(Chore.cooking, resentment.about);

    // And the person doing nothing resents nobody.
    try testing.expect(resentmentFor(rota, &st, registry.get(house_id).?, idler) == null);
}

test "a fair split produces no resentment" {
    var st = try store_mod.Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try household_mod.Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const house_id = try registry.create(1, .renting);
    const a = try st.spawn(0);
    const b = try st.spawn(0);
    try registry.join(&st, house_id, a, .head);
    try registry.join(&st, house_id, b, .partner);

    var rota: Rota = .{};
    rota.assigned[@intFromEnum(Chore.dishes)] = a;
    rota.assigned[@intFromEnum(Chore.laundry)] = b;
    rota.carried[0] = 4;
    rota.carried[1] = 3;

    try testing.expect(resentmentFor(rota, &st, registry.get(house_id).?, a) == null);
    try testing.expectEqual(@as(u8, 1), rota.imbalance(2));
}
