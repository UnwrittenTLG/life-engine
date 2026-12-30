//! How a person is spoken of. Reputation is per circle rather than global,
//! moved by what was witnessed and by gossip travelling along edges with
//! distortion, and it gates invitations, referrals, dating and how a place
//! greets somebody.
//!
//! It is recoverable, slowly, which is what matters after a conviction, a
//! scandal, or a decade nobody wants to talk about.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;

/// The circles a person is spoken of in. Separate on purpose: somebody can be
/// respected at work and finished at church, and the two do not average.
pub const Circle = enum(u8) {
    family = 0,
    workplace,
    school,
    neighbourhood,
    friends,
    congregation,
    trade,
    online,

    pub const count: usize = 8;

    pub fn label(c: Circle) []const u8 {
        return switch (c) {
            .family => "the family",
            .workplace => "work",
            .school => "school",
            .neighbourhood => "the neighbourhood",
            .friends => "friends",
            .congregation => "the congregation",
            .trade => "the trade",
            .online => "online",
        };
    }

    /// How fast news travels in it, which is most of why a small town and a
    /// city feel different.
    pub fn spread(c: Circle) Fx {
        return switch (c) {
            .family => fixed.fromBps(9000),
            .neighbourhood => fixed.fromBps(7000),
            .congregation => fixed.fromBps(7500),
            .workplace => fixed.fromBps(6500),
            .school => fixed.fromBps(8000),
            .friends => fixed.fromBps(6000),
            .trade => fixed.fromBps(5000),
            .online => fixed.fromBps(9500),
        };
    }

    /// How long it remembers, in months, which is the other half.
    pub fn memoryMonths(c: Circle) u16 {
        return switch (c) {
            .family => 480,
            .neighbourhood => 180,
            .congregation => 240,
            .workplace => 72,
            .school => 60,
            .friends => 120,
            .trade => 150,
            // The one that never forgets, because nothing there is ever
            // actually deleted.
            .online => 600,
        };
    }
};

/// What gets somebody talked about. The engine carries the shape of the thing
/// and never a judgement of the person.
pub const Event = enum(u8) {
    kindness_seen = 0,
    reliability_shown,
    achievement,
    promotion,
    graduation,
    generosity,
    a_public_row,
    a_broken_promise,
    a_debt_unpaid,
    a_job_lost,
    an_arrest,
    a_conviction,
    a_dependency_seen,
    an_affair,
    a_bankruptcy,
    an_eviction,
    recovery_seen,
    making_amends,
    years_of_quiet,

    pub const count: usize = 19;

    pub fn label(e: Event) []const u8 {
        return switch (e) {
            .kindness_seen => "a kindness somebody saw",
            .reliability_shown => "turning up when it mattered",
            .achievement => "something achieved",
            .promotion => "a promotion",
            .graduation => "a graduation",
            .generosity => "generosity",
            .a_public_row => "a row in public",
            .a_broken_promise => "a promise broken",
            .a_debt_unpaid => "a debt not paid",
            .a_job_lost => "a job lost",
            .an_arrest => "an arrest",
            .a_conviction => "a conviction",
            .a_dependency_seen => "a dependency somebody saw",
            .an_affair => "an affair",
            .a_bankruptcy => "a bankruptcy",
            .an_eviction => "an eviction",
            .recovery_seen => "getting clean, where people saw it",
            .making_amends => "making amends",
            .years_of_quiet => "years of nothing going wrong",
        };
    }

    /// What it moves a reputation by, in the unit interval either way. Bad
    /// news moves further than good news, which is the asymmetry everybody
    /// knows and nobody likes.
    pub fn weight(e: Event) i32 {
        return switch (e) {
            .kindness_seen => fixed.fromBps(400),
            .reliability_shown => fixed.fromBps(500),
            .achievement => fixed.fromBps(900),
            .promotion => fixed.fromBps(800),
            .graduation => fixed.fromBps(1000),
            .generosity => fixed.fromBps(700),
            .years_of_quiet => fixed.fromBps(300),
            .recovery_seen => fixed.fromBps(1200),
            .making_amends => fixed.fromBps(1500),
            .a_public_row => -fixed.fromBps(900),
            .a_broken_promise => -fixed.fromBps(1100),
            .a_debt_unpaid => -fixed.fromBps(1000),
            .a_job_lost => -fixed.fromBps(500),
            .an_arrest => -fixed.fromBps(1800),
            .a_conviction => -fixed.fromBps(3200),
            .a_dependency_seen => -fixed.fromBps(1600),
            .an_affair => -fixed.fromBps(2200),
            .a_bankruptcy => -fixed.fromBps(900),
            .an_eviction => -fixed.fromBps(800),
        };
    }

    /// Which circles hear about it at all. A conviction reaches everywhere; a
    /// promotion reaches the people who care about promotions.
    pub fn reaches(e: Event, circle: Circle) bool {
        return switch (e) {
            .an_arrest, .a_conviction => true,
            .promotion, .a_job_lost => circle == .workplace or circle == .family or circle == .friends or circle == .trade,
            .graduation, .achievement => circle != .trade,
            .a_debt_unpaid, .a_bankruptcy, .an_eviction => circle == .neighbourhood or circle == .family or circle == .trade,
            .an_affair => circle != .trade and circle != .online,
            .a_dependency_seen, .recovery_seen => circle != .online,
            .years_of_quiet => true,
            else => circle != .online,
        };
    }
};

/// A person's standing, one value per circle. Half is unremarkable, which is
/// where almost everybody sits and where nobody is talked about at all.
pub const Standing = struct {
    value: [Circle.count]Fx = @splat(fixed.half),
    /// Months since each circle last heard anything, which is what lets it fade.
    quiet_months: [Circle.count]u16 = @splat(0),

    pub fn in(s: Standing, circle: Circle) Fx {
        return s.value[@intFromEnum(circle)];
    }

    /// Whether somebody is spoken badly of anywhere, which is what a host shows
    /// rather than eight numbers.
    pub fn worstCircle(s: Standing) ?Circle {
        var worst: ?Circle = null;
        var lowest: Fx = fixed.fromBps(3500);
        var i: usize = 0;
        while (i < Circle.count) : (i += 1) {
            if (s.value[i] < lowest) {
                lowest = s.value[i];
                worst = @enumFromInt(i);
            }
        }
        return worst;
    }

    pub fn bestCircle(s: Standing) ?Circle {
        var best: ?Circle = null;
        var highest: Fx = fixed.fromBps(6500);
        var i: usize = 0;
        while (i < Circle.count) : (i += 1) {
            if (s.value[i] > highest) {
                highest = s.value[i];
                best = @enumFromInt(i);
            }
        }
        return best;
    }
};

/// Something happened and somebody saw it. `witnesses` is how many people in
/// that circle were there, which decides whether it travels at all.
pub fn witnessed(standing: *Standing, circle: Circle, event: Event, witnesses: u8) void {
    if (!event.reaches(circle)) return;
    if (witnesses == 0) return;
    const index = @intFromEnum(circle);
    const seen = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(witnesses, 10))), fixed.fromInt(10)));
    const moved = fixed.mul(event.weight(), fixed.unit(fixed.fromBps(4000) + fixed.mul(seen, fixed.fromBps(6000))));
    standing.value[index] = fixed.unit(standing.value[index] + moved);
    standing.quiet_months[index] = 0;
}

/// Gossip: the same news reaching a circle that was not there, through
/// somebody who was. It arrives weaker and distorted, and the distortion is
/// always in the direction of the worse story.
pub fn travels(
    standing: *Standing,
    from: Circle,
    to: Circle,
    event: Event,
    closeness_between: Fx,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (from == to) return false;
    if (!event.reaches(to)) return false;

    const h = rng.derive(seed, subject, tick, .memory_salience);
    const odds = fixed.unit(
        fixed.mul(from.spread(), fixed.fromBps(4000)) +
            fixed.mul(to.spread(), fixed.fromBps(3000)) +
            fixed.mul(closeness_between, fixed.fromBps(3000)),
    );
    if (!rng.chance(h, fixed.mul(odds, fixed.fromBps(5000)))) return false;

    const index = @intFromEnum(to);
    var moved = fixed.mul(event.weight(), fixed.fromBps(6000));
    // The distortion: a story gets worse on the way round, never better.
    if (moved < 0) moved = fixed.mul(moved, fixed.fromBps(13000));
    standing.value[index] = fixed.unit(standing.value[index] + moved);
    standing.quiet_months[index] = 0;
    return true;
}

/// A month of nothing happening. Every circle drifts back toward unremarkable
/// at its own speed, which is the whole of how a reputation recovers.
pub fn month(standing: *Standing) void {
    var i: usize = 0;
    while (i < Circle.count) : (i += 1) {
        const circle: Circle = @enumFromInt(i);
        standing.quiet_months[i] +|= 1;
        // The rate is one over the circle's memory, so a workplace forgets in
        // six years and the internet does not forget at all.
        const rate = fixed.div(fixed.one, fixed.fromInt(@intCast(circle.memoryMonths())));
        const toward = fixed.half - standing.value[i];
        standing.value[i] = fixed.unit(standing.value[i] + fixed.mul(toward, rate));
    }
}

/// What a standing actually gates. Each of these is read somewhere else in the
/// engine, which is what makes reputation a mechanic rather than a number.
pub fn referralChance(standing: Standing, circle: Circle) Fx {
    return fixed.unit(fixed.mul(standing.in(circle), fixed.fromBps(9000)));
}

pub fn invitationChance(standing: Standing, circle: Circle) Fx {
    return fixed.unit(fixed.fromBps(2000) + fixed.mul(standing.in(circle), fixed.fromBps(7000)));
}

pub fn datingPool(standing: Standing) Fx {
    // Dating reads the circles a stranger could plausibly ask about.
    const social = fixed.div(
        standing.in(.friends) + standing.in(.neighbourhood) + standing.in(.online),
        fixed.fromInt(3),
    );
    return fixed.unit(fixed.fromBps(3000) + fixed.mul(social, fixed.fromBps(7000)));
}

/// How a place greets somebody, which is the thing a player feels rather than
/// reads.
pub const Greeting = enum(u8) {
    warm = 0,
    ordinary,
    cool,
    unwelcome,

    pub fn label(g: Greeting) []const u8 {
        return switch (g) {
            .warm => "warmly",
            .ordinary => "the way anybody is greeted",
            .cool => "coolly",
            .unwelcome => "as somebody who should not have come",
        };
    }
};

pub fn greeting(standing: Standing, circle: Circle) Greeting {
    const value = standing.in(circle);
    if (value >= fixed.fromBps(7000)) return .warm;
    if (value >= fixed.fromBps(4000)) return .ordinary;
    if (value >= fixed.fromBps(2000)) return .cool;
    return .unwelcome;
}

const testing = std.testing;

test "every circle and event is named" {
    inline for (0..Circle.count) |i| {
        const circle: Circle = @enumFromInt(i);
        try testing.expect(circle.label().len > 0);
        try testing.expect(circle.memoryMonths() > 0);
    }
    inline for (0..Event.count) |i| {
        const event: Event = @enumFromInt(i);
        try testing.expect(event.label().len > 0);
    }
}

test "a reputation starts unremarkable and nobody is talked about" {
    const standing: Standing = .{};
    try testing.expectEqual(fixed.half, standing.in(.workplace));
    try testing.expect(standing.worstCircle() == null);
    try testing.expect(standing.bestCircle() == null);
    try testing.expectEqual(Greeting.ordinary, greeting(standing, .neighbourhood));
}

test "circles do not average: respected at work and finished elsewhere" {
    var standing: Standing = .{};
    witnessed(&standing, .workplace, .promotion, 8);
    witnessed(&standing, .congregation, .an_affair, 8);
    try testing.expect(standing.in(.workplace) > fixed.half);
    try testing.expect(standing.in(.congregation) < fixed.half);
    try testing.expectEqual(Circle.congregation, standing.worstCircle().?);
}

test "bad news moves further than good news" {
    var good: Standing = .{};
    var bad: Standing = .{};
    witnessed(&good, .neighbourhood, .achievement, 10);
    witnessed(&bad, .neighbourhood, .an_affair, 10);
    const up = good.in(.neighbourhood) - fixed.half;
    const down = fixed.half - bad.in(.neighbourhood);
    try testing.expect(down > up);
}

test "nobody saw it, nothing happened" {
    var standing: Standing = .{};
    witnessed(&standing, .workplace, .a_conviction, 0);
    try testing.expectEqual(fixed.half, standing.in(.workplace));
}

test "a conviction reaches everywhere and a promotion does not" {
    inline for (0..Circle.count) |i| {
        try testing.expect(Event.a_conviction.reaches(@enumFromInt(i)));
    }
    try testing.expect(Event.promotion.reaches(.workplace));
    try testing.expect(!Event.promotion.reaches(.congregation));
}

test "gossip travels, arrives weaker, and gets worse on the way" {
    var direct: Standing = .{};
    witnessed(&direct, .workplace, .a_dependency_seen, 10);
    const first_hand = fixed.half - direct.in(.workplace);

    var heard: Standing = .{};
    var travelled = false;
    var trial: u64 = 0;
    while (trial < 200 and !travelled) : (trial += 1) {
        travelled = travels(&heard, .workplace, .neighbourhood, .a_dependency_seen, fixed.fromBps(8000), 3, trial, 1);
    }
    try testing.expect(travelled);
    const second_hand = fixed.half - heard.in(.neighbourhood);
    try testing.expect(second_hand > 0);
    // Weaker than seeing it, and distorted in the worse direction rather than
    // simply faded.
    try testing.expect(second_hand < first_hand);
    try testing.expect(second_hand > fixed.mul(first_hand, fixed.fromBps(4000)));
}

test "a reputation recovers, slowly, and the internet does not forget" {
    var standing: Standing = .{};
    witnessed(&standing, .workplace, .a_conviction, 10);
    witnessed(&standing, .online, .a_conviction, 10);
    const workplace_after = standing.in(.workplace);
    const online_after = standing.in(.online);

    var months: u32 = 0;
    while (months < 72) : (months += 1) month(&standing);

    try testing.expect(standing.in(.workplace) > workplace_after);
    try testing.expect(standing.in(.online) > online_after);
    // Six years is most of a workplace's memory and almost none of the
    // internet's.
    const workplace_recovery = standing.in(.workplace) - workplace_after;
    const online_recovery = standing.in(.online) - online_after;
    try testing.expect(workplace_recovery > online_recovery * 3);
}

test "making amends moves it more than anything else a person can do" {
    try testing.expect(Event.making_amends.weight() > Event.achievement.weight());
    try testing.expect(Event.recovery_seen.weight() > Event.promotion.weight());

    var standing: Standing = .{};
    witnessed(&standing, .family, .a_dependency_seen, 10);
    const low = standing.in(.family);
    witnessed(&standing, .family, .recovery_seen, 10);
    witnessed(&standing, .family, .making_amends, 10);
    try testing.expect(standing.in(.family) > low);
}

test "a standing gates a referral, an invitation and a dating pool" {
    var high: Standing = .{};
    var low: Standing = .{};
    var i: usize = 0;
    while (i < Circle.count) : (i += 1) {
        high.value[i] = fixed.fromBps(9000);
        low.value[i] = fixed.fromBps(1000);
    }
    try testing.expect(referralChance(high, .workplace) > referralChance(low, .workplace));
    try testing.expect(invitationChance(high, .friends) > invitationChance(low, .friends));
    try testing.expect(datingPool(high) > datingPool(low));
    // And a low standing never closes the door entirely.
    try testing.expect(datingPool(low) > 0);
    try testing.expect(invitationChance(low, .friends) > 0);
}

test "a place greets somebody by what it has heard" {
    var standing: Standing = .{};
    try testing.expectEqual(Greeting.ordinary, greeting(standing, .neighbourhood));
    standing.value[@intFromEnum(Circle.neighbourhood)] = fixed.fromBps(8000);
    try testing.expectEqual(Greeting.warm, greeting(standing, .neighbourhood));
    standing.value[@intFromEnum(Circle.neighbourhood)] = fixed.fromBps(2500);
    try testing.expectEqual(Greeting.cool, greeting(standing, .neighbourhood));
    standing.value[@intFromEnum(Circle.neighbourhood)] = fixed.fromBps(500);
    try testing.expectEqual(Greeting.unwelcome, greeting(standing, .neighbourhood));
}


test "every event this engine reports reaches the circle it is reported to" {
    // witnessed() drops an event that does not reach the circle it was given,
    // and says nothing about it. A caller that picked the wrong circle is a
    // line of code that does nothing, so the pairs the engine itself reports
    // are checked here against the same rule.
    const Pair = struct { circle: Circle, event: Event };
    const reported = [_]Pair{
        .{ .circle = .workplace, .event = .a_job_lost },
        .{ .circle = .friends, .event = .a_job_lost },
        .{ .circle = .workplace, .event = .years_of_quiet },
        .{ .circle = .family, .event = .graduation },
        .{ .circle = .school, .event = .graduation },
        .{ .circle = .family, .event = .a_debt_unpaid },
        .{ .circle = .neighbourhood, .event = .a_debt_unpaid },
        .{ .circle = .family, .event = .a_bankruptcy },
        .{ .circle = .neighbourhood, .event = .a_bankruptcy },
        .{ .circle = .neighbourhood, .event = .an_eviction },
        .{ .circle = .family, .event = .a_broken_promise },
        .{ .circle = .family, .event = .kindness_seen },
        .{ .circle = .workplace, .event = .kindness_seen },
        .{ .circle = .school, .event = .kindness_seen },
        .{ .circle = .neighbourhood, .event = .kindness_seen },
        .{ .circle = .friends, .event = .kindness_seen },
        .{ .circle = .family, .event = .a_public_row },
        .{ .circle = .family, .event = .reliability_shown },
        .{ .circle = .family, .event = .a_dependency_seen },
        .{ .circle = .family, .event = .recovery_seen },
        .{ .circle = .neighbourhood, .event = .achievement },
        .{ .circle = .neighbourhood, .event = .an_arrest },
        .{ .circle = .neighbourhood, .event = .a_conviction },
    };
    for (reported) |pair| {
        try std.testing.expect(pair.event.reaches(pair.circle));
        var standing: Standing = .{};
        witnessed(&standing, pair.circle, pair.event, 5);
        try std.testing.expect(standing.in(pair.circle) != fixed.half);
    }
}
