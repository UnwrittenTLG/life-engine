//! Inheritance. Legible and cheap, with no genome in it. Nothing resolved here
//! sets a ceiling on any outcome, which the fuzzer checks per inheritance
//! bucket rather than taking on trust.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const store_mod = @import("store.zig");
const traits_mod = @import("traits.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;

/// How far a child's appearance may fall outside the midpoint of its parents.
/// Family resemblance is the point, so this is deliberately narrow.
const appearance_spread: Fx = fixed.fromBps(1800);

/// Aptitude regresses toward the population mean. Without this, a save drifts
/// into dynasties of prodigies within three generations.
const aptitude_regression: Fx = fixed.fromBps(4000);
/// How widely aptitudes vary. People are not alike, and a narrow spread
/// collapses the forks a life is supposed to have: with everybody's hands and
/// head equally able, nobody ever takes a trade.
const aptitude_spread: Fx = fixed.fromBps(3600);
/// And they are not evenly able across the board. Each person gets one or two
/// things they are better at than the rest, which is what makes the fork at
/// eighteen a real choice rather than a coin.
const aptitude_tilt: Fx = fixed.fromBps(2600);

/// What a household does to a child's measured aptitude, before any schooling.
const environment_weight: Fx = fixed.fromBps(2500);

/// Traits inherit weakly. Most of a personality is not the parents.
const trait_inheritance: Fx = fixed.fromBps(3000);
const trait_spread: Fx = fixed.fromBps(2600);

pub const Parents = struct {
    mother: Id = store_mod.nobody,
    father: Id = store_mod.nobody,
};

/// The household conditions a child is born into, which feed aptitude and risk
/// without deciding either.
pub const Conditions = struct {
    /// Household resources, in the unit interval, as the region sees them.
    resources: Fx = fixed.half,
    /// How settled the household is: housing, stability, adult attention.
    stability: Fx = fixed.half,
    /// The region's own school funding and outcome index.
    region_index: Fx = fixed.half,
};

fn blend(a: Fx, b: Fx, h: u64, spread: Fx) Fx {
    const mid = fixed.div(a + b, fixed.fromInt(2));
    return fixed.unit(mid + rng.nudge(h, spread));
}

/// Resolves everything a birth decides. One pass, no allocation, and every
/// value derived from the seed so the same child is the same child in a
/// branched timeline.
pub fn resolve(
    st: *Store,
    child: Id,
    parents: Parents,
    conditions: Conditions,
    seed: u64,
    tick: u64,
) void {
    const ci = st.resolve(child) orelse return;
    const subject = child;

    const sex_roll = rng.derive(seed, subject, tick, .birth_sex);
    st.sex[ci] = if (rng.chance(sex_roll, fixed.fromBps(4870))) .male else .female;

    const mi = if (parents.mother != store_mod.nobody) st.resolve(parents.mother) else null;
    const fi = if (parents.father != store_mod.nobody) st.resolve(parents.father) else null;

    // Appearance. With one known parent the child reads from that parent
    // alone; with none, from the population, which is what a draw out of a
    // region's distribution gives an unnamed person.
    const app = st.appearanceOf(ci);
    for (app, 0..) |*slot, k| {
        const h = rng.stream(rng.derive(seed, subject, tick, .genetics_appearance), @intCast(k));
        const a: Fx = if (mi) |m| st.appearanceOf(m)[k] else rng.centred(rng.stream(h, 101));
        const b: Fx = if (fi) |f| st.appearanceOf(f)[k] else a;
        slot.* = blend(a, b, h, appearance_spread);
    }

    // Aptitude. Parent midpoint pulled toward the mean, then an environment
    // term, then variance. A gifted child of unremarkable parents is possible
    // and should be.
    const apt = st.aptitudesOf(ci);
    const env = fixed.div(
        conditions.resources + conditions.stability + conditions.region_index,
        fixed.fromInt(3),
    );
    // One or two things this person is better at. Drawn before the loop so
    // the tilt is a property of the person rather than of each aptitude.
    const tilt_roll = rng.derive(seed, subject, tick, .genetics_aptitude);
    const strong_at = rng.below(tilt_roll, apt.len);
    const second_at = rng.below(rng.stream(tilt_roll, 99), apt.len);

    for (apt, 0..) |*slot, k| {
        const h = rng.stream(rng.derive(seed, subject, tick, .genetics_aptitude), @intCast(k));
        const a: Fx = if (mi) |m| st.aptitudesOf(m)[k] else fixed.half;
        const b: Fx = if (fi) |f| st.aptitudesOf(f)[k] else a;
        const mid = fixed.div(a + b, fixed.fromInt(2));
        const pulled = fixed.lerp(mid, fixed.half, aptitude_regression);
        const shaped = fixed.lerp(pulled, env, environment_weight);
        var value = shaped + rng.nudge(h, aptitude_spread);
        if (k == strong_at) value += aptitude_tilt;
        if (k == second_at) value += fixed.mul(aptitude_tilt, fixed.half);
        slot.* = fixed.unit(value);
    }

    // Traits. Weakly inherited, widely spread.
    const tr = st.traitsOf(ci);
    for (tr, 0..) |*slot, k| {
        const h = rng.stream(rng.derive(seed, subject, tick, .genetics_trait), @intCast(k));
        const a: Fx = if (mi) |m| st.traitsOf(m)[k] else fixed.half;
        const b: Fx = if (fi) |f| st.traitsOf(f)[k] else a;
        const mid = fixed.div(a + b, fixed.fromInt(2));
        const pulled = fixed.lerp(fixed.half, mid, trait_inheritance);
        slot.* = fixed.unit(pulled + rng.nudge(h, trait_spread));
    }

    // Risk. A predisposition is a hazard multiplier that only matters in
    // combination with behaviour and access to care, never a sentence.
    const rk = st.riskOf(ci);
    for (rk, 0..) |*slot, k| {
        const h = rng.stream(rng.derive(seed, subject, tick, .genetics_risk), @intCast(k));
        const a: Fx = if (mi) |m| st.riskOf(m)[k] else 0;
        const b: Fx = if (fi) |f| st.riskOf(f)[k] else a;
        const mid = fixed.div(a + b, fixed.fromInt(2));
        const inherited = fixed.mul(mid, fixed.fromBps(6000));
        const base = fixed.mul(rng.centred(h), fixed.fromBps(3000));
        slot.* = fixed.unit(inherited + base);
    }
}

/// How alike two people look, in the unit interval. One is identical. Used by
/// the family resemblance check and by anything that draws a face.
pub fn resemblance(st: *const Store, a: Id, b: Id) Fx {
    const ia = st.resolve(a) orelse return 0;
    const ib = st.resolve(b) orelse return 0;
    const va = st.appearanceOf(ia);
    const vb = st.appearanceOf(ib);
    var total: i64 = 0;
    for (va, vb) |x, y| total += @abs(x - y);
    const mean = @divTrunc(total, @as(i64, @intCast(va.len)));
    return fixed.unit(fixed.one - @as(Fx, @intCast(mean)));
}

test "a child resembles its parents more than a stranger does" {
    var st = try Store.init(std.testing.allocator, 256);
    defer st.deinit();

    const mother = try st.spawn(0);
    const father = try st.spawn(0);
    const mi = st.resolve(mother).?;
    const fi = st.resolve(father).?;
    @memset(st.appearanceOf(mi), fixed.fromBps(8000));
    @memset(st.appearanceOf(fi), fixed.fromBps(7000));

    var closer: u32 = 0;
    var trial: u64 = 0;
    while (trial < 64) : (trial += 1) {
        const child = try st.spawn(0);
        resolve(&st, child, .{ .mother = mother, .father = father }, .{}, 99, trial);
        const stranger = try st.spawn(0);
        resolve(&st, stranger, .{}, .{}, 1234, trial);
        if (resemblance(&st, child, mother) > resemblance(&st, stranger, mother)) closer += 1;
    }
    try std.testing.expect(closer > 50);
}

test "aptitude regresses toward the mean across generations" {
    var st = try Store.init(std.testing.allocator, 256);
    defer st.deinit();

    const founder_a = try st.spawn(0);
    const founder_b = try st.spawn(0);
    @memset(st.aptitudesOf(st.resolve(founder_a).?), fixed.one);
    @memset(st.aptitudesOf(st.resolve(founder_b).?), fixed.one);

    var mother = founder_a;
    var father = founder_b;
    var generation: u64 = 0;
    while (generation < 4) : (generation += 1) {
        const child = try st.spawn(0);
        resolve(&st, child, .{ .mother = mother, .father = father }, .{}, 7, generation);
        const partner = try st.spawn(0);
        resolve(&st, partner, .{}, .{}, 8, generation);
        mother = child;
        father = partner;
    }
    const last = st.aptitudesOf(st.resolve(mother).?);
    var sum: i64 = 0;
    for (last) |v| sum += v;
    const mean: Fx = @intCast(@divTrunc(sum, @as(i64, @intCast(last.len))));
    try std.testing.expect(mean < fixed.fromBps(8500));
}

test "resolving is deterministic and depends on the tick" {
    var st = try Store.init(std.testing.allocator, 16);
    defer st.deinit();
    const a = try st.spawn(0);
    const b = try st.spawn(0);
    const c = try st.spawn(0);
    resolve(&st, a, .{}, .{}, 42, 1);
    resolve(&st, b, .{}, .{}, 42, 1);
    resolve(&st, c, .{}, .{}, 42, 2);
    // Two different people in the same tick differ because the subject differs.
    try std.testing.expect(resemblance(&st, a, b) < fixed.one);
    // The same inputs twice land identically.
    var again = try Store.init(std.testing.allocator, 4);
    defer again.deinit();
    const d = try again.spawn(0);
    try std.testing.expectEqual(a, d);
    resolve(&again, d, .{}, .{}, 42, 1);
    try std.testing.expectEqualSlices(
        Fx,
        st.appearanceOf(st.resolve(a).?),
        again.appearanceOf(again.resolve(d).?),
    );
}

test "people are not evenly able across the board" {
    var st = try Store.init(std.testing.allocator, 512);
    defer st.deinit();

    // Most people are noticeably better at something than at the rest of it.
    // Without that, the fork between a trade and a classroom never happens.
    var tilted: u32 = 0;
    var trial: u64 = 0;
    while (trial < 300) : (trial += 1) {
        const person = try st.spawn(0);
        resolve(&st, person, .{}, .{}, 4242, trial);
        const apt = st.aptitudesOf(st.resolve(person).?);
        var lowest: Fx = fixed.one;
        var highest: Fx = 0;
        for (apt) |value| {
            lowest = @min(lowest, value);
            highest = @max(highest, value);
        }
        if (highest - lowest > fixed.fromBps(2500)) tilted += 1;
    }
    try std.testing.expect(tilted > 240);
}

test "a hand aptitude and a head aptitude both happen" {
    var st = try Store.init(std.testing.allocator, 512);
    defer st.deinit();

    var hands: u32 = 0;
    var heads: u32 = 0;
    var trial: u64 = 0;
    while (trial < 400) : (trial += 1) {
        const person = try st.spawn(0);
        resolve(&st, person, .{}, .{}, 777, trial);
        const apt = st.aptitudesOf(st.resolve(person).?);
        const manual = apt[@intFromEnum(traits_mod.Aptitude.manual)];
        const academic = @max(
            apt[@intFromEnum(traits_mod.Aptitude.verbal)],
            apt[@intFromEnum(traits_mod.Aptitude.quantitative)],
        );
        if (manual > academic + fixed.fromBps(500)) hands += 1;
        if (academic > manual + fixed.fromBps(500)) heads += 1;
    }
    // Both forks are walked often enough to be real routes rather than
    // curiosities.
    try std.testing.expect(hands > 40);
    try std.testing.expect(heads > 40);
}

test "no inherited value pins a child to an extreme" {
    var st = try Store.init(std.testing.allocator, 512);
    defer st.deinit();
    const mother = try st.spawn(0);
    const father = try st.spawn(0);
    @memset(st.aptitudesOf(st.resolve(mother).?), 0);
    @memset(st.aptitudesOf(st.resolve(father).?), 0);

    var best: Fx = 0;
    var trial: u64 = 0;
    while (trial < 200) : (trial += 1) {
        const child = try st.spawn(0);
        resolve(&st, child, .{ .mother = mother, .father = father }, .{ .resources = fixed.one, .stability = fixed.one, .region_index = fixed.one }, 5, trial);
        for (st.aptitudesOf(st.resolve(child).?)) |v| best = @max(best, v);
    }
    try std.testing.expect(best > fixed.half);
}
