//! Directional relationship edges. Your brother can trust you more than you
//! trust him, and the asymmetry is the drama, so every edge is one way and a
//! pair is two edges.
//!
//! Decay is lazy. An edge stores the day it was last touched and resolves on
//! read, so a save holding a hundred thousand edges costs nothing per day.
const std = @import("std");
const fixed = @import("../fixed.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const family = @import("family.zig");
const aging = @import("../person/aging.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;

pub const Error = error{ EdgesFull, RomanceRefused };

pub const Kind = enum(u8) {
    acquaintance = 0,
    friend,
    close_friend,
    classmate,
    coworker,
    neighbour,
    family,
    partner,
    spouse,
    ex,
    rival,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .acquaintance => "acquaintance",
            .friend => "friend",
            .close_friend => "close friend",
            .classmate => "classmate",
            .coworker => "coworker",
            .neighbour => "neighbour",
            .family => "family",
            .partner => "partner",
            .spouse => "spouse",
            .ex => "ex",
            .rival => "rival",
        };
    }

    /// Family never decays to nothing and is never evicted. A sibling you have
    /// not spoken to in thirty years is still a sibling.
    pub fn isPermanent(k: Kind) bool {
        return k == .family or k == .spouse or k == .ex;
    }

    /// Whether this kind is bound to a context that can end. A work friendship
    /// dies with the job unless somebody deliberately keeps it.
    pub fn isContextual(k: Kind) bool {
        return k == .classmate or k == .coworker or k == .neighbour;
    }
};

/// Where two people met. It is carried for the life of the edge because it is
/// the thing people actually tell each other, and because some of the places
/// on this list are where a life turned: a shelter, a programme, a visiting
/// room, a ward.
pub const Meeting = enum(u8) {
    born_into_it = 0,
    school,
    work,
    the_neighbourhood,
    through_somebody,
    a_bar_or_a_party,
    an_app,
    a_congregation,
    a_team_or_a_club,
    the_service,
    a_treatment_programme,
    a_support_group,
    a_shelter,
    inside,
    a_waiting_room,
    a_courthouse,
    a_bus_or_a_train,
    a_queue,
    online,

    pub const count: usize = 19;

    pub fn label(m: Meeting) []const u8 {
        return switch (m) {
            .born_into_it => "they were born into it",
            .school => "school",
            .work => "work",
            .the_neighbourhood => "the neighbourhood",
            .through_somebody => "somebody they both knew",
            .a_bar_or_a_party => "a bar or a party",
            .an_app => "an app",
            .a_congregation => "a congregation",
            .a_team_or_a_club => "a team or a club",
            .the_service => "the service",
            .a_treatment_programme => "a treatment programme",
            .a_support_group => "a support group",
            .a_shelter => "a shelter",
            .inside => "inside",
            .a_waiting_room => "a waiting room",
            .a_courthouse => "a courthouse",
            .a_bus_or_a_train => "a bus",
            .a_queue => "a queue",
            .online => "online",
        };
    }

    /// Whether both of them were at the bottom of something when they met.
    /// A relationship that started there carries a different weight, and the
    /// dialogue system reads it.
    pub fn metInHardship(m: Meeting) bool {
        return switch (m) {
            .a_treatment_programme, .a_support_group, .a_shelter, .inside, .a_waiting_room, .a_courthouse => true,
            else => false,
        };
    }

    /// How much a shared bottom binds two people, which is real and is why
    /// these relationships are both stronger and more fragile than the rest.
    pub fn bindsBps(m: Meeting) i64 {
        return if (m.metInHardship()) 1_800 else 0;
    }
};

/// The dimensions an edge carries. Closeness is contact and shared history,
/// trust is whether a promise is believed, and the two move separately on
/// purpose.
pub const Edge = struct {
    from: Id = store_mod.nobody,
    to: Id = store_mod.nobody,
    kind: Kind = .acquaintance,
    closeness: Fx = 0,
    trust: Fx = fixed.half,
    affection: Fx = fixed.half,
    attraction: Fx = 0,
    tension: Fx = 0,
    obligation: Fx = 0,
    /// Where they met, carried for the life of the edge.
    met_at: Meeting = .through_somebody,
    last_touch_day: u32 = 0,
    next: u32 = store_mod.no_slot,
};

/// Daily decay, applied on read for however many days have passed. Tension
/// decays slowly and spikes fast, which is what an unresolved argument does.
fn dailyDecay(kind: Kind) struct { closeness: Fx, tension: Fx } {
    const slow = fixed.fromBps(6);
    const quick = fixed.fromBps(28);
    return switch (kind) {
        .family, .spouse => .{ .closeness = fixed.fromBps(2), .tension = slow },
        .close_friend, .partner => .{ .closeness = fixed.fromBps(9), .tension = slow },
        .friend => .{ .closeness = fixed.fromBps(16), .tension = slow },
        .classmate, .coworker, .neighbour => .{ .closeness = quick, .tension = fixed.fromBps(20) },
        else => .{ .closeness = fixed.fromBps(22), .tension = slow },
    };
}

/// The floor an edge decays to. Family and an ex never reach zero, because
/// neither is forgotten, and that is what makes a reunion possible.
fn floorOf(kind: Kind) Fx {
    return if (kind.isPermanent()) fixed.fromBps(1200) else 0;
}

fn decayed(edge: Edge, today: u32) Edge {
    if (today <= edge.last_touch_day) return edge;
    const days = today - edge.last_touch_day;
    const rates = dailyDecay(edge.kind);
    var out = edge;
    const close_loss = fixed.mul(rates.closeness, fixed.fromInt(@intCast(@min(days, 40_000))));
    const tension_loss = fixed.mul(rates.tension, fixed.fromInt(@intCast(@min(days, 40_000))));
    out.closeness = @max(fixed.unit(edge.closeness - close_loss), floorOf(edge.kind));
    out.tension = fixed.unit(edge.tension - tension_loss);
    out.last_touch_day = today;
    return out;
}

/// What one interaction does to an edge. Every caller states its change in
/// these terms rather than writing fields directly, so there is one place to
/// read what an interaction can do.
pub const Touch = struct {
    closeness: Fx = 0,
    trust: Fx = 0,
    affection: Fx = 0,
    attraction: Fx = 0,
    tension: Fx = 0,
    obligation: Fx = 0,
};

pub const Graph = struct {
    gpa: std.mem.Allocator,
    capacity: u32,
    /// The worst case degree per person. Bounded so a lookup is bounded, and
    /// large enough that no ordinary life reaches it.
    max_degree: u16,

    edges: []Edge,
    head: []u32,
    degree: []u16,
    free_head: u32 = store_mod.no_slot,
    live: u32 = 0,
    evicted: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, person_capacity: u32, edge_capacity: u32, max_degree: u16) !Graph {
        var self: Graph = .{
            .gpa = gpa,
            .capacity = edge_capacity,
            .max_degree = max_degree,
            .edges = undefined,
            .head = undefined,
            .degree = undefined,
        };
        self.edges = try gpa.alloc(Edge, edge_capacity);
        errdefer gpa.free(self.edges);
        self.head = try gpa.alloc(u32, person_capacity);
        errdefer gpa.free(self.head);
        self.degree = try gpa.alloc(u16, person_capacity);
        errdefer gpa.free(self.degree);

        @memset(self.head, store_mod.no_slot);
        @memset(self.degree, 0);
        var i: u32 = 0;
        while (i < edge_capacity) : (i += 1) {
            self.edges[i] = .{ .next = if (i + 1 < edge_capacity) i + 1 else store_mod.no_slot };
        }
        self.free_head = 0;
        return self;
    }

    pub fn deinit(self: *Graph) void {
        self.gpa.free(self.degree);
        self.gpa.free(self.head);
        self.gpa.free(self.edges);
        self.* = undefined;
    }

    fn slotOf(self: *const Graph, st: *const Store, from: Id, to: Id) ?u32 {
        const fi = st.resolve(from) orelse return null;
        var cursor = self.head[fi];
        while (cursor != store_mod.no_slot) {
            if (self.edges[cursor].to == to) return cursor;
            cursor = self.edges[cursor].next;
        }
        return null;
    }

    /// Reads an edge with decay applied, without writing it back. A read is
    /// const, which is what lets the host query freely between ticks.
    pub fn get(self: *const Graph, st: *const Store, from: Id, to: Id, today: u32) ?Edge {
        const slot = self.slotOf(st, from, to) orelse return null;
        return decayed(self.edges[slot], today);
    }

    pub fn exists(self: *const Graph, st: *const Store, from: Id, to: Id) bool {
        return self.slotOf(st, from, to) != null;
    }

    pub fn degreeOf(self: *const Graph, st: *const Store, person: Id) u16 {
        const idx = st.resolve(person) orelse return 0;
        return self.degree[idx];
    }

    /// Evicts the weakest edge a person holds, so a long life never refuses a
    /// new acquaintance. Permanent kinds are never candidates.
    fn evictWeakest(self: *Graph, person_index: u32, today: u32) ?u32 {
        var worst: ?u32 = null;
        var worst_value: Fx = std.math.maxInt(Fx);
        var prev: u32 = store_mod.no_slot;
        var worst_prev: u32 = store_mod.no_slot;
        var cursor = self.head[person_index];
        while (cursor != store_mod.no_slot) {
            const edge = decayed(self.edges[cursor], today);
            if (!edge.kind.isPermanent()) {
                const value = edge.closeness + edge.obligation;
                if (value < worst_value) {
                    worst_value = value;
                    worst = cursor;
                    worst_prev = prev;
                }
            }
            prev = cursor;
            cursor = self.edges[cursor].next;
        }
        const slot = worst orelse return null;
        if (worst_prev == store_mod.no_slot) {
            self.head[person_index] = self.edges[slot].next;
        } else {
            self.edges[worst_prev].next = self.edges[slot].next;
        }
        self.degree[person_index] -= 1;
        self.live -= 1;
        self.evicted += 1;
        return slot;
    }

    fn take(self: *Graph, person_index: u32, today: u32) Error!u32 {
        if (self.degree[person_index] >= self.max_degree) {
            if (self.evictWeakest(person_index, today)) |reused| return reused;
            return Error.EdgesFull;
        }
        if (self.free_head == store_mod.no_slot) return Error.EdgesFull;
        const slot = self.free_head;
        self.free_head = self.edges[slot].next;
        return slot;
    }

    /// Creates or updates one direction. Romance is checked here, in the
    /// engine, against both the stage and the blood relation, and it fails
    /// closed rather than clamping to something permissible.
    pub fn touch(
        self: *Graph,
        st: *const Store,
        from: Id,
        to: Id,
        kind: Kind,
        change: Touch,
        now: u64,
    ) Error!void {
        return self.touchFrom(st, from, to, kind, change, .through_somebody, now);
    }

    /// The same, saying where they met. Only the first touch records it: where
    /// two people met does not change afterwards.
    pub fn touchFrom(
        self: *Graph,
        st: *const Store,
        from: Id,
        to: Id,
        kind: Kind,
        change: Touch,
        meeting: Meeting,
        now: u64,
    ) Error!void {
        if (from == to) return;
        const fi = st.resolve(from) orelse return;
        if (st.resolve(to) == null) return;
        const today: u32 = @intCast(calendar.dayOfMinute(now));

        const romantic = kind == .partner or kind == .spouse or change.attraction > 0;
        if (romantic and !self.romancePermitted(st, from, to, now)) return Error.RomanceRefused;

        if (self.slotOf(st, from, to)) |slot| {
            var edge = decayed(self.edges[slot], today);
            // A kind only ever moves to a stronger or more specific one here;
            // ending a relationship is its own operation.
            if (@intFromEnum(kind) > @intFromEnum(edge.kind) and kind != .rival) edge.kind = kind;
            apply(&edge, change);
            edge.last_touch_day = today;
            edge.next = self.edges[slot].next;
            self.edges[slot] = edge;
            return;
        }

        const slot = try self.take(fi, today);
        var edge: Edge = .{
            .from = from,
            .to = to,
            .kind = kind,
            .met_at = meeting,
            .last_touch_day = today,
        };
        apply(&edge, change);
        edge.next = self.head[fi];
        self.edges[slot] = edge;
        self.head[fi] = slot;
        self.degree[fi] += 1;
        self.live += 1;
    }

    fn apply(edge: *Edge, change: Touch) void {
        edge.closeness = fixed.unit(edge.closeness + change.closeness);
        edge.trust = fixed.unit(edge.trust + change.trust);
        edge.affection = fixed.unit(edge.affection + change.affection);
        edge.attraction = fixed.unit(edge.attraction + change.attraction);
        edge.tension = fixed.unit(edge.tension + change.tension);
        edge.obligation = fixed.unit(edge.obligation + change.obligation);
    }

    /// Both halves of the age rule plus the kinship rule, in one place.
    pub fn romancePermitted(self: *const Graph, st: *const Store, a: Id, b: Id, now: u64) bool {
        _ = self;
        const ia = st.resolve(a) orelse return false;
        const ib = st.resolve(b) orelse return false;
        if (!aging.romanceAllowed(st.stage[ia]) or !aging.romanceAllowed(st.stage[ib])) return false;
        if (aging.ageYears(st.born_minute[ia], now) < aging.romance_min_years) return false;
        if (aging.ageYears(st.born_minute[ib], now) < aging.romance_min_years) return false;
        if (family.romanceForbidden(st, a, b)) return false;
        return true;
    }

    /// Both directions at once, which is what most interactions actually do.
    pub fn touchBoth(
        self: *Graph,
        st: *const Store,
        a: Id,
        b: Id,
        kind: Kind,
        change: Touch,
        now: u64,
    ) Error!void {
        try self.touch(st, a, b, kind, change, now);
        try self.touch(st, b, a, kind, change, now);
    }

    pub fn touchBothFrom(
        self: *Graph,
        st: *const Store,
        a: Id,
        b: Id,
        kind: Kind,
        change: Touch,
        meeting: Meeting,
        now: u64,
    ) Error!void {
        try self.touchFrom(st, a, b, kind, change, meeting, now);
        try self.touchFrom(st, b, a, kind, change, meeting, now);
    }

    /// Ends a relationship without erasing it. An ex is a kind, not an absence,
    /// because the history is the point.
    pub fn end(self: *Graph, st: *const Store, a: Id, b: Id, now: u64) void {
        const today: u32 = @intCast(calendar.dayOfMinute(now));
        for ([_][2]Id{ .{ a, b }, .{ b, a } }) |pair| {
            if (self.slotOf(st, pair[0], pair[1])) |slot| {
                var edge = decayed(self.edges[slot], today);
                edge.kind = switch (edge.kind) {
                    .partner, .spouse => .ex,
                    .family => .family,
                    else => .acquaintance,
                };
                edge.attraction = 0;
                edge.last_touch_day = today;
                edge.next = self.edges[slot].next;
                self.edges[slot] = edge;
            }
        }
    }

    /// Writes an edge exactly as it was saved. Restoring is not an
    /// interaction: it must not re-run the romance and kinship rules, because
    /// those read a world state that is still being rebuilt around it.
    pub fn restore(
        self: *Graph,
        st: *const Store,
        from: Id,
        to: Id,
        kind: Kind,
        values: Touch,
        meeting: Meeting,
        last_touch_day: u32,
    ) Error!void {
        const fi = st.resolve(from) orelse return;
        if (st.resolve(to) == null) return;
        if (self.free_head == store_mod.no_slot) return Error.EdgesFull;
        const slot = self.free_head;
        self.free_head = self.edges[slot].next;

        var edge: Edge = .{ .from = from, .to = to, .kind = kind, .met_at = meeting, .last_touch_day = last_touch_day };
        edge.closeness = fixed.unit(values.closeness);
        edge.trust = fixed.unit(values.trust);
        edge.affection = fixed.unit(values.affection);
        edge.attraction = fixed.unit(values.attraction);
        edge.tension = fixed.unit(values.tension);
        edge.obligation = fixed.unit(values.obligation);
        // Appended at the tail rather than the head, so a saved order is the
        // order that comes back and a round trip digests identically.
        edge.next = store_mod.no_slot;
        self.edges[slot] = edge;
        if (self.head[fi] == store_mod.no_slot) {
            self.head[fi] = slot;
        } else {
            var cursor = self.head[fi];
            while (self.edges[cursor].next != store_mod.no_slot) cursor = self.edges[cursor].next;
            self.edges[cursor].next = slot;
        }
        self.degree[fi] += 1;
        self.live += 1;
    }

    pub const Iterator = struct {
        graph: *const Graph,
        cursor: u32,
        today: u32,

        pub fn next(it: *Iterator) ?Edge {
            if (it.cursor == store_mod.no_slot) return null;
            const slot = it.cursor;
            it.cursor = it.graph.edges[slot].next;
            return decayed(it.graph.edges[slot], it.today);
        }
    };

    pub fn iterate(self: *const Graph, st: *const Store, person: Id, today: u32) Iterator {
        const idx = st.resolve(person) orelse return .{ .graph = self, .cursor = store_mod.no_slot, .today = today };
        return .{ .graph = self, .cursor = self.head[idx], .today = today };
    }

    /// Who this person is closest to right now. One pass over their own edges.
    pub fn closest(self: *const Graph, st: *const Store, person: Id, today: u32) ?Edge {
        var best: ?Edge = null;
        var it = self.iterate(st, person, today);
        while (it.next()) |edge| {
            if (best == null or edge.closeness > best.?.closeness) best = edge;
        }
        return best;
    }

    /// How isolated a person is, in the unit interval, where one is nobody at
    /// all. Read by health, because isolation is what makes every hardship
    /// worse and the engine should be able to say so.
    pub fn isolation(self: *const Graph, st: *const Store, person: Id, today: u32) Fx {
        var total: i64 = 0;
        var it = self.iterate(st, person, today);
        while (it.next()) |edge| total += edge.closeness;
        const support = fixed.unit(@intCast(@min(total, fixed.one)));
        return fixed.one - support;
    }
};

const testing = std.testing;

fn adultPair(st: *Store, now: u64) ![2]Id {
    const born = now - 30 * 365 * calendar.minutes_per_day;
    const a = try st.spawn(born);
    const b = try st.spawn(born);
    st.stage[st.resolve(a).?] = .adulthood;
    st.stage[st.resolve(b).?] = .adulthood;
    return .{ a, b };
}

test "an edge is directional and decays lazily on read" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();

    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const pair = try adultPair(&st, now);
    const today: u32 = @intCast(calendar.dayOfMinute(now));

    try graph.touch(&st, pair[0], pair[1], .friend, .{ .closeness = fixed.fromBps(8000), .trust = fixed.fromBps(2000) }, now);
    try testing.expect(graph.get(&st, pair[0], pair[1], today) != null);
    try testing.expect(graph.get(&st, pair[1], pair[0], today) == null);

    const fresh = graph.get(&st, pair[0], pair[1], today).?;
    const later = graph.get(&st, pair[0], pair[1], today + 365).?;
    try testing.expect(later.closeness < fresh.closeness);
    // Reading does not write, so the stored edge is untouched.
    try testing.expectEqual(fresh.closeness, graph.get(&st, pair[0], pair[1], today).?.closeness);
}

test "family never decays to nothing" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const pair = try adultPair(&st, now);
    const today: u32 = @intCast(calendar.dayOfMinute(now));

    try graph.touch(&st, pair[0], pair[1], .family, .{ .closeness = fixed.fromBps(9000) }, now);
    const after_thirty_years = graph.get(&st, pair[0], pair[1], today + 365 * 30).?;
    try testing.expect(after_thirty_years.closeness > 0);
    try testing.expectEqual(Kind.family, after_thirty_years.kind);
}

test "a work friendship fades faster than a close one" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const a = try st.spawn(0);
    const b = try st.spawn(0);
    const c = try st.spawn(0);
    const today: u32 = @intCast(calendar.dayOfMinute(now));

    try graph.touch(&st, a, b, .coworker, .{ .closeness = fixed.fromBps(8000) }, now);
    try graph.touch(&st, a, c, .close_friend, .{ .closeness = fixed.fromBps(8000) }, now);
    const work = graph.get(&st, a, b, today + 200).?;
    const close = graph.get(&st, a, c, today + 200).?;
    try testing.expect(work.closeness < close.closeness);
}

test "romance is refused for a minor and for a relative" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });

    const adults = try adultPair(&st, now);
    const child = try st.spawn(now - 15 * 365 * calendar.minutes_per_day);
    st.stage[st.resolve(child).?] = .teenager;

    try testing.expectError(Error.RomanceRefused, graph.touch(&st, adults[0], child, .partner, .{}, now));
    try testing.expectError(Error.RomanceRefused, graph.touch(&st, child, adults[0], .partner, .{}, now));

    const sibling = try st.spawn(now - 28 * 365 * calendar.minutes_per_day);
    st.stage[st.resolve(sibling).?] = .adulthood;
    const mother = try st.spawn(0);
    st.mother[st.resolve(sibling).?] = mother;
    st.mother[st.resolve(adults[0]).?] = mother;
    st.father[st.resolve(sibling).?] = mother;
    st.father[st.resolve(adults[0]).?] = mother;
    try testing.expectError(Error.RomanceRefused, graph.touch(&st, adults[0], sibling, .partner, .{}, now));

    // Two unrelated adults are permitted.
    try graph.touch(&st, adults[0], adults[1], .partner, .{ .attraction = fixed.half }, now);
}

test "ending a relationship keeps the history" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const pair = try adultPair(&st, now);
    const today: u32 = @intCast(calendar.dayOfMinute(now));

    try graph.touchBoth(&st, pair[0], pair[1], .partner, .{ .closeness = fixed.fromBps(9000), .attraction = fixed.fromBps(9000) }, now);
    graph.end(&st, pair[0], pair[1], now);

    const edge = graph.get(&st, pair[0], pair[1], today).?;
    try testing.expectEqual(Kind.ex, edge.kind);
    try testing.expectEqual(@as(Fx, 0), edge.attraction);
    try testing.expect(edge.closeness > 0);
}

test "degree is bounded and the weakest edge is evicted rather than refused" {
    var st = try Store.init(testing.allocator, 64);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 64, 256, 4);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const person = try st.spawn(0);

    var i: u32 = 0;
    while (i < 20) : (i += 1) {
        const other = try st.spawn(0);
        try graph.touch(&st, person, other, .acquaintance, .{ .closeness = fixed.fromBps(@intCast(100 + i * 100)) }, now);
        try testing.expect(graph.degreeOf(&st, person) <= 4);
    }
    try testing.expect(graph.evicted > 0);
}

test "a permanent edge survives pressure on the degree bound" {
    var st = try Store.init(testing.allocator, 64);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 64, 256, 2);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const today: u32 = @intCast(calendar.dayOfMinute(now));
    const person = try st.spawn(0);
    const brother = try st.spawn(0);

    try graph.touch(&st, person, brother, .family, .{ .closeness = fixed.fromBps(500) }, now);
    var i: u32 = 0;
    while (i < 12) : (i += 1) {
        const other = try st.spawn(0);
        try graph.touch(&st, person, other, .acquaintance, .{ .closeness = fixed.fromBps(9000) }, now);
    }
    try testing.expect(graph.get(&st, person, brother, today) != null);
}

test "where two people met is carried for the life of the edge" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 16, 64, 128);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const today: u32 = @intCast(calendar.dayOfMinute(now));
    const pair = try adultPair(&st, now);

    try graph.touchFrom(&st, pair[0], pair[1], .friend, .{ .closeness = fixed.fromBps(4000) }, .a_treatment_programme, now);
    const edge = graph.get(&st, pair[0], pair[1], today).?;
    try testing.expectEqual(Meeting.a_treatment_programme, edge.met_at);
    try testing.expect(edge.met_at.metInHardship());

    // A later touch does not rewrite where they met.
    try graph.touchFrom(&st, pair[0], pair[1], .close_friend, .{ .closeness = fixed.fromBps(2000) }, .work, now);
    try testing.expectEqual(Meeting.a_treatment_programme, graph.get(&st, pair[0], pair[1], today).?.met_at);
}

test "every meeting place is named and the hard ones bind" {
    inline for (0..Meeting.count) |i| {
        const meeting: Meeting = @enumFromInt(i);
        try testing.expect(meeting.label().len > 0);
    }
    try testing.expect(Meeting.a_shelter.metInHardship());
    try testing.expect(Meeting.inside.metInHardship());
    try testing.expect(!Meeting.a_bar_or_a_party.metInHardship());
    try testing.expect(Meeting.a_support_group.bindsBps() > Meeting.an_app.bindsBps());
}

test "isolation reads one when nobody is there and falls as people arrive" {
    var st = try Store.init(testing.allocator, 32);
    defer st.deinit();
    var graph = try Graph.init(testing.allocator, 32, 128, 64);
    defer graph.deinit();
    const now = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 });
    const today: u32 = @intCast(calendar.dayOfMinute(now));
    const person = try st.spawn(0);

    try testing.expectEqual(fixed.one, graph.isolation(&st, person, today));
    const friend = try st.spawn(0);
    try graph.touch(&st, person, friend, .friend, .{ .closeness = fixed.fromBps(6000) }, now);
    try testing.expect(graph.isolation(&st, person, today) < fixed.one);
    try testing.expect(graph.closest(&st, person, today) != null);
}
