//! The record of a life. Append only, indexed by stage, and the one place the
//! Life Map, the end of life record and the film all read from.
//!
//! A decision entry carries the options that were available at the time, not
//! only the one taken. That field costs a few bytes and is what makes the
//! What If list a list of what was actually on the table rather than a guess
//! made afterwards.
const std = @import("std");
const fixed = @import("../fixed.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Stage = store_mod.Stage;
const Id = store_mod.Id;

pub const Error = error{TimelineFull};

pub const Kind = enum(u8) {
    born = 0,
    stage_change,
    milestone,
    enrolled,
    graduated,
    left_education,
    hired,
    promoted,
    left_job,
    dismissed,
    laid_off,
    moved,
    housing_change,
    relationship_start,
    relationship_end,
    married,
    separated,
    child_born,
    death_of_other,
    diagnosed,
    recovered,
    purchase,
    debt_taken,
    debt_cleared,
    legal_event,
    achievement,
    hardship_entered,
    hardship_left,
    decision,
    died,
    status_granted,
    status_lost,
    status_hearing,
    left_the_country,
    naturalised,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .born => "born",
            .stage_change => "a new stage",
            .milestone => "a milestone",
            .enrolled => "enrolled",
            .graduated => "graduated",
            .left_education => "left education",
            .hired => "hired",
            .promoted => "promoted",
            .left_job => "left a job",
            .dismissed => "dismissed",
            .laid_off => "laid off",
            .moved => "moved",
            .housing_change => "housing changed",
            .relationship_start => "a relationship began",
            .relationship_end => "a relationship ended",
            .married => "married",
            .separated => "separated",
            .child_born => "a child was born",
            .death_of_other => "a death",
            .diagnosed => "diagnosed",
            .recovered => "recovered",
            .purchase => "a purchase",
            .debt_taken => "took on debt",
            .debt_cleared => "cleared a debt",
            .legal_event => "a legal matter",
            .achievement => "an achievement",
            .hardship_entered => "a hardship began",
            .hardship_left => "a hardship ended",
            .decision => "a decision",
            .died => "died",
            .status_granted => "a status granted",
            .status_lost => "a status lost",
            .status_hearing => "a hearing",
            .left_the_country => "left the country",
            .naturalised => "became a citizen",
        };
    }

    /// Whether this is the kind of moment the end of life film opens a chapter
    /// on. The film reads this rather than guessing from the text.
    pub fn isChapterWorthy(k: Kind) bool {
        return switch (k) {
            .born, .graduated, .married, .child_born, .moved, .hired, .died, .achievement, .hardship_left => true,
            else => false,
        };
    }
};

/// What a person could have done at a decision point. Eight is enough for any
/// decision a player is actually offered, and it keeps the record fixed size.
pub const max_options: usize = 8;

pub const Record = struct {
    tick: u64 = 0,
    minute: u64 = 0,
    person: Id = store_mod.nobody,
    /// Whoever else the moment was about.
    other: Id = store_mod.nobody,
    kind: Kind = .born,
    stage: Stage = .birth,
    age_years: u16 = 0,
    place: u32 = 0,
    region: u16 = 0,
    /// The host's identifier for the specific thing, so the engine holds no
    /// strings and a localised client reads the same record.
    detail: u32 = 0,
    /// Media the host attached to this moment, for Memory Lane.
    media: u32 = 0,
    /// For a decision: what was taken, and what else was there.
    taken: u8 = 0,
    option_count: u8 = 0,
    options: [max_options]u32 = @splat(0),
};

pub const Log = struct {
    gpa: std.mem.Allocator,
    records: []Record,
    capacity: u32,
    len: u32 = 0,
    /// The first record at or after each stage, so the film and the Life Map
    /// seek a chapter without scanning the life.
    stage_start: [Stage.count]u32 = @splat(0),
    stage_seen: [Stage.count]bool = @splat(false),

    pub fn init(gpa: std.mem.Allocator, capacity: u32) !Log {
        const records = try gpa.alloc(Record, capacity);
        errdefer gpa.free(records);
        return .{ .gpa = gpa, .records = records, .capacity = capacity };
    }

    pub fn deinit(self: *Log) void {
        self.gpa.free(self.records);
        self.* = undefined;
    }

    pub fn append(self: *Log, record: Record) Error!u32 {
        if (self.len >= self.capacity) return Error.TimelineFull;
        const index = self.len;
        self.records[index] = record;
        self.len += 1;
        const stage_index = @intFromEnum(record.stage);
        if (!self.stage_seen[stage_index]) {
            self.stage_seen[stage_index] = true;
            self.stage_start[stage_index] = index;
        }
        return index;
    }

    pub fn at(self: *const Log, index: u32) ?Record {
        if (index >= self.len) return null;
        return self.records[index];
    }

    pub fn slice(self: *const Log) []const Record {
        return self.records[0..self.len];
    }

    /// Where a stage begins in the record, for the film's chapters.
    pub fn stageBegin(self: *const Log, stage: Stage) ?u32 {
        const i = @intFromEnum(stage);
        if (!self.stage_seen[i]) return null;
        return self.stage_start[i];
    }

    pub const Query = struct {
        person: ?Id = null,
        kind: ?Kind = null,
        stage: ?Stage = null,
        since_tick: ?u64 = null,
        chapter_worthy: bool = false,
    };

    pub const Iterator = struct {
        log: *const Log,
        cursor: u32 = 0,
        query: Query,

        pub fn next(it: *Iterator) ?Record {
            while (it.cursor < it.log.len) {
                const record = it.log.records[it.cursor];
                it.cursor += 1;
                if (it.query.person) |p| {
                    if (record.person != p) continue;
                }
                if (it.query.kind) |k| {
                    if (record.kind != k) continue;
                }
                if (it.query.stage) |s| {
                    if (record.stage != s) continue;
                }
                if (it.query.since_tick) |t| {
                    if (record.tick < t) continue;
                }
                if (it.query.chapter_worthy and !record.kind.isChapterWorthy()) continue;
                return record;
            }
            return null;
        }
    };

    pub fn find(self: *const Log, query: Query) Iterator {
        return .{ .log = self, .query = query };
    }

    /// Every decision this person made that had another option. This is the
    /// What If list, computed rather than authored.
    pub fn branchPoints(self: *const Log, person: Id, out: []Record) usize {
        var n: usize = 0;
        var it = self.find(.{ .person = person, .kind = .decision });
        while (it.next()) |record| {
            if (record.option_count > 1 and n < out.len) {
                out[n] = record;
                n += 1;
            }
        }
        return n;
    }
};

/// The counted summary a life ends on. Every number here is counted from the
/// record rather than estimated, which is why the end of life screen can state
/// them plainly.
pub const Summary = struct {
    born_minute: u64 = 0,
    died_minute: u64 = 0,
    years: u16 = 0,
    homes: u16 = 0,
    occupations: u16 = 0,
    children: u16 = 0,
    graduations: u16 = 0,
    relationships: u16 = 0,
    hardships_entered: u16 = 0,
    times_started_over: u16 = 0,
    achievements: u16 = 0,
    chapter_moments: u16 = 0,
};

/// `now` is the current engine minute. A life still being lived is counted
/// up to now; a life that ended is counted to the death.
pub fn summarise(log: *const Log, st: *const Store, person: Id, now: u64) Summary {
    var out: Summary = .{};
    const idx = st.resolve(person) orelse return out;
    out.born_minute = st.born_minute[idx];
    out.died_minute = st.died_minute[idx];

    var it = log.find(.{ .person = person });
    while (it.next()) |record| {
        switch (record.kind) {
            // A move is a new home. A rent rising is a housing change and is
            // not a place somebody lived, which is why the two are counted apart.
            .moved => out.homes += 1,
            .hired => out.occupations += 1,
            .child_born => out.children += 1,
            .graduated => out.graduations += 1,
            .relationship_start => out.relationships += 1,
            .hardship_entered => out.hardships_entered += 1,
            .hardship_left => out.times_started_over += 1,
            .achievement => out.achievements += 1,
            else => {},
        }
        if (record.kind.isChapterWorthy()) out.chapter_moments += 1;
    }

    const end = if (out.died_minute > 0) out.died_minute else @max(now, out.born_minute);
    out.years = @intCast(@min(calendar.yearsBetween(out.born_minute, end), std.math.maxInt(u16)));
    return out;
}

const testing = std.testing;

test "records append in order and index their stage" {
    var log = try Log.init(testing.allocator, 32);
    defer log.deinit();

    _ = try log.append(.{ .tick = 1, .kind = .born, .stage = .birth, .person = 7 });
    _ = try log.append(.{ .tick = 2, .kind = .milestone, .stage = .toddler, .person = 7 });
    const third = try log.append(.{ .tick = 3, .kind = .enrolled, .stage = .childhood, .person = 7 });

    try testing.expectEqual(@as(u32, 3), log.len);
    try testing.expectEqual(@as(u32, 0), log.stageBegin(.birth).?);
    try testing.expectEqual(third, log.stageBegin(.childhood).?);
    try testing.expect(log.stageBegin(.senior) == null);
    try testing.expectEqual(Kind.enrolled, log.at(third).?.kind);
    try testing.expect(log.at(99) == null);
}

test "the log fills rather than overwriting a life" {
    var log = try Log.init(testing.allocator, 2);
    defer log.deinit();
    _ = try log.append(.{});
    _ = try log.append(.{});
    try testing.expectError(Error.TimelineFull, log.append(.{}));
}

test "a query filters by person, kind and stage" {
    var log = try Log.init(testing.allocator, 32);
    defer log.deinit();
    _ = try log.append(.{ .person = 1, .kind = .hired, .stage = .young_adult });
    _ = try log.append(.{ .person = 2, .kind = .hired, .stage = .young_adult });
    _ = try log.append(.{ .person = 1, .kind = .promoted, .stage = .adulthood });

    var hires = log.find(.{ .person = 1, .kind = .hired });
    try testing.expect(hires.next() != null);
    try testing.expect(hires.next() == null);

    var adult = log.find(.{ .stage = .adulthood });
    try testing.expectEqual(Kind.promoted, adult.next().?.kind);
}

test "branch points are the decisions that had another option" {
    var log = try Log.init(testing.allocator, 32);
    defer log.deinit();
    _ = try log.append(.{ .person = 1, .kind = .decision, .detail = 10, .option_count = 3, .taken = 0 });
    _ = try log.append(.{ .person = 1, .kind = .decision, .detail = 11, .option_count = 1, .taken = 0 });
    _ = try log.append(.{ .person = 1, .kind = .hired });

    var out: [8]Record = undefined;
    const n = log.branchPoints(1, &out);
    try testing.expectEqual(@as(usize, 1), n);
    try testing.expectEqual(@as(u32, 10), out[0].detail);
}

test "the summary counts what actually happened" {
    var st = try Store.init(testing.allocator, 8);
    defer st.deinit();
    var log = try Log.init(testing.allocator, 64);
    defer log.deinit();

    const born = calendar.minuteOfDate(.{ .year = 1960, .month = 4, .day = 2 });
    const person = try st.spawn(born);
    const idx = st.resolve(person).?;

    _ = try log.append(.{ .person = person, .kind = .born });
    _ = try log.append(.{ .person = person, .kind = .graduated });
    _ = try log.append(.{ .person = person, .kind = .hired });
    _ = try log.append(.{ .person = person, .kind = .hired });
    _ = try log.append(.{ .person = person, .kind = .moved });
    _ = try log.append(.{ .person = person, .kind = .housing_change });
    _ = try log.append(.{ .person = person, .kind = .child_born });
    _ = try log.append(.{ .person = person, .kind = .hardship_entered });
    _ = try log.append(.{ .person = person, .kind = .hardship_left });
    _ = try log.append(.{ .person = 999, .kind = .hired });

    const died = calendar.minuteOfDate(.{ .year = 2051, .month = 1, .day = 1 });
    st.bury(person, died, 1);
    _ = try log.append(.{ .person = person, .kind = .died });
    _ = idx;

    const summary = summarise(&log, &st, person, died);
    try testing.expectEqual(@as(u16, 2), summary.occupations);
    try testing.expectEqual(@as(u16, 1), summary.children);
    try testing.expectEqual(@as(u16, 1), summary.graduations);
    try testing.expectEqual(@as(u16, 1), summary.hardships_entered);
    try testing.expectEqual(@as(u16, 1), summary.times_started_over);
    try testing.expectEqual(@as(u16, 90), summary.years);
    // One move is one home; the rent rising beside it is not another.
    try testing.expectEqual(@as(u16, 1), summary.homes);
    try testing.expect(summary.chapter_moments >= 5);
}

test "chapter worthy moments are a subset of all moments" {
    try testing.expect(Kind.born.isChapterWorthy());
    try testing.expect(Kind.married.isChapterWorthy());
    try testing.expect(!Kind.debt_taken.isChapterWorthy());
    try testing.expect(!Kind.stage_change.isChapterWorthy());
}
