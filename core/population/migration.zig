//! Who moves where, and why. Moving is a real calculation with a real answer
//! that differs per character, and the engine's quietly radical feature is
//! that it can tell a player moving would be a bad idea for them specifically.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("region.zig");
const labour = @import("labour.zig");
const career = @import("../work/career.zig");
const housing = @import("../money/housing.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Reason = enum(u8) {
    work = 0,
    cheaper_housing,
    a_person,
    family_nearby,
    school,
    care,
    climate,
    a_fresh_start,
    forced_out,

    pub const count: usize = 9;

    pub fn label(r: Reason) []const u8 {
        return switch (r) {
            .work => "work",
            .cheaper_housing => "somewhere cheaper",
            .a_person => "somebody",
            .family_nearby => "to be near family",
            .school => "a school",
            .care => "to be near care",
            .climate => "the weather",
            .a_fresh_start => "a fresh start",
            .forced_out => "no choice",
        };
    }
};

/// What a move actually costs, which is the part that keeps people where they
/// are. A deposit, a van, a month without work, and the network left behind.
pub const Cost = struct {
    deposit_cents: Cents = 0,
    moving_cents: Cents = 0,
    /// Income lost between leaving and starting, monthly figure times months.
    gap_cents: Cents = 0,
    months_without_work: u16 = 0,
    /// How much of the support network does not come with them.
    network_lost: Fx = 0,

    pub fn totalCents(c: Cost) Cents {
        return c.deposit_cents + c.moving_cents + c.gap_cents;
    }
};

pub fn costOf(
    from_region: u16,
    to_region: u16,
    monthly_income_cents: Cents,
    bedrooms: u8,
    has_a_job_waiting: bool,
    closeness_left_behind: Fx,
) Cost {
    const rent = housing.marketRentCents(to_region, bedrooms);
    const far = from_region != to_region;
    const market = labour.marketFor(to_region);
    const months: u16 = if (has_a_job_waiting) 0 else labour.expectedSearchMonths(market, .retail, true);

    return .{
        .deposit_cents = rent * 2,
        .moving_cents = if (far) 180_000 else 60_000,
        .gap_cents = monthly_income_cents * @as(Cents, months),
        .months_without_work = months,
        .network_lost = if (far) closeness_left_behind else fixed.mul(closeness_left_behind, fixed.fromBps(2000)),
    };
}

/// What a move is worth, over a horizon. Positive is better off, negative is
/// not, and the engine answers honestly either way.
pub const Verdict = struct {
    monthly_difference_cents: Cents = 0,
    break_even_months: ?u16 = null,
    /// What is better and what is worse, so a host can say something true
    /// rather than a single number.
    better_work: bool = false,
    cheaper: bool = false,
    better_schools: bool = false,
    better_care: bool = false,
    costs_the_network: bool = false,

    pub fn worthIt(v: Verdict, horizon_months: u16) bool {
        const months = v.break_even_months orelse return false;
        return months <= horizon_months;
    }
};

pub fn evaluate(
    from_region: u16,
    to_region: u16,
    occupation_id: u16,
    candidate: career.Candidate,
    monthly_income_cents: Cents,
    bedrooms: u8,
    has_a_job_waiting: bool,
    closeness_left_behind: Fx,
) Verdict {
    const from = region_mod.byId(from_region);
    const to = region_mod.byId(to_region);
    var verdict: Verdict = .{};

    // What the same work pays there, against what the housing costs.
    var there = candidate;
    there.region_id = to_region;
    const occupation = career.byId(occupation_id) orelse career.catalogue[0];
    const wage_here = career.monthlyWageCents(occupation, candidate, fixed.half, occupation.hours_per_week);
    const wage_there = career.monthlyWageCents(occupation, there, fixed.half, occupation.hours_per_week);

    const rent_here = housing.marketRentCents(from_region, bedrooms);
    const rent_there = housing.marketRentCents(to_region, bedrooms);

    verdict.monthly_difference_cents = (wage_there - rent_there) - (wage_here - rent_here);
    verdict.better_work = wage_there > wage_here;
    verdict.cheaper = rent_there < rent_here;
    verdict.better_schools = to.school_index > from.school_index;
    verdict.better_care = to.care_index > from.care_index;

    const cost = costOf(from_region, to_region, monthly_income_cents, bedrooms, has_a_job_waiting, closeness_left_behind);
    verdict.costs_the_network = cost.network_lost > fixed.fromBps(3000);

    if (verdict.monthly_difference_cents > 0) {
        const months = @divTrunc(cost.totalCents(), verdict.monthly_difference_cents);
        verdict.break_even_months = @intCast(@min(months, 1200));
    }
    return verdict;
}

/// Where somebody would go, given what they are looking for. Answers a region
/// rather than a place, because the place is the host's.
pub fn bestDestination(reason: Reason, from_region: u16, occupation_family: career.Family) u16 {
    var best: u16 = from_region;
    var best_score: i64 = std.math.minInt(i64);

    var candidate: u16 = 0;
    while (candidate < region_mod.defaults.len) : (candidate += 1) {
        const region = region_mod.byId(candidate);
        const market = labour.marketFor(candidate);
        const score: i64 = switch (reason) {
            .work => @as(i64, market.openingsFor(occupation_family)) * 10 - @divTrunc(@as(i64, fixed.toBps(region.rent_index)), 100),
            .cheaper_housing => -@as(i64, fixed.toBps(region.rent_index)),
            .school => @as(i64, fixed.toBps(region.school_index)),
            .care => @as(i64, fixed.toBps(region.care_index)),
            .climate => -@as(i64, fixed.toBps(region.winter_severity)),
            .a_fresh_start, .forced_out => if (candidate == from_region) std.math.minInt(i64) + 1 else @as(i64, market.openingsFor(.informal)),
            // These two are about a specific person, so the caller already
            // knows the region and the ranking has nothing to add.
            .a_person, .family_nearby => if (candidate == from_region) 1 else 0,
        };
        if (score > best_score) {
            best_score = score;
            best = candidate;
        }
    }
    return best;
}

/// Whether somebody actually goes. Most people do not move even when the
/// numbers say they should, which is a real and well documented fact about
/// labour mobility, and the engine models the reluctance rather than assuming
/// it away.
pub fn wouldMove(
    verdict: Verdict,
    reason: Reason,
    liquid_cents: Cents,
    cost: Cost,
    rootedness: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (reason == .forced_out) return true;
    if (liquid_cents < cost.totalCents()) return false;

    const payoff: Fx = if (verdict.worthIt(36)) fixed.fromBps(6000) else fixed.fromBps(1500);
    const pull: Fx = switch (reason) {
        .a_person, .family_nearby => fixed.fromBps(7000),
        .work => fixed.fromBps(5000),
        .cheaper_housing => fixed.fromBps(4000),
        .school, .care => fixed.fromBps(4500),
        .climate => fixed.fromBps(2000),
        .a_fresh_start => fixed.fromBps(3500),
        .forced_out => fixed.one,
    };
    // Rootedness holds people back hard, and never all the way: somebody
    // with everything here still sometimes goes.
    const odds = fixed.unit(fixed.mul(payoff, fixed.fromBps(5000)) + fixed.mul(pull, fixed.fromBps(5000)) - fixed.mul(rootedness, fixed.fromBps(4500)));
    const h = rng.derive(seed, subject, tick, .region_draw);
    return rng.chance(h, odds);
}

const testing = std.testing;

test "every reason is named" {
    inline for (0..Reason.count) |i| {
        const reason: Reason = @enumFromInt(i);
        try testing.expect(reason.label().len > 0);
    }
}

test "moving costs a deposit, a van and the gap" {
    const cost = costOf(3, 0, 250_000, 1, false, fixed.fromBps(8000));
    try testing.expect(cost.deposit_cents > 0);
    try testing.expect(cost.moving_cents > 0);
    try testing.expect(cost.gap_cents > 0);
    try testing.expect(cost.totalCents() > cost.deposit_cents);

    // A job waiting removes the gap, which is the single biggest term.
    const with_job = costOf(3, 0, 250_000, 1, true, fixed.fromBps(8000));
    try testing.expectEqual(@as(Cents, 0), with_job.gap_cents);
    try testing.expect(with_job.totalCents() < cost.totalCents());
}

test "a move within a region costs less and keeps the network" {
    const near = costOf(1, 1, 250_000, 2, true, fixed.fromBps(9000));
    const far = costOf(1, 0, 250_000, 2, true, fixed.fromBps(9000));
    try testing.expect(near.moving_cents < far.moving_cents);
    try testing.expect(near.network_lost < far.network_lost);
}

test "the engine says plainly when moving is a bad idea" {
    // A cashier moving a family from a cheap rural region to an expensive
    // urban one: the wage rises and the rent on three bedrooms rises further,
    // so the household ends up behind. A single person in one bedroom would
    // come out ahead on the same move, which is the point of asking per
    // character rather than per region.
    var candidate: career.Candidate = .{ .age_years = 25, .region_id = 3 };
    candidate.credential.award(.high_school);
    const verdict = evaluate(3, 0, 3, candidate, 200_000, 3, true, fixed.fromBps(7000));
    try testing.expect(verdict.better_work);
    try testing.expect(!verdict.cheaper);
    try testing.expect(verdict.monthly_difference_cents < 0);
    try testing.expect(verdict.break_even_months == null);
    try testing.expect(!verdict.worthIt(120));
}

test "and says when it is a good one" {
    // The same family move in reverse: the wage falls and the rent falls
    // further, so they come out ahead.
    var candidate: career.Candidate = .{ .age_years = 25, .region_id = 0 };
    candidate.credential.award(.high_school);
    const verdict = evaluate(0, 3, 3, candidate, 300_000, 3, true, fixed.fromBps(2000));
    try testing.expect(verdict.cheaper);
    try testing.expect(verdict.monthly_difference_cents > 0);
    try testing.expect(verdict.break_even_months != null);
}

test "a verdict names what is better and what is worse" {
    var candidate: career.Candidate = .{ .age_years = 30, .region_id = 3 };
    candidate.credential.award(.bachelor);
    const verdict = evaluate(3, 1, 31, candidate, 400_000, 2, true, fixed.fromBps(8000));
    try testing.expect(verdict.better_schools);
    try testing.expect(verdict.costs_the_network);
}

test "the destination follows the reason" {
    // Looking for work in technology points at the urban core; looking for
    // cheap housing points away from it.
    try testing.expectEqual(@as(u16, 0), bestDestination(.work, 3, .technology));
    try testing.expectEqual(@as(u16, 3), bestDestination(.cheaper_housing, 0, .retail));
    // And farm work points the other way again.
    try testing.expectEqual(@as(u16, 3), bestDestination(.work, 0, .agriculture));
}

test "a fresh start is anywhere but here" {
    const from: u16 = 1;
    try testing.expect(bestDestination(.a_fresh_start, from, .retail) != from);
    try testing.expect(bestDestination(.forced_out, from, .retail) != from);
}

test "nobody moves without the money for it" {
    const cost = costOf(3, 0, 250_000, 1, false, fixed.half);
    const verdict: Verdict = .{ .monthly_difference_cents = 100_000, .break_even_months = 12 };
    try testing.expect(!wouldMove(verdict, .work, 0, cost, fixed.half, 1, 1, 1));
    try testing.expect(!wouldMove(verdict, .work, cost.totalCents() - 1, cost, fixed.half, 1, 1, 1));
}

test "being rooted keeps people where they are even when the numbers say go" {
    const cost = costOf(3, 0, 250_000, 1, true, fixed.half);
    const verdict: Verdict = .{ .monthly_difference_cents = 200_000, .break_even_months = 6 };

    var rootless_moves: u32 = 0;
    var rooted_moves: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (wouldMove(verdict, .work, 5_000_000, cost, 0, 3, trial, 1)) rootless_moves += 1;
        if (wouldMove(verdict, .work, 5_000_000, cost, fixed.one, 3, trial, 1)) rooted_moves += 1;
    }
    try testing.expect(rootless_moves > rooted_moves);
    // And somebody rooted still goes sometimes, because people do.
    try testing.expect(rooted_moves > 0);
}

test "being forced out moves somebody whatever the numbers say" {
    const cost = costOf(1, 2, 200_000, 1, false, fixed.one);
    try testing.expect(wouldMove(.{}, .forced_out, 0, cost, fixed.one, 1, 1, 1));
}

test "a person pulls harder than a wage" {
    const cost = costOf(1, 0, 250_000, 1, true, fixed.half);
    const flat: Verdict = .{};

    var for_work: u32 = 0;
    var for_somebody: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (wouldMove(flat, .work, 5_000_000, cost, fixed.half, 7, trial, 1)) for_work += 1;
        if (wouldMove(flat, .a_person, 5_000_000, cost, fixed.half, 7, trial, 1)) for_somebody += 1;
    }
    try testing.expect(for_somebody > for_work);
}
