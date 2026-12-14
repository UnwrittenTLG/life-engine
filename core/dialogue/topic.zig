//! What two people have to talk about. The engine computes a topic set from the
//! relationship, the shared episodes, the unresolved tension, each person's
//! recent events, their goals, the place and the stage of both people. It
//! selects; it does not generate.
//!
//! This is what makes a sibling bring up the thing from forty years ago, and
//! it costs no inference, is deterministic, and is moddable as data.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const store_mod = @import("../person/store.zig");
const relation = @import("../social/relation.zig");
const memory = @import("../social/memory.zig");
const family = @import("../social/family.zig");
const aging = @import("../person/aging.zig");
const Fx = fixed.Fx;
const Id = store_mod.Id;
const Stage = store_mod.Stage;

pub const Topic = enum(u8) {
    small_talk = 0,
    the_weather,
    the_place_itself,
    how_you_have_been,
    work,
    the_schedule,
    money_worries,
    school,
    a_shared_memory,
    an_old_grievance,
    an_apology,
    a_favour_asked,
    a_favour_owed,
    advice_sought,
    advice_given,
    family_news,
    a_death,
    a_birth,
    a_breakup,
    a_new_relationship,
    plans,
    a_shared_plan,
    an_argument_resumed,
    reconciliation,
    catching_up,
    gossip,
    a_complaint_about_somebody,
    pride_in_somebody,
    worry_about_somebody,
    health,
    the_future,
    the_past,
    nothing_to_say,

    pub const count: usize = 33;

    pub fn label(t: Topic) []const u8 {
        return switch (t) {
            .small_talk => "small talk",
            .the_weather => "the weather",
            .the_place_itself => "where they are",
            .how_you_have_been => "how you have been",
            .work => "work",
            .the_schedule => "the schedule",
            .money_worries => "money",
            .school => "school",
            .a_shared_memory => "something they both remember",
            .an_old_grievance => "something that was never settled",
            .an_apology => "an apology",
            .a_favour_asked => "a favour",
            .a_favour_owed => "a favour owed",
            .advice_sought => "advice",
            .advice_given => "advice offered",
            .family_news => "family news",
            .a_death => "a death",
            .a_birth => "a birth",
            .a_breakup => "a relationship ending",
            .a_new_relationship => "somebody new",
            .plans => "plans",
            .a_shared_plan => "something they are doing together",
            .an_argument_resumed => "the argument again",
            .reconciliation => "making peace",
            .catching_up => "catching up",
            .gossip => "somebody else",
            .a_complaint_about_somebody => "a complaint",
            .pride_in_somebody => "being proud of somebody",
            .worry_about_somebody => "worrying about somebody",
            .health => "health",
            .the_future => "what comes next",
            .the_past => "how it used to be",
            .nothing_to_say => "nothing much",
        };
    }

    /// Whether it needs the two people to have a history, which is what stops
    /// a stranger bringing up a shared memory.
    pub fn needsHistory(t: Topic) bool {
        return switch (t) {
            .a_shared_memory, .an_old_grievance, .an_apology, .an_argument_resumed, .reconciliation, .catching_up, .the_past, .a_favour_owed => true,
            else => false,
        };
    }

    /// The youngest stage that can raise it, so a child does not discuss a
    /// mortgage and a toddler does not reminisce.
    pub fn minimumStage(t: Topic) Stage {
        return switch (t) {
            .small_talk, .the_weather, .the_place_itself, .nothing_to_say, .a_shared_memory => .toddler,
            .school, .gossip, .a_favour_asked, .plans => .childhood,
            .how_you_have_been, .an_old_grievance, .a_complaint_about_somebody, .family_news => .preteen,
            .work, .a_breakup, .a_new_relationship, .advice_sought, .the_future => .teenager,
            .money_worries, .the_schedule, .a_favour_owed, .advice_given, .health => .young_adult,
            else => .childhood,
        };
    }
};

/// Everything the topic set is computed from. Assembled by the caller so this
/// module stays pure and a host can ask hypothetically.
pub const Context = struct {
    edge: ?relation.Edge = null,
    kinship: family.Kinship = .unrelated,
    speaker_stage: Stage = .adulthood,
    listener_stage: Stage = .adulthood,
    /// The strongest thing the speaker remembers about the listener.
    strongest_memory: ?memory.Episode = null,
    /// How the speaker feels about the listener, from their own memories.
    sentiment: Fx = fixed.half,
    /// Recent events in each life, as the event kinds the host saw.
    speaker_recent: Recent = .{},
    listener_recent: Recent = .{},
    /// The place they are in, which changes what is natural to raise.
    place_kind: PlaceKind = .home,
    /// Whether they are both at work together, which makes the schedule and
    /// the manager the obvious subjects.
    coworkers: bool = false,
    /// Topics the player has already exhausted in this conversation.
    exhausted: u64 = 0,

    pub const Recent = struct {
        lost_work: bool = false,
        new_job: bool = false,
        bereavement: bool = false,
        new_child: bool = false,
        breakup: bool = false,
        new_relationship: bool = false,
        graduated: bool = false,
        moved: bool = false,
        ill: bool = false,
        money_trouble: bool = false,
    };

    pub const PlaceKind = enum(u8) {
        home = 0,
        school,
        work,
        shop,
        street,
        hospital,
        bar,
        church,
        court,
        party,
        airport,

        pub fn label(p: PlaceKind) []const u8 {
            return switch (p) {
                .home => "home",
                .school => "school",
                .work => "work",
                .shop => "a shop",
                .street => "the street",
                .hospital => "a hospital",
                .bar => "a bar",
                .church => "a service",
                .court => "a courthouse",
                .party => "a party",
                .airport => "an airport",
            };
        }
    };
};

pub const Weighted = struct {
    topic: Topic = .nothing_to_say,
    weight: Fx = 0,
};

pub const max_topics: usize = 8;

fn bothAtLeast(context: Context, stage: Stage) bool {
    return @intFromEnum(context.speaker_stage) >= @intFromEnum(stage) and
        @intFromEnum(context.listener_stage) >= @intFromEnum(stage);
}

fn allowed(context: Context, topic: Topic) bool {
    if (context.exhausted & (@as(u64, 1) << @intCast(@intFromEnum(topic))) != 0) return false;
    if (!bothAtLeast(context, topic.minimumStage())) return false;
    if (topic.needsHistory()) {
        const closeness = if (context.edge) |edge| edge.closeness else 0;
        if (closeness == 0 and context.kinship == .unrelated) return false;
    }
    return true;
}

fn add(out: []Weighted, n: *usize, context: Context, topic: Topic, weight: Fx) void {
    if (weight <= 0) return;
    if (!allowed(context, topic)) return;
    if (n.* < out.len) {
        out[n.*] = .{ .topic = topic, .weight = weight };
        n.* += 1;
        return;
    }
    // Full: replace the weakest if this one beats it, so the set holds the
    // strongest topics rather than the first ones found.
    var weakest: usize = 0;
    for (out, 0..) |entry, i| {
        if (entry.weight < out[weakest].weight) weakest = i;
    }
    if (weight > out[weakest].weight) out[weakest] = .{ .topic = topic, .weight = weight };
}

/// The topic set, strongest first after sorting by the caller or by `best`.
/// One pass, no allocation.
pub fn topicsFor(context: Context, out: []Weighted) usize {
    var n: usize = 0;

    const closeness = if (context.edge) |edge| edge.closeness else 0;
    const tension = if (context.edge) |edge| edge.tension else 0;
    const obligation = if (context.edge) |edge| edge.obligation else 0;
    const trust = if (context.edge) |edge| edge.trust else fixed.half;

    // The floor: two people in a place always have something, even if it is
    // nothing much.
    add(out, &n, context, .small_talk, fixed.fromBps(2000));
    add(out, &n, context, .nothing_to_say, fixed.fromBps(500));
    add(out, &n, context, .the_weather, fixed.fromBps(1200));
    add(out, &n, context, .the_place_itself, fixed.fromBps(900));

    // Closeness opens the real subjects.
    add(out, &n, context, .how_you_have_been, fixed.mul(closeness, fixed.fromBps(6000)));
    add(out, &n, context, .catching_up, fixed.mul(closeness, fixed.fromBps(4000)));
    add(out, &n, context, .family_news, fixed.mul(closeness, fixed.fromBps(3500)));

    // What is unresolved. Tension is the strongest pull in the system, which
    // is why an argument resurfaces whether anybody wants it to or not.
    add(out, &n, context, .an_argument_resumed, fixed.mul(tension, fixed.fromBps(9000)));
    add(out, &n, context, .an_old_grievance, fixed.mul(tension, fixed.fromBps(7000)));
    if (tension > fixed.fromBps(3000) and trust > fixed.fromBps(4000)) {
        add(out, &n, context, .reconciliation, fixed.mul(tension, fixed.fromBps(5000)));
        add(out, &n, context, .an_apology, fixed.mul(tension, fixed.fromBps(4000)));
    }

    // What they both remember. The food at nine arrives here, forty years on.
    if (context.strongest_memory) |episode| {
        const salience = episode.salience;
        const bitter = episode.valence < fixed.fromBps(3500);
        if (bitter) {
            add(out, &n, context, .an_old_grievance, fixed.mul(salience, fixed.fromBps(7500)));
        } else {
            add(out, &n, context, .a_shared_memory, fixed.mul(salience, fixed.fromBps(6500)));
        }
        // A long gap since it makes it the thing to raise rather than a thing.
        add(out, &n, context, .the_past, fixed.mul(salience, fixed.fromBps(3000)));
    }

    // Obligation, in both directions.
    add(out, &n, context, .a_favour_owed, fixed.mul(obligation, fixed.fromBps(6000)));
    if (obligation < fixed.fromBps(2000)) {
        add(out, &n, context, .a_favour_asked, fixed.mul(closeness, fixed.fromBps(2500)));
    }

    // What has just happened to either of them.
    if (context.listener_recent.bereavement) add(out, &n, context, .a_death, fixed.fromBps(9500));
    if (context.speaker_recent.bereavement) add(out, &n, context, .a_death, fixed.fromBps(9000));
    if (context.listener_recent.new_child or context.speaker_recent.new_child) add(out, &n, context, .a_birth, fixed.fromBps(8500));
    if (context.listener_recent.lost_work) add(out, &n, context, .work, fixed.fromBps(8000));
    if (context.speaker_recent.lost_work) add(out, &n, context, .money_worries, fixed.fromBps(7000));
    if (context.listener_recent.new_job or context.speaker_recent.new_job) add(out, &n, context, .work, fixed.fromBps(6500));
    if (context.listener_recent.breakup) add(out, &n, context, .a_breakup, fixed.fromBps(7500));
    if (context.listener_recent.new_relationship) add(out, &n, context, .a_new_relationship, fixed.fromBps(6000));
    if (context.listener_recent.graduated or context.speaker_recent.graduated) add(out, &n, context, .pride_in_somebody, fixed.fromBps(7000));
    if (context.listener_recent.ill or context.speaker_recent.ill) add(out, &n, context, .health, fixed.fromBps(7500));
    if (context.listener_recent.moved or context.speaker_recent.moved) add(out, &n, context, .plans, fixed.fromBps(5000));
    if (context.speaker_recent.money_trouble) add(out, &n, context, .money_worries, fixed.fromBps(6500));

    // Where they are.
    switch (context.place_kind) {
        .work => {
            add(out, &n, context, .the_schedule, fixed.fromBps(6000));
            add(out, &n, context, .gossip, fixed.fromBps(4000));
            add(out, &n, context, .a_complaint_about_somebody, fixed.fromBps(3500));
        },
        .school => {
            add(out, &n, context, .school, fixed.fromBps(6500));
            add(out, &n, context, .gossip, fixed.fromBps(4500));
        },
        .hospital => add(out, &n, context, .health, fixed.fromBps(8000)),
        .bar, .party => {
            add(out, &n, context, .gossip, fixed.fromBps(5000));
            add(out, &n, context, .the_past, fixed.fromBps(4000));
        },
        .church => add(out, &n, context, .family_news, fixed.fromBps(4500)),
        .court => add(out, &n, context, .plans, fixed.fromBps(3000)),
        .airport => {
            // The reunion scene: a long gap, a strong memory, and a place
            // nobody expected.
            add(out, &n, context, .catching_up, fixed.fromBps(8500));
            add(out, &n, context, .the_past, fixed.fromBps(6000));
        },
        .home => {
            add(out, &n, context, .family_news, fixed.fromBps(3500));
            add(out, &n, context, .plans, fixed.fromBps(3000));
        },
        .shop, .street => {},
    }

    if (context.coworkers) add(out, &n, context, .the_schedule, fixed.fromBps(5000));

    // Kinship changes what is natural.
    switch (context.kinship) {
        .parent, .child => {
            add(out, &n, context, .advice_given, fixed.fromBps(4500));
            add(out, &n, context, .worry_about_somebody, fixed.fromBps(4000));
        },
        .sibling, .half_sibling => {
            add(out, &n, context, .the_past, fixed.fromBps(4500));
            add(out, &n, context, .a_complaint_about_somebody, fixed.fromBps(3000));
        },
        .grandparent, .grandchild => add(out, &n, context, .the_past, fixed.fromBps(5500)),
        .spouse => {
            add(out, &n, context, .a_shared_plan, fixed.fromBps(6000));
            add(out, &n, context, .money_worries, fixed.fromBps(4500));
        },
        else => {},
    }

    // How the speaker feels about the listener colours what they raise.
    if (context.sentiment < fixed.fromBps(3500)) {
        add(out, &n, context, .a_complaint_about_somebody, fixed.fromBps(3000));
    } else if (context.sentiment > fixed.fromBps(7000)) {
        add(out, &n, context, .pride_in_somebody, fixed.fromBps(3500));
    }

    return n;
}

/// The one to open with: the highest weight, with a seeded tiebreak so two
/// conversations with the same shape are not identical.
pub fn best(context: Context, seed: u64, subject: u64, tick: u64) Topic {
    var buffer: [max_topics]Weighted = undefined;
    const n = topicsFor(context, &buffer);
    if (n == 0) return .nothing_to_say;

    var chosen: usize = 0;
    var chosen_weight: Fx = -1;
    for (buffer[0..n], 0..) |entry, i| {
        const h = rng.stream(rng.derive(seed, subject, tick, .relation_response), @intCast(i));
        const jitter = rng.nudge(h, fixed.fromBps(600));
        const weight = entry.weight + jitter;
        if (weight > chosen_weight) {
            chosen_weight = weight;
            chosen = i;
        }
    }
    return buffer[chosen].topic;
}

pub fn markExhausted(exhausted: u64, topic: Topic) u64 {
    return exhausted | (@as(u64, 1) << @intCast(@intFromEnum(topic)));
}

const testing = std.testing;

test "every topic is named and has a stage" {
    inline for (0..Topic.count) |i| {
        const topic: Topic = @enumFromInt(i);
        try testing.expect(topic.label().len > 0);
        _ = topic.minimumStage();
    }
}

test "two strangers in a shop still have something to say" {
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(.{ .place_kind = .shop }, &out);
    try testing.expect(n >= 1);
    try testing.expect(best(.{ .place_kind = .shop }, 1, 1, 1) != .a_shared_memory);
}

test "a stranger cannot raise a shared memory" {
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(.{ .place_kind = .street, .strongest_memory = .{ .salience = fixed.one } }, &out);
    for (out[0..n]) |entry| {
        try testing.expect(!entry.topic.needsHistory());
    }
}

test "a child does not discuss a mortgage and an adult can" {
    const child_context: Context = .{
        .speaker_stage = .childhood,
        .listener_stage = .adulthood,
        .speaker_recent = .{ .money_trouble = true },
    };
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(child_context, &out);
    for (out[0..n]) |entry| try testing.expect(entry.topic != .money_worries);

    const adult_context: Context = .{
        .speaker_stage = .adulthood,
        .listener_stage = .adulthood,
        .speaker_recent = .{ .money_trouble = true },
    };
    const m = topicsFor(adult_context, &out);
    var saw_money = false;
    for (out[0..m]) |entry| {
        if (entry.topic == .money_worries) saw_money = true;
    }
    try testing.expect(saw_money);
}

test "the food at nine comes up at fifty" {
    // The exact arc the whole memory system exists for: a slight remembered
    // from childhood surfaces as a grievance decades later, and the current
    // state of the relationship decides whether it reads as a joke or not.
    const bitter: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(6000), .tension = fixed.fromBps(2000), .trust = fixed.fromBps(5000) },
        .strongest_memory = .{ .kind = .slight, .valence = fixed.fromBps(2500), .salience = fixed.fromBps(8000) },
        .sentiment = fixed.fromBps(3000),
        .place_kind = .home,
    };
    const topic = best(bitter, 42, 1, 1);
    try testing.expect(topic == .an_old_grievance or topic == .an_argument_resumed or topic == .a_complaint_about_somebody);

    // The same memory with a warm relationship is the past rather than a
    // grievance.
    const warm: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(9000), .tension = 0, .trust = fixed.fromBps(9000) },
        .strongest_memory = .{ .kind = .shared_joy, .valence = fixed.fromBps(8500), .salience = fixed.fromBps(8000) },
        .sentiment = fixed.fromBps(8000),
        .place_kind = .home,
    };
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(warm, &out);
    var saw_shared = false;
    for (out[0..n]) |entry| {
        if (entry.topic == .a_shared_memory) saw_shared = true;
    }
    try testing.expect(saw_shared);
}

test "unresolved tension pulls harder than anything else" {
    const tense: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(5000), .tension = fixed.one, .trust = fixed.fromBps(2000) },
        .place_kind = .home,
    };
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(tense, &out);
    var heaviest: Weighted = .{};
    for (out[0..n]) |entry| {
        if (entry.weight > heaviest.weight) heaviest = entry;
    }
    try testing.expect(heaviest.topic == .an_argument_resumed or heaviest.topic == .an_old_grievance);
}

test "a bereavement is what gets raised" {
    const context: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(7000) },
        .listener_recent = .{ .bereavement = true },
        .place_kind = .home,
    };
    try testing.expectEqual(Topic.a_death, best(context, 1, 1, 1));
}

test "a workplace raises the schedule and a hospital raises health" {
    const at_work: Context = .{ .place_kind = .work, .coworkers = true, .speaker_stage = .adulthood, .listener_stage = .adulthood };
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(at_work, &out);
    var saw_schedule = false;
    for (out[0..n]) |entry| {
        if (entry.topic == .the_schedule) saw_schedule = true;
    }
    try testing.expect(saw_schedule);

    const at_hospital: Context = .{ .place_kind = .hospital, .speaker_stage = .adulthood, .listener_stage = .adulthood };
    try testing.expectEqual(Topic.health, best(at_hospital, 1, 1, 1));
}

test "an exhausted topic is not raised again" {
    var context: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(7000) },
        .listener_recent = .{ .bereavement = true },
    };
    try testing.expectEqual(Topic.a_death, best(context, 1, 1, 1));
    context.exhausted = markExhausted(context.exhausted, .a_death);
    try testing.expect(best(context, 1, 1, 1) != .a_death);
}

test "selection is deterministic" {
    const context: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.fromBps(6000), .tension = fixed.fromBps(4000) },
        .place_kind = .home,
    };
    var tick: u64 = 0;
    while (tick < 50) : (tick += 1) {
        try testing.expectEqual(best(context, 7, 3, tick), best(context, 7, 3, tick));
    }
}

test "the topic set never overflows its buffer" {
    // Everything at once: a close sibling with tension, a strong memory, and
    // something recent on both sides.
    const loud: Context = .{
        .kinship = .sibling,
        .edge = .{ .kind = .family, .closeness = fixed.one, .tension = fixed.one, .trust = fixed.one, .obligation = fixed.one },
        .strongest_memory = .{ .valence = 0, .salience = fixed.one },
        .speaker_recent = .{ .lost_work = true, .bereavement = true, .ill = true, .moved = true, .money_trouble = true },
        .listener_recent = .{ .new_child = true, .breakup = true, .graduated = true, .new_relationship = true },
        .place_kind = .work,
        .coworkers = true,
    };
    var out: [max_topics]Weighted = undefined;
    const n = topicsFor(loud, &out);
    try testing.expectEqual(max_topics, n);
    for (out[0..n]) |entry| try testing.expect(entry.weight > 0);
}
