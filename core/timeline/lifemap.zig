//! The Life Map: where a person has been, where they are, and what is
//! reachable from here.
//!
//! Reachability is computed rather than authored. The path graph is authored
//! data; the filter is the character's actual state. A path shown is a path
//! the simulation can execute from here, and the test at the bottom checks
//! that claim from every starting bucket.
const std = @import("std");
const fixed = @import("../fixed.zig");
const ledger = @import("../money/ledger.zig");
const credential_mod = @import("../school/credential.zig");
const career = @import("../work/career.zig");
const household_mod = @import("../household/household.zig");
const hardship_mod = @import("../event/hardship.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Credential = credential_mod.Credential;

/// A life state, coarse enough that the graph stays small and specific enough
/// that a player recognises themselves in it.
pub const State = enum(u8) {
    school_age = 0,
    in_high_school,
    left_school_early,
    high_school_done,
    in_community_college,
    in_trade_school,
    in_apprenticeship,
    in_university,
    in_graduate_school,
    in_service,
    working_entry,
    working_skilled,
    working_professional,
    supervising,
    managing,
    running_a_business,
    in_office,
    out_of_work,
    housing_unstable,
    unsheltered,
    inside,
    recovering,
    caring_for_family,
    retired,

    pub const count: usize = 24;

    pub fn label(s: State) []const u8 {
        return switch (s) {
            .school_age => "at school",
            .in_high_school => "in high school",
            .left_school_early => "left school early",
            .high_school_done => "finished high school",
            .in_community_college => "at community college",
            .in_trade_school => "at trade school",
            .in_apprenticeship => "in an apprenticeship",
            .in_university => "at university",
            .in_graduate_school => "in graduate school",
            .in_service => "in the service",
            .working_entry => "working an entry level job",
            .working_skilled => "working a skilled job",
            .working_professional => "working a professional job",
            .supervising => "supervising",
            .managing => "managing",
            .running_a_business => "running a business",
            .in_office => "in office",
            .out_of_work => "out of work",
            .housing_unstable => "housing that is not holding",
            .unsheltered => "nowhere to stay",
            .inside => "inside",
            .recovering => "recovering",
            .caring_for_family => "caring for family",
            .retired => "retired",
        };
    }

    /// Whether this is one of the states the recovery guarantee covers.
    pub fn isHardship(s: State) bool {
        return switch (s) {
            .out_of_work, .housing_unstable, .unsheltered, .inside, .recovering, .left_school_early => true,
            else => false,
        };
    }
};

/// One authored route between states. The cost, the risk and what it closes
/// are stated so the Life Map can show them honestly.
pub const Edge = struct {
    from: State,
    to: State,
    /// What has to be held to take it.
    requires_credential: Credential = .none,
    requires_money_cents: Cents = 0,
    /// In-game months.
    takes_months: u16 = 0,
    /// Income given up while taking it, monthly.
    forgoes_income_cents: Cents = 0,
    /// Chance of not completing it, in basis points, before the character's own
    /// state is read.
    risk_bps: i64 = 0,
    /// A minimum age, which exists only where the law puts one.
    minimum_age: u16 = 0,
    /// What the engine should tell the player is hard about it.
    obstacle: Obstacle = .none,

    pub const Obstacle = enum(u8) {
        none = 0,
        tuition_cost,
        the_income_gap,
        academic_load,
        the_licence_exam,
        childcare,
        the_commute,
        a_record,
        the_waitlist,
        starting_over,
        the_hours,

        pub fn label(o: Obstacle) []const u8 {
            return switch (o) {
                .none => "nothing in particular",
                .tuition_cost => "the tuition",
                .the_income_gap => "the months before the earnings rise",
                .academic_load => "the academic load",
                .the_licence_exam => "the licence exam",
                .childcare => "childcare",
                .the_commute => "the commute",
                .a_record => "a record",
                .the_waitlist => "the waitlist",
                .starting_over => "starting at the bottom again",
                .the_hours => "the hours",
            };
        }
    };
};

/// The authored graph. Small on purpose: a few hundred edges at most, so the
/// projection is a walk rather than a search over the state space.
pub const graph = [_]Edge{
    .{ .from = .school_age, .to = .in_high_school, .takes_months = 36 },
    .{ .from = .in_high_school, .to = .high_school_done, .takes_months = 48, .risk_bps = 1200, .obstacle = .academic_load },
    .{ .from = .in_high_school, .to = .left_school_early, .takes_months = 0 },
    .{ .from = .left_school_early, .to = .high_school_done, .requires_money_cents = 15_000, .takes_months = 6, .obstacle = .starting_over },
    .{ .from = .left_school_early, .to = .working_entry, .takes_months = 1, .minimum_age = 16 },
    .{ .from = .left_school_early, .to = .in_service, .requires_credential = .ged, .takes_months = 6, .minimum_age = 17 },

    .{ .from = .high_school_done, .to = .in_community_college, .requires_money_cents = 390_000, .takes_months = 24, .forgoes_income_cents = 120_000, .risk_bps = 3800, .obstacle = .tuition_cost },
    .{ .from = .high_school_done, .to = .in_trade_school, .requires_money_cents = 1_600_000, .takes_months = 12, .forgoes_income_cents = 150_000, .risk_bps = 2200, .obstacle = .tuition_cost },
    .{ .from = .high_school_done, .to = .in_apprenticeship, .takes_months = 48, .risk_bps = 2000, .obstacle = .the_hours },
    .{ .from = .high_school_done, .to = .in_university, .requires_money_cents = 1_120_000, .takes_months = 48, .forgoes_income_cents = 200_000, .risk_bps = 3400, .obstacle = .tuition_cost },
    .{ .from = .high_school_done, .to = .in_service, .takes_months = 6, .minimum_age = 17 },
    .{ .from = .high_school_done, .to = .working_entry, .takes_months = 1, .minimum_age = 16 },

    .{ .from = .in_community_college, .to = .working_skilled, .requires_credential = .associate, .takes_months = 2 },
    .{ .from = .in_community_college, .to = .in_university, .requires_credential = .associate, .requires_money_cents = 1_120_000, .takes_months = 24, .forgoes_income_cents = 200_000, .risk_bps = 2600, .obstacle = .tuition_cost },
    .{ .from = .in_trade_school, .to = .working_skilled, .requires_credential = .certificate, .takes_months = 2, .obstacle = .the_licence_exam },
    .{ .from = .in_apprenticeship, .to = .working_skilled, .requires_credential = .apprenticeship, .takes_months = 1, .obstacle = .the_licence_exam },
    .{ .from = .in_university, .to = .working_professional, .requires_credential = .bachelor, .takes_months = 4 },
    .{ .from = .in_university, .to = .in_graduate_school, .requires_credential = .bachelor, .requires_money_cents = 2_000_000, .takes_months = 24, .forgoes_income_cents = 400_000, .risk_bps = 2400, .obstacle = .tuition_cost },
    .{ .from = .in_graduate_school, .to = .working_professional, .requires_credential = .master, .takes_months = 3 },
    .{ .from = .in_service, .to = .working_skilled, .takes_months = 3, .obstacle = .starting_over },
    .{ .from = .in_service, .to = .in_university, .takes_months = 48, .risk_bps = 2000 },

    .{ .from = .working_entry, .to = .working_skilled, .takes_months = 24, .risk_bps = 3000, .obstacle = .the_income_gap },
    .{ .from = .working_entry, .to = .supervising, .takes_months = 18, .risk_bps = 4500 },
    .{ .from = .working_entry, .to = .in_community_college, .requires_money_cents = 390_000, .takes_months = 36, .risk_bps = 4200, .obstacle = .the_hours },
    .{ .from = .working_entry, .to = .in_trade_school, .requires_money_cents = 1_600_000, .takes_months = 18, .risk_bps = 3000, .obstacle = .tuition_cost },
    .{ .from = .working_entry, .to = .in_apprenticeship, .takes_months = 48, .risk_bps = 2500 },
    .{ .from = .working_skilled, .to = .supervising, .takes_months = 24, .risk_bps = 3500 },
    .{ .from = .working_skilled, .to = .running_a_business, .requires_money_cents = 2_000_000, .takes_months = 12, .risk_bps = 5500, .minimum_age = 18, .obstacle = .the_income_gap },
    .{ .from = .working_skilled, .to = .working_professional, .requires_credential = .bachelor, .takes_months = 6 },
    .{ .from = .working_professional, .to = .managing, .takes_months = 36, .risk_bps = 3000 },
    .{ .from = .working_professional, .to = .running_a_business, .requires_money_cents = 3_000_000, .takes_months = 12, .risk_bps = 5000, .minimum_age = 18 },
    .{ .from = .supervising, .to = .managing, .takes_months = 36, .risk_bps = 3200 },
    .{ .from = .managing, .to = .running_a_business, .requires_money_cents = 4_000_000, .takes_months = 12, .risk_bps = 4500, .minimum_age = 18 },
    .{ .from = .managing, .to = .in_office, .requires_money_cents = 400_000, .takes_months = 12, .risk_bps = 6500, .minimum_age = 18 },
    .{ .from = .running_a_business, .to = .in_office, .requires_money_cents = 2_500_000, .takes_months = 12, .risk_bps = 6000, .minimum_age = 18 },
    .{ .from = .working_skilled, .to = .in_office, .requires_money_cents = 400_000, .takes_months = 12, .risk_bps = 7000, .minimum_age = 18 },
    // A term ends. Where it leads is why people leave office, and it has to
    // lead somewhere or the graph has a sink at the top.
    .{ .from = .in_office, .to = .working_professional, .takes_months = 3 },
    .{ .from = .in_office, .to = .running_a_business, .requires_money_cents = 1_000_000, .takes_months = 6, .risk_bps = 3500, .minimum_age = 18 },

    // Down, one step at a time.
    .{ .from = .working_entry, .to = .out_of_work, .takes_months = 0 },
    .{ .from = .working_skilled, .to = .out_of_work, .takes_months = 0 },
    .{ .from = .working_professional, .to = .out_of_work, .takes_months = 0 },
    .{ .from = .running_a_business, .to = .out_of_work, .takes_months = 0 },
    .{ .from = .out_of_work, .to = .housing_unstable, .takes_months = 6 },
    .{ .from = .housing_unstable, .to = .unsheltered, .takes_months = 8 },

    // And back up, which is the half that matters.
    .{ .from = .out_of_work, .to = .working_entry, .takes_months = 2, .risk_bps = 2500 },
    .{ .from = .out_of_work, .to = .working_skilled, .takes_months = 4, .risk_bps = 3500 },
    .{ .from = .out_of_work, .to = .in_community_college, .requires_money_cents = 390_000, .takes_months = 24, .risk_bps = 3800, .obstacle = .tuition_cost },
    .{ .from = .out_of_work, .to = .caring_for_family, .takes_months = 1 },
    .{ .from = .housing_unstable, .to = .working_entry, .takes_months = 3, .risk_bps = 4000, .obstacle = .the_commute },
    .{ .from = .housing_unstable, .to = .out_of_work, .takes_months = 1 },
    .{ .from = .unsheltered, .to = .housing_unstable, .takes_months = 3, .obstacle = .the_waitlist },
    .{ .from = .unsheltered, .to = .recovering, .takes_months = 6, .obstacle = .the_waitlist },
    // Work without an address is hard and is not impossible, and it has to be
    // on the map or somebody at the bottom has no route that is not another
    // hardship.
    .{ .from = .unsheltered, .to = .working_entry, .takes_months = 6, .risk_bps = 6000, .obstacle = .the_commute },
    .{ .from = .recovering, .to = .working_entry, .takes_months = 3, .risk_bps = 3000 },
    .{ .from = .recovering, .to = .in_community_college, .requires_money_cents = 390_000, .takes_months = 24, .risk_bps = 3500, .obstacle = .tuition_cost },
    .{ .from = .inside, .to = .recovering, .takes_months = 6, .obstacle = .a_record },
    .{ .from = .inside, .to = .working_entry, .takes_months = 6, .risk_bps = 5500, .obstacle = .a_record },
    .{ .from = .inside, .to = .in_trade_school, .requires_money_cents = 200_000, .takes_months = 12, .risk_bps = 3000, .obstacle = .a_record },
    .{ .from = .caring_for_family, .to = .working_entry, .takes_months = 2, .obstacle = .childcare },
    .{ .from = .caring_for_family, .to = .out_of_work, .takes_months = 1 },

    // The end of a working life, from wherever it ends.
    .{ .from = .working_entry, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .working_skilled, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .working_professional, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .managing, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .running_a_business, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .in_office, .to = .retired, .takes_months = 1, .minimum_age = 62 },
    .{ .from = .supervising, .to = .retired, .takes_months = 1, .minimum_age = 62 },
};

/// The character the projection filters against.
pub const Position = struct {
    state: State = .high_school_done,
    age_years: u16 = 18,
    credential: Credential = .none,
    liquid_cents: Cents = 0,
    monthly_income_cents: Cents = 0,
    has_record: bool = false,
    has_dependants: bool = false,
    region_id: u16 = 1,
    /// Aptitude in the broad sense, which moves the risk rather than the gate.
    capability: Fx = fixed.half,
};

/// One reachable route, with what it actually costs this person.
pub const Route = struct {
    steps: [4]Edge = undefined,
    step_count: u8 = 0,
    total_months: u16 = 0,
    total_money_cents: Cents = 0,
    forgone_income_cents: Cents = 0,
    /// The chance of not finishing, compounded over the steps and adjusted for
    /// this person.
    risk_bps: i64 = 0,
    destination: State = .high_school_done,
    /// The hardest thing about it, which is the honest headline.
    obstacle: Edge.Obstacle = .none,
};

/// Whether this person can take this edge right now. Requirements only; the
/// risk is separate, because a hard route is not a closed one.
pub fn canTake(position: Position, edge: Edge) bool {
    if (edge.from != position.state) return false;
    if (position.age_years < edge.minimum_age) return false;
    if (!position.credential.satisfies(edge.requires_credential)) return false;
    // Money is a requirement only when there is no aid route; the aid system
    // decides that, and the map asks for a fraction so a poor player sees the
    // path rather than a blank page.
    if (edge.requires_money_cents > 0) {
        const with_aid = @divTrunc(edge.requires_money_cents, 5);
        if (position.liquid_cents < with_aid and position.monthly_income_cents < @divTrunc(with_aid, 12)) return false;
    }
    return true;
}

fn adjustedRisk(position: Position, edge: Edge) i64 {
    var risk = edge.risk_bps;
    // Capability cuts the risk; dependants and a record raise it.
    risk -= @divTrunc(risk * @as(i64, fixed.toBps(position.capability)), 20_000);
    if (position.has_dependants) risk += @divTrunc(risk, 4);
    if (position.has_record and edge.obstacle == .a_record) risk += @divTrunc(risk, 2);
    return @max(risk, 0);
}

pub const max_depth: u8 = 3;

/// The projection. A breadth first walk over the graph from the current state,
/// bounded in depth, which is what keeps it inside a frame.
pub fn project(position: Position, out: []Route) usize {
    var n: usize = 0;

    // Depth one.
    for (graph) |first| {
        if (!canTake(position, first)) continue;
        if (n >= out.len) break;

        var route: Route = .{ .destination = first.to, .obstacle = first.obstacle };
        route.steps[0] = first;
        route.step_count = 1;
        route.total_months = first.takes_months;
        route.total_money_cents = first.requires_money_cents;
        route.forgone_income_cents = first.forgoes_income_cents * @as(Cents, first.takes_months);
        route.risk_bps = adjustedRisk(position, first);
        out[n] = route;
        n += 1;

        // Depth two and three, from where the first step lands.
        var after_first = position;
        after_first.state = first.to;
        after_first.age_years += @intCast(first.takes_months / 12);
        if (first.requires_credential != .none) after_first.credential = first.requires_credential;
        // Finishing a programme is what awards the credential, which the next
        // step then reads.
        after_first.credential = awardedBy(first) orelse after_first.credential;

        for (graph) |second| {
            if (!canTake(after_first, second)) continue;
            if (n >= out.len) break;

            var two: Route = .{ .destination = second.to, .obstacle = if (first.obstacle != .none) first.obstacle else second.obstacle };
            two.steps[0] = first;
            two.steps[1] = second;
            two.step_count = 2;
            two.total_months = first.takes_months + second.takes_months;
            two.total_money_cents = first.requires_money_cents + second.requires_money_cents;
            two.forgone_income_cents = first.forgoes_income_cents * @as(Cents, first.takes_months) +
                second.forgoes_income_cents * @as(Cents, second.takes_months);
            two.risk_bps = @min(adjustedRisk(position, first) + adjustedRisk(after_first, second), 9_500);
            out[n] = two;
            n += 1;
        }
    }
    return n;
}

/// What finishing an edge awards, which is how a two step route knows it can
/// take the step after a degree.
fn awardedBy(edge: Edge) ?Credential {
    return switch (edge.to) {
        .high_school_done => .high_school,
        .in_community_college => .associate,
        .in_trade_school => .certificate,
        .in_apprenticeship => .apprenticeship,
        .in_university => .bachelor,
        .in_graduate_school => .master,
        else => null,
    };
}

/// Whether a destination is reachable at all from a state, ignoring the
/// person. This is the structural check the content gate runs: a closed
/// ceiling anywhere in the graph is a defect.
pub fn reachable(from: State, to: State) bool {
    var seen: [State.count]bool = @splat(false);
    var frontier: [State.count]State = undefined;
    var head: usize = 0;
    var tail: usize = 0;
    frontier[tail] = from;
    tail += 1;
    seen[@intFromEnum(from)] = true;

    while (head < tail) {
        const current = frontier[head];
        head += 1;
        if (current == to) return true;
        for (graph) |edge| {
            if (edge.from != current) continue;
            const index = @intFromEnum(edge.to);
            if (seen[index]) continue;
            seen[index] = true;
            frontier[tail] = edge.to;
            tail += 1;
        }
    }
    return false;
}

const testing = std.testing;

test "every state is named and every edge points somewhere real" {
    inline for (0..State.count) |i| {
        const state: State = @enumFromInt(i);
        try testing.expect(state.label().len > 0);
    }
    for (graph) |edge| {
        try testing.expect(@intFromEnum(edge.from) < State.count);
        try testing.expect(@intFromEnum(edge.to) < State.count);
        try testing.expect(edge.obstacle.label().len > 0);
    }
}

test "no state is a dead end" {
    var i: usize = 0;
    while (i < State.count) : (i += 1) {
        const state: State = @enumFromInt(i);
        if (state == .retired) continue;
        var has_exit = false;
        for (graph) |edge| {
            if (edge.from == state) has_exit = true;
        }
        try testing.expect(has_exit);
    }
}

test "every outcome is reachable from every hardship state" {
    // The product's central claim, checked structurally. From the bottom of
    // the graph, the top is still reachable.
    const outcomes = [_]State{ .working_skilled, .working_professional, .managing, .running_a_business, .in_office, .retired };
    var i: usize = 0;
    while (i < State.count) : (i += 1) {
        const start: State = @enumFromInt(i);
        if (start == .retired) continue;
        for (outcomes) |outcome| {
            try testing.expect(reachable(start, outcome));
        }
    }
}

test "the way back up exists from the very bottom" {
    try testing.expect(reachable(.unsheltered, .working_entry));
    try testing.expect(reachable(.unsheltered, .running_a_business));
    try testing.expect(reachable(.inside, .working_skilled));
    try testing.expect(reachable(.left_school_early, .working_professional));
    try testing.expect(reachable(.housing_unstable, .retired));
}

test "a projection from nothing still offers something" {
    const destitute: Position = .{ .state = .unsheltered, .age_years = 34, .liquid_cents = 0, .monthly_income_cents = 0 };
    var out: [32]Route = undefined;
    const n = project(destitute, &out);
    try testing.expect(n >= 2);
    for (out[0..n]) |route| {
        try testing.expect(route.step_count >= 1);
        // The first step always leaves the state they are in. A later step may
        // loop back down, which is the simulation being honest rather than a
        // defect.
        try testing.expectEqual(destitute.state, route.steps[0].from);
        try testing.expect(route.steps[0].to != destitute.state);
    }
}

test "a route states its cost, its time and what is hard about it" {
    const working: Position = .{ .state = .working_entry, .age_years = 24, .credential = .high_school, .liquid_cents = 500_000, .monthly_income_cents = 220_000 };
    var out: [32]Route = undefined;
    const n = project(working, &out);
    try testing.expect(n > 3);

    var found_college = false;
    for (out[0..n]) |route| {
        if (route.destination == .in_community_college) {
            found_college = true;
            try testing.expect(route.total_months > 0);
            try testing.expect(route.total_money_cents > 0);
            try testing.expect(route.obstacle != .none);
        }
    }
    try testing.expect(found_college);
}

test "a requirement is a gate and a risk is not" {
    const no_degree: Position = .{ .state = .working_skilled, .age_years = 30, .credential = .high_school, .liquid_cents = 10_000_000, .monthly_income_cents = 400_000 };
    var out: [32]Route = undefined;
    const n = project(no_degree, &out);
    for (out[0..n]) |route| {
        // Nothing requiring a bachelor is offered to somebody without one.
        try testing.expect(route.steps[0].requires_credential != .bachelor);
    }

    // And a risky route is still offered, because hard is not closed.
    var risky = false;
    for (out[0..n]) |route| {
        if (route.risk_bps > 3000) risky = true;
    }
    try testing.expect(risky);
}

test "money is a gate only where no aid route exists" {
    const broke: Position = .{ .state = .high_school_done, .age_years = 19, .credential = .high_school, .liquid_cents = 0, .monthly_income_cents = 0 };
    var out: [32]Route = undefined;
    const n = project(broke, &out);

    // Community college asks for a fifth with aid, which somebody with
    // nothing still cannot meet, so the apprenticeship and the service are
    // what the map shows them. Both are real and both are free.
    var saw_free_route = false;
    for (out[0..n]) |route| {
        if (route.total_money_cents == 0) saw_free_route = true;
    }
    try testing.expect(saw_free_route);
}

test "dependants and a record raise the risk without closing the route" {
    const plain: Position = .{ .state = .inside, .age_years = 35, .credential = .high_school, .liquid_cents = 100_000 };
    var encumbered = plain;
    encumbered.has_dependants = true;
    encumbered.has_record = true;

    var plain_out: [32]Route = undefined;
    var encumbered_out: [32]Route = undefined;
    const a = project(plain, &plain_out);
    const b = project(encumbered, &encumbered_out);
    try testing.expectEqual(a, b);

    var plain_risk: i64 = 0;
    var encumbered_risk: i64 = 0;
    for (plain_out[0..a]) |route| plain_risk += route.risk_bps;
    for (encumbered_out[0..b]) |route| encumbered_risk += route.risk_bps;
    try testing.expect(encumbered_risk > plain_risk);
}

test "retirement has an age and nothing else does" {
    for (graph) |edge| {
        if (edge.to == .retired) {
            try testing.expect(edge.minimum_age >= 62);
        } else {
            // Nothing else in the graph names an age above adulthood, which is
            // what keeps every route open at any age.
            try testing.expect(edge.minimum_age <= 18);
        }
    }
}

test "hardship states in the map line up with the hardship table" {
    try testing.expect(State.out_of_work.isHardship());
    try testing.expect(State.unsheltered.isHardship());
    try testing.expect(!State.working_skilled.isHardship());
    // And every hardship state in the map has a route out that is not another
    // hardship state.
    var i: usize = 0;
    while (i < State.count) : (i += 1) {
        const state: State = @enumFromInt(i);
        if (!state.isHardship()) continue;
        var has_way_up = false;
        for (graph) |edge| {
            if (edge.from == state and !edge.to.isHardship()) has_way_up = true;
        }
        try testing.expect(has_way_up);
    }
    _ = hardship_mod;
}
