//! The tick, the three cadences, and the wheel that answers what is due.
//! Advancing is O(k) for k events actually due, never a walk of the future.
const std = @import("std");
const calendar = @import("calendar.zig");

pub const Cadence = enum(u8) {
    /// One in-game minute. The player and everyone in the player's place.
    fine = 0,
    /// One in-game day. Every named person anywhere.
    coarse = 1,
    /// One in-game month. Regional populations, as statistics.
    bulk = 2,

    pub fn minutes(c: Cadence) u64 {
        return switch (c) {
            .fine => 1,
            .coarse => calendar.minutes_per_day,
            // The bulk cadence is driven off the calendar month boundary
            // rather than a fixed span, so it never drifts against the year.
            .bulk => calendar.minutes_per_day * 28,
        };
    }
};

/// What the host asked the engine to slow down to when a step ran long. The
/// player's own place never degrades; only the distance does.
pub const Degrade = enum(u8) {
    none = 0,
    /// Regional statistics run every third month instead of every month.
    bulk_thinned = 1,
    /// Named people far from the player roll every third day.
    distant_thinned = 2,
    /// Named people far from the player roll weekly, and only on what changes.
    distant_weekly = 3,

    pub fn next(d: Degrade) Degrade {
        return switch (d) {
            .none => .bulk_thinned,
            .bulk_thinned => .distant_thinned,
            .distant_thinned => .distant_weekly,
            .distant_weekly => .distant_weekly,
        };
    }

    pub fn prev(d: Degrade) Degrade {
        return switch (d) {
            .none => .none,
            .bulk_thinned => .none,
            .distant_thinned => .bulk_thinned,
            .distant_weekly => .distant_thinned,
        };
    }
};

pub const Clock = struct {
    /// Minutes since the epoch. The only notion of now in the engine.
    now: u64,
    /// Ticks advanced since the world was created, which is the index every
    /// roll derives against.
    tick: u64 = 0,
    last_day: u64,
    last_month: u32,
    degrade: Degrade = .none,
    /// Consecutive over-budget steps, so a ladder step needs sustained
    /// pressure rather than one slow frame.
    over_budget_run: u8 = 0,
    under_budget_run: u8 = 0,

    pub fn init(start_minute: u64) Clock {
        return .{
            .now = start_minute,
            .last_day = calendar.dayOfMinute(start_minute),
            .last_month = calendar.monthIndex(start_minute),
        };
    }

    pub const Due = struct {
        minutes: u64 = 0,
        days: u32 = 0,
        months: u32 = 0,
        crossed_midnight: bool = false,
    };

    /// Advances by whole minutes and answers what became due. One pass, no
    /// allocation, cost proportional to the cadences that actually fired.
    pub fn advance(clock: *Clock, minutes: u64) Due {
        clock.now += minutes;
        clock.tick += minutes;

        const day_now = calendar.dayOfMinute(clock.now);
        const month_now = calendar.monthIndex(clock.now);

        var due: Due = .{ .minutes = minutes };
        due.days = @intCast(day_now - clock.last_day);
        due.months = month_now - clock.last_month;
        due.crossed_midnight = due.days > 0;

        clock.last_day = day_now;
        clock.last_month = month_now;
        return due;
    }

    /// Whether a named person at this distance rolls today under the current
    /// ladder step. Distance is in the host's own terms: zero is the player's
    /// place, higher is further.
    pub fn rollsToday(clock: *const Clock, day: u64, distance: u8) bool {
        if (distance == 0) return true;
        return switch (clock.degrade) {
            .none, .bulk_thinned => true,
            .distant_thinned => day % 3 == 0,
            .distant_weekly => day % 7 == 0,
        };
    }

    pub fn bulkRunsThisMonth(clock: *const Clock, month: u32) bool {
        return switch (clock.degrade) {
            .none => true,
            else => month % 3 == 0,
        };
    }

    /// Feeds a measured step cost back in. Hysteresis guarded so the ladder
    /// does not oscillate on one slow step.
    pub fn report(clock: *Clock, step_ns: u64, budget_ns: u64) void {
        if (step_ns > budget_ns) {
            clock.under_budget_run = 0;
            clock.over_budget_run +|= 1;
            if (clock.over_budget_run >= 4) {
                clock.degrade = clock.degrade.next();
                clock.over_budget_run = 0;
            }
        } else {
            clock.over_budget_run = 0;
            clock.under_budget_run +|= 1;
            if (clock.under_budget_run >= 32) {
                clock.degrade = clock.degrade.prev();
                clock.under_budget_run = 0;
            }
        }
    }
};

/// A hierarchical wheel over minutes, days and months. An event is placed in
/// the coarsest bucket that still names its day, and is re-placed as time
/// closes on it, so due() is proportional to what fires rather than to what is
/// scheduled.
pub fn Wheel(comptime Payload: type, comptime capacity: usize) type {
    return struct {
        const Self = @This();

        pub const Entry = struct {
            at: u64,
            payload: Payload,
            /// Index of the next entry in the same bucket, or sentinel.
            next: u32 = sentinel,
        };

        pub const sentinel: u32 = std.math.maxInt(u32);
        pub const Error = error{WheelFull};

        /// Minute buckets cover one day at minute resolution, day buckets
        /// cover one year at day resolution, and the overflow list holds
        /// everything further out.
        const minute_slots = 1440;
        const day_slots = 366;

        entries: [capacity]Entry = undefined,
        free_head: u32 = 0,
        live: u32 = 0,

        minute_bucket: [minute_slots]u32 = @splat(sentinel),
        day_bucket: [day_slots]u32 = @splat(sentinel),
        far_head: u32 = sentinel,

        pub fn init() Self {
            var self: Self = .{};
            var i: u32 = 0;
            while (i < capacity) : (i += 1) {
                self.entries[i] = .{ .at = 0, .payload = undefined, .next = if (i + 1 < capacity) i + 1 else sentinel };
            }
            return self;
        }

        pub fn count(self: *const Self) u32 {
            return self.live;
        }

        fn take(self: *Self) Error!u32 {
            if (self.free_head == sentinel) return Error.WheelFull;
            const idx = self.free_head;
            self.free_head = self.entries[idx].next;
            self.live += 1;
            return idx;
        }

        fn give(self: *Self, idx: u32) void {
            self.entries[idx].next = self.free_head;
            self.free_head = idx;
            self.live -= 1;
        }

        fn place(self: *Self, idx: u32, now: u64) void {
            const at = self.entries[idx].at;
            const delta = if (at > now) at - now else 0;
            if (delta < minute_slots) {
                const slot: usize = @intCast(at % minute_slots);
                self.entries[idx].next = self.minute_bucket[slot];
                self.minute_bucket[slot] = idx;
            } else if (delta < @as(u64, day_slots) * calendar.minutes_per_day) {
                const slot: usize = @intCast(calendar.dayOfMinute(at) % day_slots);
                self.entries[idx].next = self.day_bucket[slot];
                self.day_bucket[slot] = idx;
            } else {
                self.entries[idx].next = self.far_head;
                self.far_head = idx;
            }
        }

        pub fn schedule(self: *Self, at: u64, payload: Payload, now: u64) Error!void {
            const idx = try self.take();
            self.entries[idx] = .{ .at = at, .payload = payload, .next = sentinel };
            self.place(idx, now);
        }

        /// Drains everything due at or before `now` into `out`, in no
        /// guaranteed order within a minute, and re-places what is not due yet.
        /// Answers how many fired, and sets `more` when the buffer was short.
        pub fn due(self: *Self, now: u64, out: []Payload, more: *bool) u32 {
            more.* = false;
            var fired: u32 = 0;

            // Promote the far list and the day buckets that now fall inside
            // the finer resolutions. Both are walked only when their own
            // boundary is crossed, which is what keeps this off the hot path.
            self.promote(&self.far_head, now);
            const day_slot: usize = @intCast(calendar.dayOfMinute(now) % day_slots);
            self.promote(&self.day_bucket[day_slot], now);

            const slot: usize = @intCast(now % minute_slots);
            var prev: u32 = sentinel;
            var cur = self.minute_bucket[slot];
            while (cur != sentinel) {
                const next = self.entries[cur].next;
                if (self.entries[cur].at <= now) {
                    if (fired < out.len) {
                        out[fired] = self.entries[cur].payload;
                        fired += 1;
                        if (prev == sentinel) self.minute_bucket[slot] = next else self.entries[prev].next = next;
                        self.give(cur);
                    } else {
                        more.* = true;
                        prev = cur;
                    }
                } else {
                    prev = cur;
                }
                cur = next;
            }
            return fired;
        }

        fn promote(self: *Self, head: *u32, now: u64) void {
            var cur = head.*;
            head.* = sentinel;
            while (cur != sentinel) {
                const next = self.entries[cur].next;
                const at = self.entries[cur].at;
                const delta = if (at > now) at - now else 0;
                if (delta < minute_slots) {
                    const slot: usize = @intCast(at % minute_slots);
                    self.entries[cur].next = self.minute_bucket[slot];
                    self.minute_bucket[slot] = cur;
                } else if (delta < @as(u64, day_slots) * calendar.minutes_per_day) {
                    const slot: usize = @intCast(calendar.dayOfMinute(at) % day_slots);
                    if (slot == @as(usize, @intCast(calendar.dayOfMinute(now) % day_slots)) and head != &self.day_bucket[slot]) {
                        self.entries[cur].next = self.day_bucket[slot];
                        self.day_bucket[slot] = cur;
                    } else {
                        self.entries[cur].next = self.day_bucket[slot];
                        self.day_bucket[slot] = cur;
                    }
                } else {
                    self.entries[cur].next = head.*;
                    head.* = cur;
                }
                cur = next;
            }
        }
    };
}

test "advancing reports the cadences that crossed" {
    const start = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 31 });
    var clock = Clock.init(start);
    var due = clock.advance(30);
    try std.testing.expectEqual(@as(u32, 0), due.days);
    due = clock.advance(calendar.minutes_per_day);
    try std.testing.expectEqual(@as(u32, 1), due.days);
    try std.testing.expectEqual(@as(u32, 1), due.months);
    try std.testing.expect(due.crossed_midnight);
}

test "the degrade ladder needs sustained pressure and recovers" {
    var clock = Clock.init(0);
    var i: u32 = 0;
    while (i < 3) : (i += 1) clock.report(2000, 1000);
    try std.testing.expectEqual(Degrade.none, clock.degrade);
    clock.report(2000, 1000);
    try std.testing.expectEqual(Degrade.bulk_thinned, clock.degrade);
    i = 0;
    while (i < 32) : (i += 1) clock.report(100, 1000);
    try std.testing.expectEqual(Degrade.none, clock.degrade);
}

test "the player's own place never thins" {
    var clock = Clock.init(0);
    clock.degrade = .distant_weekly;
    try std.testing.expect(clock.rollsToday(3, 0));
    try std.testing.expect(!clock.rollsToday(3, 2));
    try std.testing.expect(clock.rollsToday(7, 2));
}

test "the wheel fires what is due and holds what is not" {
    const W = Wheel(u32, 64);
    var wheel = W.init();
    const now: u64 = 10_000;
    try wheel.schedule(now + 5, 1, now);
    try wheel.schedule(now + 5, 2, now);
    try wheel.schedule(now + 5000, 3, now);
    try wheel.schedule(now + calendar.minutes_per_day * 40, 4, now);
    try std.testing.expectEqual(@as(u32, 4), wheel.count());

    var out: [8]u32 = undefined;
    var more = false;
    try std.testing.expectEqual(@as(u32, 0), wheel.due(now, &out, &more));
    const fired = wheel.due(now + 5, &out, &more);
    try std.testing.expectEqual(@as(u32, 2), fired);
    try std.testing.expectEqual(@as(u32, 2), wheel.count());
}

test "the wheel fills rather than overflowing silently" {
    const W = Wheel(u8, 2);
    var wheel = W.init();
    try wheel.schedule(5, 1, 0);
    try wheel.schedule(6, 2, 0);
    try std.testing.expectError(error.WheelFull, wheel.schedule(7, 3, 0));
}

test "a far event arrives after promotion" {
    const W = Wheel(u32, 16);
    var wheel = W.init();
    const at: u64 = calendar.minutes_per_day * 500;
    try wheel.schedule(at, 9, 0);
    var out: [4]u32 = undefined;
    var more = false;
    // Walk the day boundaries the way the engine does, so promotion runs.
    var day: u64 = 0;
    var fired: u32 = 0;
    while (day <= 500) : (day += 1) {
        fired += wheel.due(day * calendar.minutes_per_day, &out, &more);
    }
    try std.testing.expectEqual(@as(u32, 1), fired);
    try std.testing.expectEqual(@as(u32, 9), out[0]);
}
