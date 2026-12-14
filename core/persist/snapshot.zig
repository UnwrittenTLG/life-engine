//! The save, as bytes. Little endian, tagged, length prefixed, so an older
//! build reads a newer file by stepping over tags it does not know.
//!
//! The core does no file IO. A snapshot is a byte slice and the host owns the
//! file, which keeps the engine to an allocator and nothing else.
const std = @import("std");
const fixed = @import("../fixed.zig");
const store_mod = @import("../person/store.zig");
const traits_mod = @import("../person/traits.zig");
const needs_mod = @import("../person/needs.zig");
const household_mod = @import("../household/household.zig");
const timeline_mod = @import("../timeline/timeline.zig");
const relation = @import("../social/relation.zig");
const memory = @import("../social/memory.zig");
const world_mod = @import("../world/world.zig");
const ledger = @import("../money/ledger.zig");

const World = world_mod.World;
const Id = store_mod.Id;
const Fx = fixed.Fx;

pub const magic = "LIFESNAP";
pub const format_version: u32 = 1;

pub const Error = error{
    OutOfMemory,
    Truncated,
    BadMagic,
    UnsupportedVersion,
    CapacityExceeded,
};

const Tag = enum(u32) {
    config = 1,
    clock = 2,
    people = 3,
    households = 4,
    edges = 5,
    memories = 6,
    timeline = 7,
    input = 8,
    focus = 9,
    /// Everything the lived day touches: the book, the schooling, the work,
    /// the health, the law and the hardships.
    living = 10,
    /// The regional markets and workplace climates, which the lived day reads
    /// and which a restore without them would quietly diverge from.
    regions = 11,
    _,
};

/// A cursor over bytes. Every read is bounds checked, because a save file is
/// untrusted input the moment a player copies one.
const Reader = struct {
    bytes: []const u8,
    at: usize = 0,

    fn take(r: *Reader, n: usize) Error![]const u8 {
        if (r.at + n > r.bytes.len) return Error.Truncated;
        const out = r.bytes[r.at .. r.at + n];
        r.at += n;
        return out;
    }

    fn u8v(r: *Reader) Error!u8 {
        const b = try r.take(1);
        return b[0];
    }

    fn u16v(r: *Reader) Error!u16 {
        const b = try r.take(2);
        return std.mem.readInt(u16, b[0..2], .little);
    }

    fn u32v(r: *Reader) Error!u32 {
        const b = try r.take(4);
        return std.mem.readInt(u32, b[0..4], .little);
    }

    fn u64v(r: *Reader) Error!u64 {
        const b = try r.take(8);
        return std.mem.readInt(u64, b[0..8], .little);
    }

    fn fxv(r: *Reader) Error!Fx {
        return @bitCast(try r.u32v());
    }
};

const Writer = struct {
    out: *std.ArrayList(u8),
    gpa: std.mem.Allocator,

    fn u8v(w: Writer, v: u8) Error!void {
        try w.out.append(w.gpa, v);
    }

    fn u16v(w: Writer, v: u16) Error!void {
        var buf: [2]u8 = undefined;
        std.mem.writeInt(u16, &buf, v, .little);
        try w.out.appendSlice(w.gpa, &buf);
    }

    fn u32v(w: Writer, v: u32) Error!void {
        var buf: [4]u8 = undefined;
        std.mem.writeInt(u32, &buf, v, .little);
        try w.out.appendSlice(w.gpa, &buf);
    }

    fn u64v(w: Writer, v: u64) Error!void {
        var buf: [8]u8 = undefined;
        std.mem.writeInt(u64, &buf, v, .little);
        try w.out.appendSlice(w.gpa, &buf);
    }

    fn fxv(w: Writer, v: Fx) Error!void {
        try w.u32v(@bitCast(v));
    }
};

fn beginSection(w: Writer, tag: Tag) Error!usize {
    try w.u32v(@intFromEnum(tag));
    const at = w.out.items.len;
    try w.u64v(0);
    return at;
}

fn endSection(w: Writer, at: usize) void {
    const len = w.out.items.len - at - 8;
    std.mem.writeInt(u64, w.out.items[at..][0..8], len, .little);
}

/// Serialises the whole simulation. Arrays are written as runs over occupied
/// slots rather than as objects, so the file is proportional to what exists.
pub fn write(world: *const World, gpa: std.mem.Allocator) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const w: Writer = .{ .out = &out, .gpa = gpa };

    try out.appendSlice(gpa, magic);
    try w.u32v(format_version);

    {
        const at = try beginSection(w, .config);
        const c = world.config;
        try w.u64v(c.seed);
        try w.u64v(c.start_minute);
        try w.u32v(c.people);
        try w.u32v(c.edges);
        try w.u16v(c.max_degree);
        try w.u32v(c.episodes);
        try w.u16v(c.episodes_per_person);
        try w.u32v(c.households);
        try w.u32v(c.timeline);
        try w.u32v(c.events);
        try w.u32v(c.input_log);
        try w.u64v(c.step_budget_ns);
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .clock);
        try w.u64v(world.clock.now);
        try w.u64v(world.clock.tick);
        try w.u64v(world.clock.last_day);
        try w.u32v(world.clock.last_month);
        try w.u8v(@intFromEnum(world.clock.degrade));
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .people);
        const st = &world.people;
        var count: u32 = 0;
        var probe = st.iterate();
        while (probe.next()) |_| count += 1;
        try w.u32v(count);

        var it = st.iterate();
        while (it.next()) |idx| {
            try w.u32v(idx);
            try w.u32v(st.generation[idx]);
            try w.u8v(@intFromEnum(st.state[idx]));
            try w.u8v(@intFromEnum(st.stage[idx]));
            try w.u8v(@intFromEnum(st.sex[idx]));
            try w.u16v(st.region[idx]);
            try w.u32v(st.household[idx]);
            try w.u64v(st.born_minute[idx]);
            try w.u64v(st.died_minute[idx]);
            try w.u8v(st.death_cause[idx]);
            try w.u64v(st.mother[idx]);
            try w.u64v(st.father[idx]);
            try w.u64v(st.spouse[idx]);
            try w.u32v(st.child_head[idx]);
            try w.u32v(st.next_maternal[idx]);
            try w.u32v(st.next_paternal[idx]);
            try w.u16v(st.child_count[idx]);
            try w.u16v(st.given_name[idx]);
            try w.u16v(st.family_name[idx]);
            for (st.traitsOf(idx)) |v| try w.fxv(v);
            for (st.aptitudesOf(idx)) |v| try w.fxv(v);
            for (st.needsOf(idx)) |v| try w.fxv(v);
            for (st.appearanceOf(idx)) |v| try w.fxv(v);
            for (st.riskOf(idx)) |v| try w.fxv(v);
            try w.fxv(st.chronic[idx]);
            try w.fxv(st.mood[idx]);
            try w.fxv(st.stress[idx]);
            try w.u32v(st.milestones[idx]);
            try w.u8v(st.distance[idx]);
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .households);
        var count: u32 = 0;
        for (world.households.households) |h| {
            if (h.live) count += 1;
        }
        try w.u32v(count);
        try w.u32v(world.households.next_id);
        for (world.households.households) |h| {
            if (!h.live) continue;
            try w.u32v(h.id);
            try w.u16v(h.region);
            try w.u8v(@intFromEnum(h.tenure));
            try w.u32v(h.housing_cost_cents);
            try w.u32v(h.income_cents);
            try w.fxv(h.attention);
            try w.u8v(h.member_count);
            var i: u8 = 0;
            while (i < h.member_count) : (i += 1) {
                try w.u64v(h.members[i]);
                try w.u8v(@intFromEnum(h.roles[i]));
            }
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .edges);
        try w.u32v(world.edges.live);
        var person = world.people.iterate();
        while (person.next()) |idx| {
            var it = world.edges.iterate(&world.people, world.people.idOf(idx), 0);
            while (it.next()) |edge| {
                try w.u64v(edge.from);
                try w.u64v(edge.to);
                try w.u8v(@intFromEnum(edge.kind));
                try w.u8v(@intFromEnum(edge.met_at));
                try w.fxv(edge.closeness);
                try w.fxv(edge.trust);
                try w.fxv(edge.affection);
                try w.fxv(edge.attraction);
                try w.fxv(edge.tension);
                try w.fxv(edge.obligation);
                try w.u32v(edge.last_touch_day);
            }
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .memories);
        try w.u32v(world.memories.live);
        var person = world.people.iterate();
        while (person.next()) |idx| {
            const owner = world.people.idOf(idx);
            var it = world.memories.recall(&world.people, owner, .{}, 0);
            while (it.next()) |episode| {
                try w.u64v(owner);
                try w.u64v(episode.tick);
                try w.u64v(episode.minute);
                try w.u64v(episode.subject);
                try w.u32v(episode.place);
                try w.u8v(@intFromEnum(episode.kind));
                try w.fxv(episode.valence);
                try w.fxv(episode.salience);
                try w.u32v(episode.detail);
                try w.u16v(episode.recurrences);
            }
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .timeline);
        try w.u32v(world.records.len);
        for (world.records.slice()) |record| {
            try w.u64v(record.tick);
            try w.u64v(record.minute);
            try w.u64v(record.person);
            try w.u64v(record.other);
            try w.u8v(@intFromEnum(record.kind));
            try w.u8v(@intFromEnum(record.stage));
            try w.u16v(record.age_years);
            try w.u32v(record.place);
            try w.u16v(record.region);
            try w.u32v(record.detail);
            try w.u32v(record.media);
            try w.u8v(record.taken);
            try w.u8v(record.option_count);
            var i: u8 = 0;
            while (i < record.option_count) : (i += 1) try w.u32v(record.options[i]);
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .input);
        try w.u32v(world.input_len);
        for (world.input[0..world.input_len]) |entry| {
            try w.u64v(entry.tick);
            try w.u64v(entry.person);
            try w.u8v(@intFromEnum(entry.action.kind));
            try w.u64v(entry.action.target);
            try w.u32v(entry.action.place);
            try w.u32v(entry.action.detail);
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .focus);
        try w.u64v(world.focus);
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .regions);
        try w.u32v(@intCast(world.markets.len));
        for (world.markets, world.workplaces) |market, place| {
            try w.u64v(@bitCast(market.unemployment_bps));
            try w.fxv(market.shock);
            try w.u16v(market.shock_months_remaining);
            try w.fxv(place.morale);
            try w.fxv(place.manager_fairness);
            try w.u64v(@bitCast(place.turnover_bps));
            try w.u8v(@intFromBool(place.under_pressure));
            try w.u8v(@intFromBool(place.union_present));
            try w.fxv(place.organising);
        }
        endSection(w, at);
    }

    {
        const at = try beginSection(w, .living);
        var count: u32 = 0;
        var probe = world.people.iterate();
        while (probe.next()) |_| count += 1;
        try w.u32v(count);

        var it = world.people.iterate();
        while (it.next()) |idx| {
            try w.u32v(idx);
            for (world.book.accountsOf(idx)) |balance| try w.u64v(@bitCast(balance));
            try w.u64v(@bitCast(world.book.lifetime_income[idx]));
            try w.u64v(@bitCast(world.book.lifetime_expense[idx]));

            const employment = world.employment[idx];
            try w.u16v(employment.occupation_id);
            try w.u32v(employment.employer);
            try w.u64v(@bitCast(employment.monthly_wage_cents));
            try w.u8v(employment.hours_per_week);
            try w.u16v(employment.months_in_role);
            try w.u16v(employment.total_experience_months);
            try w.u16v(employment.family_experience_months);
            try w.fxv(employment.performance);
            try w.fxv(employment.manager_opinion);
            try w.u8v(@intFromEnum(employment.discipline));
            try w.u8v(@intFromEnum(employment.separation));
            try w.u8v(@intFromBool(employment.searching));
            try w.u16v(employment.months_searching);

            const education = world.education[idx];
            try w.u8v(@intFromEnum(education.enrolment.institution_kind));
            try w.u16v(education.enrolment.region_id);
            try w.u8v(@intFromEnum(education.enrolment.toward));
            try w.u16v(education.enrolment.credits_needed);
            try w.u16v(education.enrolment.credits_done);
            try w.u16v(education.enrolment.months_enrolled);
            try w.u8v(@intFromBool(education.enrolment.part_time));
            try w.fxv(education.enrolment.teaching);
            try w.u8v(@intFromBool(education.enrolment.active));
            try w.u16v(education.transcript.credits_attempted);
            try w.u16v(education.transcript.credits_earned);
            try w.u32v(education.transcript.quality_points);
            try w.u16v(education.transcript.courses_taken);
            try w.u16v(education.transcript.failures);
            try w.u16v(education.transcript.test_score);
            try w.u8v(@intFromEnum(education.holdings.credential));
            try w.u16v(education.holdings.earned);
            try w.u32v(education.holdings.licences);
            try w.u32v(education.holdings.suspended);
            try w.u16v(education.months_out);

            const finance = world.finance[idx];
            try w.u16v(finance.file.history_months);
            try w.u16v(finance.file.on_time_payments);
            try w.u16v(finance.file.missed_payments);
            try w.u8v(@intFromEnum(finance.file.delinquency));
            try w.u8v(@intFromEnum(finance.coverage));
            try w.u64v(@bitCast(finance.withheld_cents));
            try w.u64v(@bitCast(finance.gross_year_cents));
            try w.u64v(@bitCast(finance.wage_year_cents));
            try w.u16v(finance.covered_quarters);
            try w.u64v(@bitCast(finance.prior_wage_cents));
            try w.u64v(@bitCast(finance.care.deductible_met_cents));
            try w.u64v(@bitCast(finance.care.out_of_pocket_year_cents));
            try w.u16v(finance.care.avoided_visits);

            try w.u8v(world.record[idx].convictions);
            try w.u8v(@intFromEnum(world.record[idx].worst_grade));
            try w.u16v(world.record[idx].years_since_completion);
            try w.u8v(@intFromBool(world.record[idx].sealed));

            try w.u32v(world.health[idx].active);
            try w.u32v(world.health[idx].treated);
            try w.fxv(world.health[idx].chronic_load);
            try w.u16v(world.health[idx].acute_days);
            try w.u16v(world.health[idx].conditions_had);

            try w.fxv(world.mind[idx].mood);
            try w.fxv(world.mind[idx].stress);
            try w.fxv(world.mind[idx].dependency);
            try w.u16v(world.mind[idx].treatment_months);
            try w.u8v(@intFromBool(world.mind[idx].in_treatment));
            try w.u16v(world.mind[idx].relapses);
            try w.u16v(world.mind[idx].clean_months);

            try w.u32v(world.pressures[idx].bits);
            try w.u8v(@intFromEnum(world.progress[idx].hardship));
            try w.u16v(world.progress[idx].months_in);
            try w.u8v(if (world.progress[idx].working) |exit| @as(u8, @intFromEnum(exit)) + 1 else 0);
            try w.u16v(world.progress[idx].months_toward_exit);
            try w.u16v(world.progress[idx].exits_taken);

            try w.u8v(world.attendance[idx].occurrences);
            try w.u16v(world.attendance[idx].days_since_oldest);
            try w.u8v(world.attendance[idx].approved_absences);
            try w.u8v(world.attendance[idx].paid_leave_remaining);
        }
        endSection(w, at);
    }

    return out.toOwnedSlice(gpa);
}

/// Restores a world from bytes. Capacities come from the file, so a save
/// restores into exactly the shape it was written from.
pub fn read(gpa: std.mem.Allocator, bytes: []const u8) Error!*World {
    var r: Reader = .{ .bytes = bytes };
    const head = try r.take(magic.len);
    if (!std.mem.eql(u8, head, magic)) return Error.BadMagic;
    const version = try r.u32v();
    if (version != format_version) return Error.UnsupportedVersion;

    // The config section has to arrive before anything that needs capacity,
    // which the writer guarantees and the reader checks rather than assumes.
    var config: world_mod.Config = .{};
    var have_config = false;
    var world: ?*World = null;
    errdefer if (world) |w| w.destroy();

    while (r.at < r.bytes.len) {
        const tag_raw = try r.u32v();
        const len = try r.u64v();
        const body = try r.take(@intCast(len));
        var s: Reader = .{ .bytes = body };
        const tag: Tag = @enumFromInt(tag_raw);

        switch (tag) {
            .config => {
                config.seed = try s.u64v();
                config.start_minute = try s.u64v();
                config.people = try s.u32v();
                config.edges = try s.u32v();
                config.max_degree = try s.u16v();
                config.episodes = try s.u32v();
                config.episodes_per_person = try s.u16v();
                config.households = try s.u32v();
                config.timeline = try s.u32v();
                config.events = try s.u32v();
                config.input_log = try s.u32v();
                config.step_budget_ns = try s.u64v();
                have_config = true;
                world = World.create(gpa, config) catch return Error.OutOfMemory;
            },
            .clock => {
                const w = world orelse return Error.Truncated;
                w.clock.now = try s.u64v();
                w.clock.tick = try s.u64v();
                w.clock.last_day = try s.u64v();
                w.clock.last_month = try s.u32v();
                w.clock.degrade = @enumFromInt(try s.u8v());
            },
            .people => {
                const w = world orelse return Error.Truncated;
                const st = &w.people;
                st.reset();
                const count = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    const idx = try s.u32v();
                    if (idx >= st.capacity) return Error.CapacityExceeded;
                    st.generation[idx] = try s.u32v();
                    st.state[idx] = @enumFromInt(try s.u8v());
                    st.stage[idx] = @enumFromInt(try s.u8v());
                    st.sex[idx] = @enumFromInt(try s.u8v());
                    st.region[idx] = try s.u16v();
                    st.household[idx] = try s.u32v();
                    st.born_minute[idx] = try s.u64v();
                    st.died_minute[idx] = try s.u64v();
                    st.death_cause[idx] = try s.u8v();
                    st.mother[idx] = try s.u64v();
                    st.father[idx] = try s.u64v();
                    st.spouse[idx] = try s.u64v();
                    st.child_head[idx] = try s.u32v();
                    st.next_maternal[idx] = try s.u32v();
                    st.next_paternal[idx] = try s.u32v();
                    st.child_count[idx] = try s.u16v();
                    st.given_name[idx] = try s.u16v();
                    st.family_name[idx] = try s.u16v();
                    for (st.traitsOf(idx)) |*v| v.* = try s.fxv();
                    for (st.aptitudesOf(idx)) |*v| v.* = try s.fxv();
                    for (st.needsOf(idx)) |*v| v.* = try s.fxv();
                    for (st.appearanceOf(idx)) |*v| v.* = try s.fxv();
                    for (st.riskOf(idx)) |*v| v.* = try s.fxv();
                    st.chronic[idx] = try s.fxv();
                    st.mood[idx] = try s.fxv();
                    st.stress[idx] = try s.fxv();
                    st.milestones[idx] = try s.u32v();
                    st.distance[idx] = try s.u8v();

                    switch (st.state[idx]) {
                        .alive => st.live += 1,
                        .dead => st.buried += 1,
                        .empty => {},
                    }
                }
                // Rebuild the free list over whatever is still empty, in index
                // order, so a restored world hands out slots the same way.
                st.free_head = store_mod.no_slot;
                var i: u32 = st.capacity;
                while (i > 0) {
                    i -= 1;
                    if (st.state[i] == .empty) {
                        st.next_maternal[i] = st.free_head;
                        st.free_head = i;
                    }
                }
            },
            .households => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                w.households.next_id = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    const id = try s.u32v();
                    if (id >= w.households.capacity) return Error.CapacityExceeded;
                    var h: household_mod.Household = .{ .id = id, .live = true };
                    h.region = try s.u16v();
                    h.tenure = @enumFromInt(try s.u8v());
                    h.housing_cost_cents = try s.u32v();
                    h.income_cents = try s.u32v();
                    h.attention = try s.fxv();
                    h.member_count = try s.u8v();
                    if (h.member_count > household_mod.Household.max_members) return Error.CapacityExceeded;
                    var i: u8 = 0;
                    while (i < h.member_count) : (i += 1) {
                        h.members[i] = try s.u64v();
                        h.roles[i] = @enumFromInt(try s.u8v());
                    }
                    w.households.households[id] = h;
                    w.households.live += 1;
                }
            },
            .edges => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    const from = try s.u64v();
                    const to = try s.u64v();
                    const kind: relation.Kind = @enumFromInt(try s.u8v());
                    const meeting: relation.Meeting = @enumFromInt(try s.u8v());
                    var change: relation.Touch = .{};
                    change.closeness = try s.fxv();
                    change.trust = try s.fxv();
                    change.affection = try s.fxv();
                    change.attraction = try s.fxv();
                    change.tension = try s.fxv();
                    change.obligation = try s.fxv();
                    const last_day = try s.u32v();
                    // Written straight in rather than through touch(), because
                    // restoring is not an interaction and must not re-run the
                    // rules that an interaction goes through.
                    w.edges.restore(&w.people, from, to, kind, change, meeting, last_day) catch return Error.CapacityExceeded;
                }
            },
            .memories => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    const owner = try s.u64v();
                    var episode: memory.Episode = .{};
                    episode.tick = try s.u64v();
                    episode.minute = try s.u64v();
                    episode.subject = try s.u64v();
                    episode.place = try s.u32v();
                    episode.kind = @enumFromInt(try s.u8v());
                    episode.valence = try s.fxv();
                    episode.salience = try s.fxv();
                    episode.detail = try s.u32v();
                    episode.recurrences = try s.u16v();
                    w.memories.restore(&w.people, owner, episode) catch return Error.CapacityExceeded;
                }
            },
            .timeline => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    var record: timeline_mod.Record = .{};
                    record.tick = try s.u64v();
                    record.minute = try s.u64v();
                    record.person = try s.u64v();
                    record.other = try s.u64v();
                    record.kind = @enumFromInt(try s.u8v());
                    record.stage = @enumFromInt(try s.u8v());
                    record.age_years = try s.u16v();
                    record.place = try s.u32v();
                    record.region = try s.u16v();
                    record.detail = try s.u32v();
                    record.media = try s.u32v();
                    record.taken = try s.u8v();
                    record.option_count = try s.u8v();
                    if (record.option_count > timeline_mod.max_options) return Error.CapacityExceeded;
                    var i: u8 = 0;
                    while (i < record.option_count) : (i += 1) record.options[i] = try s.u32v();
                    _ = w.records.append(record) catch return Error.CapacityExceeded;
                }
            },
            .input => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                if (count > w.config.input_log) return Error.CapacityExceeded;
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    var entry: world_mod.InputEntry = .{};
                    entry.tick = try s.u64v();
                    entry.person = try s.u64v();
                    entry.action.kind = @enumFromInt(try s.u8v());
                    entry.action.target = try s.u64v();
                    entry.action.place = try s.u32v();
                    entry.action.detail = try s.u32v();
                    w.input[written] = entry;
                }
                w.input_len = count;
            },
            .focus => {
                const w = world orelse return Error.Truncated;
                w.focus = try s.u64v();
            },
            .regions => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                if (count > w.markets.len) return Error.CapacityExceeded;
                var region: usize = 0;
                while (region < count) : (region += 1) {
                    w.markets[region].unemployment_bps = @bitCast(try s.u64v());
                    w.markets[region].shock = try s.fxv();
                    w.markets[region].shock_months_remaining = try s.u16v();
                    w.workplaces[region].morale = try s.fxv();
                    w.workplaces[region].manager_fairness = try s.fxv();
                    w.workplaces[region].turnover_bps = @bitCast(try s.u64v());
                    w.workplaces[region].under_pressure = (try s.u8v()) != 0;
                    w.workplaces[region].union_present = (try s.u8v()) != 0;
                    w.workplaces[region].organising = try s.fxv();
                }
            },
            .living => {
                const w = world orelse return Error.Truncated;
                const count = try s.u32v();
                var written: u32 = 0;
                while (written < count) : (written += 1) {
                    const idx = try s.u32v();
                    if (idx >= w.people.capacity) return Error.CapacityExceeded;
                    for (w.book.accountsOf(idx)) |*balance| balance.* = @bitCast(try s.u64v());
                    w.book.lifetime_income[idx] = @bitCast(try s.u64v());
                    w.book.lifetime_expense[idx] = @bitCast(try s.u64v());

                    const employment = &w.employment[idx];
                    employment.occupation_id = try s.u16v();
                    employment.employer = try s.u32v();
                    employment.monthly_wage_cents = @bitCast(try s.u64v());
                    employment.hours_per_week = try s.u8v();
                    employment.months_in_role = try s.u16v();
                    employment.total_experience_months = try s.u16v();
                    employment.family_experience_months = try s.u16v();
                    employment.performance = try s.fxv();
                    employment.manager_opinion = try s.fxv();
                    employment.discipline = @enumFromInt(try s.u8v());
                    employment.separation = @enumFromInt(try s.u8v());
                    employment.searching = (try s.u8v()) != 0;
                    employment.months_searching = try s.u16v();

                    const education = &w.education[idx];
                    education.enrolment.institution_kind = @enumFromInt(try s.u8v());
                    education.enrolment.region_id = try s.u16v();
                    education.enrolment.toward = @enumFromInt(try s.u8v());
                    education.enrolment.credits_needed = try s.u16v();
                    education.enrolment.credits_done = try s.u16v();
                    education.enrolment.months_enrolled = try s.u16v();
                    education.enrolment.part_time = (try s.u8v()) != 0;
                    education.enrolment.teaching = try s.fxv();
                    education.enrolment.active = (try s.u8v()) != 0;
                    education.transcript.credits_attempted = try s.u16v();
                    education.transcript.credits_earned = try s.u16v();
                    education.transcript.quality_points = try s.u32v();
                    education.transcript.courses_taken = try s.u16v();
                    education.transcript.failures = try s.u16v();
                    education.transcript.test_score = try s.u16v();
                    education.holdings.credential = @enumFromInt(try s.u8v());
                    education.holdings.earned = try s.u16v();
                    education.holdings.licences = try s.u32v();
                    education.holdings.suspended = try s.u32v();
                    education.months_out = try s.u16v();

                    const finance = &w.finance[idx];
                    finance.file.history_months = try s.u16v();
                    finance.file.on_time_payments = try s.u16v();
                    finance.file.missed_payments = try s.u16v();
                    finance.file.delinquency = @enumFromInt(try s.u8v());
                    finance.coverage = @enumFromInt(try s.u8v());
                    finance.withheld_cents = @bitCast(try s.u64v());
                    finance.gross_year_cents = @bitCast(try s.u64v());
                    finance.wage_year_cents = @bitCast(try s.u64v());
                    finance.covered_quarters = try s.u16v();
                    finance.prior_wage_cents = @bitCast(try s.u64v());
                    finance.care.deductible_met_cents = @bitCast(try s.u64v());
                    finance.care.out_of_pocket_year_cents = @bitCast(try s.u64v());
                    finance.care.avoided_visits = try s.u16v();

                    w.record[idx].convictions = try s.u8v();
                    w.record[idx].worst_grade = @enumFromInt(try s.u8v());
                    w.record[idx].years_since_completion = try s.u16v();
                    w.record[idx].sealed = (try s.u8v()) != 0;

                    w.health[idx].active = try s.u32v();
                    w.health[idx].treated = try s.u32v();
                    w.health[idx].chronic_load = try s.fxv();
                    w.health[idx].acute_days = try s.u16v();
                    w.health[idx].conditions_had = try s.u16v();

                    w.mind[idx].mood = try s.fxv();
                    w.mind[idx].stress = try s.fxv();
                    w.mind[idx].dependency = try s.fxv();
                    w.mind[idx].treatment_months = try s.u16v();
                    w.mind[idx].in_treatment = (try s.u8v()) != 0;
                    w.mind[idx].relapses = try s.u16v();
                    w.mind[idx].clean_months = try s.u16v();

                    w.pressures[idx].bits = try s.u32v();
                    w.progress[idx].hardship = @enumFromInt(try s.u8v());
                    w.progress[idx].months_in = try s.u16v();
                    const working = try s.u8v();
                    w.progress[idx].working = if (working == 0) null else @enumFromInt(working - 1);
                    w.progress[idx].months_toward_exit = try s.u16v();
                    w.progress[idx].exits_taken = try s.u16v();

                    w.attendance[idx].occurrences = try s.u8v();
                    w.attendance[idx].days_since_oldest = try s.u16v();
                    w.attendance[idx].approved_absences = try s.u8v();
                    w.attendance[idx].paid_leave_remaining = try s.u8v();
                }
            },
            // An unknown tag is stepped over by its length, which is what lets
            // an older build read a newer save.
            _ => {},
        }
    }

    if (!have_config) return Error.BadMagic;
    // The present list is derived from the distances rather than carried in
    // the file, so a restored world rebuilds it in index order.
    world.?.rebuildPresent();
    return world.?;
}

/// A stable digest of the whole simulation state. This is what the determinism
/// gate compares, and what a desync is caught by.
pub fn hash(world: *const World, gpa: std.mem.Allocator) Error!u64 {
    const bytes = try write(world, gpa);
    defer gpa.free(bytes);
    return digest(bytes);
}

pub fn digest(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

const testing = std.testing;

fn smallConfig() world_mod.Config {
    return .{ .seed = 1234, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 512, .input_log = 128, .events = 32 };
}

test "a world round trips through bytes" {
    var world = try World.create(testing.allocator, smallConfig());
    defer world.destroy();
    const child = try world.beginLife(.{});
    var day: u32 = 0;
    while (day < 400) : (day += 1) _ = world.advance(1440);
    try world.act(child, .{ .kind = .eat });

    const bytes = try write(world, testing.allocator);
    defer testing.allocator.free(bytes);

    const restored = try read(testing.allocator, bytes);
    defer restored.destroy();

    try testing.expectEqual(world.clock.now, restored.clock.now);
    try testing.expectEqual(world.clock.tick, restored.clock.tick);
    try testing.expectEqual(world.people.live, restored.people.live);
    try testing.expectEqual(world.records.len, restored.records.len);
    try testing.expectEqual(world.input_len, restored.input_len);
    try testing.expectEqual(world.focus, restored.focus);

    const before = world.sheet(child).?;
    const after = restored.sheet(child).?;
    try testing.expectEqual(before.age_years, after.age_years);
    try testing.expectEqual(before.milestones, after.milestones);
    try testing.expectEqualSlices(Fx, &before.needs, &after.needs);
    try testing.expectEqual(before.relationships, after.relationships);
}

test "the digest is stable across a round trip" {
    var world = try World.create(testing.allocator, smallConfig());
    defer world.destroy();
    _ = try world.beginLife(.{});
    var day: u32 = 0;
    while (day < 200) : (day += 1) _ = world.advance(1440);

    const first = try hash(world, testing.allocator);
    const bytes = try write(world, testing.allocator);
    defer testing.allocator.free(bytes);
    const restored = try read(testing.allocator, bytes);
    defer restored.destroy();

    try testing.expectEqual(first, try hash(restored, testing.allocator));
}

test "a restored world continues identically" {
    var a = try World.create(testing.allocator, smallConfig());
    defer a.destroy();
    _ = try a.beginLife(.{});
    var day: u32 = 0;
    while (day < 100) : (day += 1) _ = a.advance(1440);

    const bytes = try write(a, testing.allocator);
    defer testing.allocator.free(bytes);
    const b = try read(testing.allocator, bytes);
    defer b.destroy();

    day = 0;
    while (day < 300) : (day += 1) {
        _ = a.advance(1440);
        _ = b.advance(1440);
    }
    try testing.expectEqual(try hash(a, testing.allocator), try hash(b, testing.allocator));
}

test "a truncated or foreign save is refused rather than trusted" {
    var world = try World.create(testing.allocator, smallConfig());
    defer world.destroy();
    _ = try world.beginLife(.{});
    const bytes = try write(world, testing.allocator);
    defer testing.allocator.free(bytes);

    // Five bytes cuts into the middle of the last section rather than
    // removing a whole one, which a well formed truncation test has to do.
    try testing.expectError(Error.Truncated, read(testing.allocator, bytes[0 .. bytes.len - 5]));
    try testing.expectError(Error.Truncated, read(testing.allocator, bytes[0 .. bytes.len / 2]));
    try testing.expectError(Error.BadMagic, read(testing.allocator, "not a save at all"));
    try testing.expectError(Error.Truncated, read(testing.allocator, bytes[0..4]));

    var wrong = try testing.allocator.dupe(u8, bytes);
    defer testing.allocator.free(wrong);
    std.mem.writeInt(u32, wrong[magic.len..][0..4], 999, .little);
    try testing.expectError(Error.UnsupportedVersion, read(testing.allocator, wrong));
}

test "an unknown section is stepped over" {
    var world = try World.create(testing.allocator, smallConfig());
    defer world.destroy();
    _ = try world.beginLife(.{});
    const bytes = try write(world, testing.allocator);
    defer testing.allocator.free(bytes);

    var extended: std.ArrayList(u8) = .empty;
    defer extended.deinit(testing.allocator);
    try extended.appendSlice(testing.allocator, bytes);
    var tag: [4]u8 = undefined;
    std.mem.writeInt(u32, &tag, 4242, .little);
    try extended.appendSlice(testing.allocator, &tag);
    var len: [8]u8 = undefined;
    std.mem.writeInt(u64, &len, 6, .little);
    try extended.appendSlice(testing.allocator, &len);
    try extended.appendSlice(testing.allocator, "future");

    const restored = try read(testing.allocator, extended.items);
    defer restored.destroy();
    try testing.expectEqual(world.people.live, restored.people.live);
}

test "two different worlds digest differently" {
    var a = try World.create(testing.allocator, smallConfig());
    defer a.destroy();
    var b_config = smallConfig();
    b_config.seed = 999;
    var b = try World.create(testing.allocator, b_config);
    defer b.destroy();
    _ = try a.beginLife(.{});
    _ = try b.beginLife(.{});
    try testing.expect((try hash(a, testing.allocator)) != (try hash(b, testing.allocator)));
}
