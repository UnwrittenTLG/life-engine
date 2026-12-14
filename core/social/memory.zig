//! Episodic memory. Every named person keeps a bounded log of what happened to
//! them, and the oldest low-salience entries retire rather than the newest
//! being refused. This is the mechanism behind a sibling who still brings up
//! the thing from forty years ago.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;

pub const Error = error{EpisodesFull};

/// What happened. Deliberately about the shape of the event rather than its
/// subject matter, so one kind serves many systems.
pub const Kind = enum(u8) {
    met = 0,
    kindness,
    slight,
    betrayal,
    shared_joy,
    shared_loss,
    conflict,
    reconciliation,
    help_given,
    help_received,
    promise_kept,
    promise_broken,
    milestone,
    achievement,
    humiliation,
    loss,
    separation,
    reunion,
    first_time,
    routine,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .met => "met",
            .kindness => "kindness",
            .slight => "a slight",
            .betrayal => "a betrayal",
            .shared_joy => "shared joy",
            .shared_loss => "shared loss",
            .conflict => "conflict",
            .reconciliation => "reconciliation",
            .help_given => "help given",
            .help_received => "help received",
            .promise_kept => "a promise kept",
            .promise_broken => "a promise broken",
            .milestone => "a milestone",
            .achievement => "an achievement",
            .humiliation => "humiliation",
            .loss => "a loss",
            .separation => "a separation",
            .reunion => "a reunion",
            .first_time => "a first time",
            .routine => "an ordinary day",
        };
    }

    /// How memorable this kind is before anything else is considered. A
    /// thousand ordinary shifts compress to one entry; a betrayal does not.
    pub fn baseSalience(k: Kind) Fx {
        return switch (k) {
            .routine => fixed.fromBps(400),
            .met, .kindness, .slight, .help_given, .help_received => fixed.fromBps(3000),
            .conflict, .promise_kept, .promise_broken => fixed.fromBps(4500),
            .shared_joy, .shared_loss, .reconciliation, .achievement => fixed.fromBps(6000),
            .milestone, .first_time, .reunion, .separation => fixed.fromBps(7000),
            .betrayal, .humiliation, .loss => fixed.fromBps(8500),
        };
    }
};

pub const Episode = struct {
    /// The tick it happened on, which is what orders a life.
    tick: u64 = 0,
    minute: u64 = 0,
    /// Whoever else was involved, or nobody for something that happened to
    /// this person alone.
    subject: Id = store_mod.nobody,
    place: u32 = 0,
    kind: Kind = .routine,
    /// How good or bad it was, in the unit interval, where half is neutral.
    valence: Fx = fixed.half,
    salience: Fx = 0,
    /// The host's own identifier for what exactly happened, so the engine
    /// never needs to hold a string.
    detail: u32 = 0,
    /// How many times this has recurred, which is how routine compresses.
    recurrences: u16 = 1,
    next: u32 = store_mod.no_slot,
};

/// What a conversation asks for: what we share, what is unresolved, what
/// happened to you recently.
pub const Query = struct {
    subject: ?Id = null,
    kind: ?Kind = null,
    since_tick: ?u64 = null,
    min_salience: Fx = 0,
};

pub const Log = struct {
    gpa: std.mem.Allocator,
    capacity: u32,
    /// The bound on one person's memory. Reached in a long life, which is the
    /// point: what retires is what did not matter.
    per_person: u16,

    episodes: []Episode,
    head: []u32,
    count: []u16,
    free_head: u32 = store_mod.no_slot,
    live: u32 = 0,
    retired: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, person_capacity: u32, episode_capacity: u32, per_person: u16) !Log {
        var self: Log = .{
            .gpa = gpa,
            .capacity = episode_capacity,
            .per_person = per_person,
            .episodes = undefined,
            .head = undefined,
            .count = undefined,
        };
        self.episodes = try gpa.alloc(Episode, episode_capacity);
        errdefer gpa.free(self.episodes);
        self.head = try gpa.alloc(u32, person_capacity);
        errdefer gpa.free(self.head);
        self.count = try gpa.alloc(u16, person_capacity);
        errdefer gpa.free(self.count);

        @memset(self.head, store_mod.no_slot);
        @memset(self.count, 0);
        var i: u32 = 0;
        while (i < episode_capacity) : (i += 1) {
            self.episodes[i] = .{ .next = if (i + 1 < episode_capacity) i + 1 else store_mod.no_slot };
        }
        self.free_head = 0;
        return self;
    }

    pub fn deinit(self: *Log) void {
        self.gpa.free(self.count);
        self.gpa.free(self.head);
        self.gpa.free(self.episodes);
        self.* = undefined;
    }

    /// Salience decays with time but never to zero for a strong memory, which
    /// is why a childhood humiliation is still available at sixty.
    fn currentSalience(episode: Episode, now_tick: u64) Fx {
        if (now_tick <= episode.tick) return episode.salience;
        const elapsed_days = (now_tick - episode.tick) / calendar.minutes_per_day;
        // Halves roughly every twenty years, with a floor at a fifth of the
        // original, so what mattered keeps mattering.
        const decades = @min(elapsed_days / 3652, 8);
        var value = episode.salience;
        var i: u64 = 0;
        while (i < decades) : (i += 1) value = fixed.mul(value, fixed.fromBps(7000));
        return @max(value, fixed.mul(episode.salience, fixed.fromBps(2000)));
    }

    fn retireWeakest(self: *Log, person_index: u32, now_tick: u64) ?u32 {
        var worst: ?u32 = null;
        var worst_prev: u32 = store_mod.no_slot;
        var worst_value: Fx = std.math.maxInt(Fx);
        var prev: u32 = store_mod.no_slot;
        var cursor = self.head[person_index];
        while (cursor != store_mod.no_slot) {
            const value = currentSalience(self.episodes[cursor], now_tick);
            if (value < worst_value) {
                worst_value = value;
                worst = cursor;
                worst_prev = prev;
            }
            prev = cursor;
            cursor = self.episodes[cursor].next;
        }
        const slot = worst orelse return null;
        if (worst_prev == store_mod.no_slot) {
            self.head[person_index] = self.episodes[slot].next;
        } else {
            self.episodes[worst_prev].next = self.episodes[slot].next;
        }
        self.count[person_index] -= 1;
        self.live -= 1;
        self.retired += 1;
        return slot;
    }

    /// Records an episode. An identical routine event on the same subject
    /// compresses into the existing entry rather than taking a slot, which is
    /// what keeps a decade of shifts from filling a memory.
    pub fn remember(
        self: *Log,
        st: *const Store,
        person: Id,
        episode: Episode,
        seed: u64,
    ) Error!void {
        const idx = st.resolve(person) orelse return;
        var entry = episode;

        if (entry.salience == 0) {
            const h = rng.derive(seed, person, entry.tick, .memory_salience);
            const base = entry.kind.baseSalience();
            // How far the event sat from neutral raises what it leaves behind.
            const intensity = @abs(entry.valence - fixed.half) * 2;
            const shaped = base + fixed.mul(@as(Fx, @intCast(@min(intensity, fixed.one))), fixed.fromBps(3000));
            entry.salience = fixed.unit(shaped + rng.nudge(h, fixed.fromBps(800)));
        }

        if (entry.kind == .routine) {
            var cursor = self.head[idx];
            while (cursor != store_mod.no_slot) {
                const existing = &self.episodes[cursor];
                if (existing.kind == .routine and existing.subject == entry.subject and existing.detail == entry.detail) {
                    existing.recurrences +|= 1;
                    existing.minute = entry.minute;
                    existing.tick = entry.tick;
                    return;
                }
                cursor = existing.next;
            }
        }

        var slot: u32 = store_mod.no_slot;
        if (self.count[idx] >= self.per_person) {
            slot = self.retireWeakest(idx, entry.tick) orelse return Error.EpisodesFull;
        } else if (self.free_head != store_mod.no_slot) {
            slot = self.free_head;
            self.free_head = self.episodes[slot].next;
        } else {
            return Error.EpisodesFull;
        }

        entry.next = self.head[idx];
        self.episodes[slot] = entry;
        self.head[idx] = slot;
        self.count[idx] += 1;
        self.live += 1;
    }

    /// Writes an episode back exactly as it was saved, at the tail, so a
    /// restored memory holds the order it was written in. Restoring is not
    /// remembering: it re-derives no salience and compresses nothing.
    pub fn restore(self: *Log, st: *const Store, person: Id, episode: Episode) Error!void {
        const idx = st.resolve(person) orelse return;
        if (self.count[idx] >= self.per_person) return Error.EpisodesFull;
        if (self.free_head == store_mod.no_slot) return Error.EpisodesFull;
        const slot = self.free_head;
        self.free_head = self.episodes[slot].next;

        var entry = episode;
        entry.next = store_mod.no_slot;
        self.episodes[slot] = entry;
        if (self.head[idx] == store_mod.no_slot) {
            self.head[idx] = slot;
        } else {
            var cursor = self.head[idx];
            while (self.episodes[cursor].next != store_mod.no_slot) cursor = self.episodes[cursor].next;
            self.episodes[cursor].next = slot;
        }
        self.count[idx] += 1;
        self.live += 1;
    }

    pub const Iterator = struct {
        log: *const Log,
        cursor: u32,
        query: Query,
        now_tick: u64,

        pub fn next(it: *Iterator) ?Episode {
            while (it.cursor != store_mod.no_slot) {
                const slot = it.cursor;
                it.cursor = it.log.episodes[slot].next;
                const episode = it.log.episodes[slot];
                if (it.query.subject) |s| {
                    if (episode.subject != s) continue;
                }
                if (it.query.kind) |k| {
                    if (episode.kind != k) continue;
                }
                if (it.query.since_tick) |t| {
                    if (episode.tick < t) continue;
                }
                if (currentSalience(episode, it.now_tick) < it.query.min_salience) continue;
                return episode;
            }
            return null;
        }
    };

    pub fn recall(self: *const Log, st: *const Store, person: Id, query: Query, now_tick: u64) Iterator {
        const idx = st.resolve(person) orelse return .{ .log = self, .cursor = store_mod.no_slot, .query = query, .now_tick = now_tick };
        return .{ .log = self, .cursor = self.head[idx], .query = query, .now_tick = now_tick };
    }

    /// The single most salient thing this person holds about someone, which is
    /// what a conversation opens with.
    pub fn strongest(self: *const Log, st: *const Store, person: Id, query: Query, now_tick: u64) ?Episode {
        var best: ?Episode = null;
        var best_value: Fx = -1;
        var it = self.recall(st, person, query, now_tick);
        while (it.next()) |episode| {
            const value = currentSalience(episode, now_tick);
            if (value > best_value) {
                best_value = value;
                best = episode;
            }
        }
        return best;
    }

    pub fn countOf(self: *const Log, st: *const Store, person: Id) u16 {
        const idx = st.resolve(person) orelse return 0;
        return self.count[idx];
    }

    /// How a person feels about someone, assembled from what they remember
    /// rather than from a single affinity number.
    pub fn sentiment(self: *const Log, st: *const Store, person: Id, about: Id, now_tick: u64) Fx {
        var weighted: i64 = 0;
        var weight: i64 = 0;
        var it = self.recall(st, person, .{ .subject = about }, now_tick);
        while (it.next()) |episode| {
            const value = currentSalience(episode, now_tick);
            weighted += @as(i64, episode.valence) * @as(i64, value);
            weight += value;
        }
        if (weight == 0) return fixed.half;
        return fixed.unit(@intCast(@divTrunc(weighted, weight)));
    }
};

const testing = std.testing;

test "an episode is remembered and recalled by subject" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 8, 64, 32);
    defer log.deinit();

    const person = try st.spawn(0);
    const brother = try st.spawn(0);
    const stranger = try st.spawn(0);

    try log.remember(&st, person, .{ .tick = 100, .subject = brother, .kind = .slight, .valence = fixed.fromBps(2000), .detail = 7 }, 1);
    try log.remember(&st, person, .{ .tick = 200, .subject = stranger, .kind = .met }, 1);

    var it = log.recall(&st, person, .{ .subject = brother }, 300);
    const found = it.next().?;
    try testing.expectEqual(Kind.slight, found.kind);
    try testing.expectEqual(@as(u32, 7), found.detail);
    try testing.expect(it.next() == null);
}

test "the food episode survives forty years and still reads as a grievance" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 8, 256, 32);
    defer log.deinit();

    const child = try st.spawn(0);
    const sibling = try st.spawn(0);

    const at_nine: u64 = 9 * 365 * calendar.minutes_per_day;
    try log.remember(&st, child, .{
        .tick = at_nine,
        .minute = at_nine,
        .subject = sibling,
        .kind = .slight,
        .valence = fixed.fromBps(2500),
        .detail = 1,
    }, 42);

    // Forty years of ordinary life on top of it.
    var year: u64 = 10;
    while (year < 50) : (year += 1) {
        const tick = year * 365 * calendar.minutes_per_day;
        try log.remember(&st, child, .{ .tick = tick, .minute = tick, .kind = .routine, .detail = @intCast(year) }, 42);
    }

    const at_fifty: u64 = 50 * 365 * calendar.minutes_per_day;
    const recalled = log.strongest(&st, child, .{ .subject = sibling }, at_fifty);
    try testing.expect(recalled != null);
    try testing.expectEqual(Kind.slight, recalled.?.kind);
    try testing.expect(log.sentiment(&st, child, sibling, at_fifty) < fixed.half);
}

test "routine compresses rather than filling the log" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 8, 64, 32);
    defer log.deinit();
    const person = try st.spawn(0);

    var shift: u64 = 0;
    while (shift < 500) : (shift += 1) {
        try log.remember(&st, person, .{ .tick = shift * 1440, .kind = .routine, .detail = 99 }, 7);
    }
    try testing.expectEqual(@as(u16, 1), log.countOf(&st, person));
    var it = log.recall(&st, person, .{}, 500 * 1440);
    try testing.expectEqual(@as(u16, 500), it.next().?.recurrences);
}

test "a full memory retires what mattered least, never the newest" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 8, 64, 4);
    defer log.deinit();
    const person = try st.spawn(0);
    const subject = try st.spawn(0);

    try log.remember(&st, person, .{ .tick = 1, .subject = subject, .kind = .betrayal, .valence = 0, .detail = 1 }, 3);
    var i: u32 = 0;
    while (i < 20) : (i += 1) {
        try log.remember(&st, person, .{ .tick = 10 + i, .subject = subject, .kind = .kindness, .detail = 100 + i }, 3);
    }
    try testing.expectEqual(@as(u16, 4), log.countOf(&st, person));
    try testing.expect(log.retired > 0);

    // The betrayal is the strongest thing in the log and is still there.
    const strongest_memory = log.strongest(&st, person, .{}, 1000).?;
    try testing.expectEqual(Kind.betrayal, strongest_memory.kind);

    // The newest entry was never refused.
    var it = log.recall(&st, person, .{ .kind = .kindness }, 1000);
    var newest: u64 = 0;
    while (it.next()) |e| newest = @max(newest, e.tick);
    try testing.expectEqual(@as(u64, 29), newest);
}

test "salience decays with time but keeps a floor" {
    const episode: Episode = .{ .tick = 0, .kind = .betrayal, .salience = fixed.one };
    const fresh = Log.currentSalience(episode, 0);
    const twenty_years = Log.currentSalience(episode, 20 * 365 * calendar.minutes_per_day);
    const ninety_years = Log.currentSalience(episode, 90 * 365 * calendar.minutes_per_day);
    try testing.expect(twenty_years < fresh);
    try testing.expect(ninety_years > fixed.fromBps(1500));
    try testing.expect(ninety_years <= twenty_years);
}

test "sentiment is neutral about a stranger and reflects what is remembered" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 8, 64, 32);
    defer log.deinit();
    const person = try st.spawn(0);
    const good = try st.spawn(0);
    const bad = try st.spawn(0);
    const unknown = try st.spawn(0);

    try log.remember(&st, person, .{ .tick = 1, .subject = good, .kind = .kindness, .valence = fixed.fromBps(9000) }, 1);
    try log.remember(&st, person, .{ .tick = 2, .subject = bad, .kind = .betrayal, .valence = fixed.fromBps(500) }, 1);

    try testing.expectEqual(fixed.half, log.sentiment(&st, person, unknown, 10));
    try testing.expect(log.sentiment(&st, person, good, 10) > fixed.half);
    try testing.expect(log.sentiment(&st, person, bad, 10) < fixed.half);
}

test "remembering is deterministic from the seed" {
    var a_salience: Fx = 0;
    var b_salience: Fx = 0;
    for ([_]*Fx{ &a_salience, &b_salience }) |slot| {
        var st = try Store.init(testing.allocator, 4);
        defer st.deinit();
        var log = try Log.init(testing.allocator, 4, 16, 8);
        defer log.deinit();
        const person = try st.spawn(0);
        try log.remember(&st, person, .{ .tick = 55, .kind = .conflict, .valence = fixed.fromBps(1500) }, 8080);
        var it = log.recall(&st, person, .{}, 55);
        slot.* = it.next().?.salience;
    }
    try testing.expectEqual(a_salience, b_salience);
}
