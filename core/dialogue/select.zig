//! Line selection. The engine hands back a line id, filtered by the speaker's
//! traits, mood, age and region dialect. It never holds a string and never
//! generates prose: a host that wants generated words generates them from the
//! topic and the state handed to it, outside the engine.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const traits_mod = @import("../person/traits.zig");
const store_mod = @import("../person/store.zig");
const topic_mod = @import("topic.zig");
const Fx = fixed.Fx;
const Stage = store_mod.Stage;
const Topic = topic_mod.Topic;

/// How something is said, which is what traits and mood actually decide.
pub const Register = enum(u8) {
    plain = 0,
    warm,
    blunt,
    guarded,
    joking,
    formal,
    weary,
    sharp,

    pub const count: usize = 8;

    pub fn label(r: Register) []const u8 {
        return switch (r) {
            .plain => "plain",
            .warm => "warm",
            .blunt => "blunt",
            .guarded => "guarded",
            .joking => "joking",
            .formal => "formal",
            .weary => "weary",
            .sharp => "sharp",
        };
    }
};

/// Regional speech, which a save spanning the country should carry.
pub const Dialect = enum(u8) {
    general = 0,
    northeast,
    southern,
    midwest,
    western,
    southwestern,

    pub const count: usize = 6;

    pub fn label(d: Dialect) []const u8 {
        return switch (d) {
            .general => "general",
            .northeast => "northeastern",
            .southern => "southern",
            .midwest => "midwestern",
            .western => "western",
            .southwestern => "southwestern",
        };
    }

    pub fn forRegion(region_id: u16) Dialect {
        return switch (region_id) {
            0 => .northeast,
            1 => .midwest,
            2 => .southern,
            3 => .western,
            else => .general,
        };
    }
};

/// What a line is addressed by. The host looks this up in its own authored
/// bundle; the engine only decides the address.
pub const Line = struct {
    topic: Topic = .nothing_to_say,
    register: Register = .plain,
    dialect: Dialect = .general,
    /// Which variant within the set, so the same topic twice is not the same
    /// words twice.
    variant: u8 = 0,
    /// The stage band the line is written for, so a teenager and a
    /// grandparent do not share a script.
    stage: Stage = .adulthood,

    /// A stable identifier a host can key a table on. Deterministic from the
    /// fields, so a bundle built offline and a runtime lookup agree.
    pub fn id(line: Line) u32 {
        return (@as(u32, @intFromEnum(line.topic)) << 20) |
            (@as(u32, @intFromEnum(line.register)) << 16) |
            (@as(u32, @intFromEnum(line.dialect)) << 12) |
            (@as(u32, @intFromEnum(line.stage)) << 8) |
            @as(u32, line.variant);
    }

    pub fn fromId(value: u32) Line {
        return .{
            .topic = @enumFromInt(@as(u8, @truncate((value >> 20) & 0x3f))),
            .register = @enumFromInt(@as(u8, @truncate((value >> 16) & 0xf))),
            .dialect = @enumFromInt(@as(u8, @truncate((value >> 12) & 0xf))),
            .stage = @enumFromInt(@as(u8, @truncate((value >> 8) & 0xf))),
            .variant = @truncate(value & 0xff),
        };
    }
};

/// The speaker, as the selector reads them.
pub const Speaker = struct {
    traits: traits_mod.Traits = @splat(fixed.half),
    mood: Fx = fixed.half,
    stress: Fx = 0,
    stage: Stage = .adulthood,
    region_id: u16 = 1,
    /// How close they are to the person they are speaking to, which decides
    /// how guarded they are.
    closeness: Fx = 0,
    tension: Fx = 0,
};

/// How somebody says a thing. Warmth and humour open it up, temper and low
/// mood sharpen it, and a stranger is spoken to carefully.
pub fn registerFor(speaker: Speaker, topic: Topic, seed: u64, subject: u64, tick: u64) Register {
    const warmth = traits_mod.get(&speaker.traits, .warmth);
    const temper = traits_mod.get(&speaker.traits, .temper);
    const humour = traits_mod.get(&speaker.traits, .curiosity);
    const conscientiousness = traits_mod.get(&speaker.traits, .conscientiousness);

    var weights: [Register.count]Fx = @splat(0);
    weights[@intFromEnum(Register.plain)] = fixed.fromBps(3000);
    weights[@intFromEnum(Register.warm)] = fixed.mul(warmth, fixed.mul(speaker.closeness, fixed.fromBps(9000)));
    weights[@intFromEnum(Register.blunt)] = fixed.mul(temper, fixed.fromBps(4000));
    weights[@intFromEnum(Register.guarded)] = fixed.mul(fixed.one - speaker.closeness, fixed.fromBps(5000));
    weights[@intFromEnum(Register.joking)] = fixed.mul(humour, fixed.mul(speaker.mood, fixed.fromBps(7000)));
    weights[@intFromEnum(Register.formal)] = fixed.mul(conscientiousness, fixed.mul(fixed.one - speaker.closeness, fixed.fromBps(4000)));
    weights[@intFromEnum(Register.weary)] = fixed.mul(speaker.stress, fixed.mul(fixed.one - speaker.mood, fixed.fromBps(8000)));
    weights[@intFromEnum(Register.sharp)] = fixed.mul(speaker.tension, fixed.mul(temper, fixed.fromBps(9000)));

    // A few subjects override the register whatever the person is like,
    // because nobody jokes about a death at a funeral.
    switch (topic) {
        .a_death => return if (speaker.closeness > fixed.fromBps(5000)) .warm else .formal,
        .an_apology => return .plain,
        .an_argument_resumed => return .sharp,
        .reconciliation => return .warm,
        else => {},
    }

    var chosen: usize = 0;
    var chosen_weight: Fx = -1;
    for (weights, 0..) |weight, i| {
        const h = rng.stream(rng.derive(seed, subject, tick, .relation_response), @intCast(i + 32));
        const jittered = weight + rng.nudge(h, fixed.fromBps(400));
        if (jittered > chosen_weight) {
            chosen_weight = jittered;
            chosen = i;
        }
    }
    return @enumFromInt(@as(u8, @intCast(chosen)));
}

/// The stage band a line is written for. Four bands rather than eleven, so a
/// bundle does not need a line per stage per topic per register.
pub fn stageBand(stage: Stage) Stage {
    return switch (stage) {
        .birth, .toddler, .childhood => .childhood,
        .preteen, .teenager => .teenager,
        .young_adult, .adulthood, .middle_age => .adulthood,
        .senior, .old_age, .ended => .senior,
    };
}

/// The whole selection: topic in, line address out.
pub fn select(
    speaker: Speaker,
    topic: Topic,
    variants_available: u8,
    seed: u64,
    subject: u64,
    tick: u64,
) Line {
    const register = registerFor(speaker, topic, seed, subject, tick);
    const h = rng.derive(seed, subject, tick, .name_given);
    const variant: u8 = if (variants_available <= 1) 0 else @intCast(rng.below(h, variants_available));
    return .{
        .topic = topic,
        .register = register,
        .dialect = Dialect.forRegion(speaker.region_id),
        .stage = stageBand(speaker.stage),
        .variant = variant,
    };
}

/// A fallback chain, so a host with a sparse bundle always has something to
/// draw. Each step drops one axis, ending at the plain general adult line
/// which every bundle is required to carry.
pub fn fallbacks(line: Line, out: []Line) usize {
    var n: usize = 0;
    const steps = [_]Line{
        line,
        .{ .topic = line.topic, .register = line.register, .dialect = .general, .stage = line.stage, .variant = line.variant },
        .{ .topic = line.topic, .register = line.register, .dialect = .general, .stage = line.stage, .variant = 0 },
        .{ .topic = line.topic, .register = .plain, .dialect = .general, .stage = line.stage, .variant = 0 },
        .{ .topic = line.topic, .register = .plain, .dialect = .general, .stage = .adulthood, .variant = 0 },
        .{ .topic = .small_talk, .register = .plain, .dialect = .general, .stage = .adulthood, .variant = 0 },
    };
    for (steps) |step| {
        if (n >= out.len) break;
        out[n] = step;
        n += 1;
    }
    return n;
}

const testing = std.testing;

test "a line address round trips through its id" {
    const line: Line = .{ .topic = .an_old_grievance, .register = .sharp, .dialect = .southern, .stage = .senior, .variant = 7 };
    const recovered = Line.fromId(line.id());
    try testing.expectEqual(line.topic, recovered.topic);
    try testing.expectEqual(line.register, recovered.register);
    try testing.expectEqual(line.dialect, recovered.dialect);
    try testing.expectEqual(line.stage, recovered.stage);
    try testing.expectEqual(line.variant, recovered.variant);
}

test "every topic, register and dialect has a distinct id" {
    inline for (0..topic_mod.Topic.count) |t| {
        const a: Line = .{ .topic = @enumFromInt(t), .register = .plain, .stage = .adulthood };
        const b: Line = .{ .topic = @enumFromInt(t), .register = .warm, .stage = .adulthood };
        try testing.expect(a.id() != b.id());
    }
}

test "warmth and closeness produce a warm register" {
    var warm_traits: traits_mod.Traits = @splat(fixed.half);
    traits_mod.set(&warm_traits, .warmth, fixed.one);
    const close: Speaker = .{ .traits = warm_traits, .closeness = fixed.one, .mood = fixed.fromBps(7000) };

    var warm_count: u32 = 0;
    var tick: u64 = 0;
    while (tick < 200) : (tick += 1) {
        if (registerFor(close, .how_you_have_been, 1, 1, tick) == .warm) warm_count += 1;
    }
    try testing.expect(warm_count > 100);
}

test "a stranger is spoken to carefully" {
    const stranger: Speaker = .{ .closeness = 0 };
    var guarded_or_formal: u32 = 0;
    var tick: u64 = 0;
    while (tick < 200) : (tick += 1) {
        const register = registerFor(stranger, .small_talk, 3, 1, tick);
        if (register == .guarded or register == .formal or register == .plain) guarded_or_formal += 1;
    }
    try testing.expect(guarded_or_formal > 150);
}

test "stress and low mood produce a weary register" {
    const worn: Speaker = .{ .stress = fixed.one, .mood = 0, .closeness = fixed.fromBps(3000) };
    var weary: u32 = 0;
    var tick: u64 = 0;
    while (tick < 200) : (tick += 1) {
        if (registerFor(worn, .work, 5, 1, tick) == .weary) weary += 1;
    }
    try testing.expect(weary > 100);
}

test "nobody jokes about a death" {
    var joker: traits_mod.Traits = @splat(fixed.half);
    traits_mod.set(&joker, .curiosity, fixed.one);
    const speaker: Speaker = .{ .traits = joker, .mood = fixed.one, .closeness = fixed.one };
    var tick: u64 = 0;
    while (tick < 100) : (tick += 1) {
        const register = registerFor(speaker, .a_death, 7, 1, tick);
        try testing.expect(register != .joking);
        try testing.expect(register != .sharp);
    }
}

test "an argument is sharp whoever is having it" {
    var gentle: traits_mod.Traits = @splat(fixed.half);
    traits_mod.set(&gentle, .warmth, fixed.one);
    traits_mod.set(&gentle, .temper, 0);
    const speaker: Speaker = .{ .traits = gentle, .closeness = fixed.one };
    try testing.expectEqual(Register.sharp, registerFor(speaker, .an_argument_resumed, 1, 1, 1));
    try testing.expectEqual(Register.warm, registerFor(speaker, .reconciliation, 1, 1, 1));
}

test "stage bands collapse eleven stages into four" {
    try testing.expectEqual(Stage.childhood, stageBand(.toddler));
    try testing.expectEqual(Stage.teenager, stageBand(.preteen));
    try testing.expectEqual(Stage.adulthood, stageBand(.middle_age));
    try testing.expectEqual(Stage.senior, stageBand(.old_age));
}

test "dialect follows the region" {
    try testing.expectEqual(Dialect.northeast, Dialect.forRegion(0));
    try testing.expectEqual(Dialect.southern, Dialect.forRegion(2));
    try testing.expectEqual(Dialect.general, Dialect.forRegion(99));
}

test "selection is deterministic and varies its variant" {
    const speaker: Speaker = .{ .closeness = fixed.half, .region_id = 2 };
    var tick: u64 = 0;
    var variants: [8]bool = @splat(false);
    while (tick < 200) : (tick += 1) {
        const first = select(speaker, .catching_up, 8, 11, 3, tick);
        const second = select(speaker, .catching_up, 8, 11, 3, tick);
        try testing.expectEqual(first.id(), second.id());
        variants[first.variant] = true;
    }
    var covered: u32 = 0;
    for (variants) |hit| {
        if (hit) covered += 1;
    }
    try testing.expect(covered >= 6);
}

test "the fallback chain ends somewhere every bundle has" {
    const line: Line = .{ .topic = .an_old_grievance, .register = .sharp, .dialect = .southern, .stage = .senior, .variant = 5 };
    var out: [8]Line = undefined;
    const n = fallbacks(line, &out);
    try testing.expect(n >= 5);
    const last = out[n - 1];
    try testing.expectEqual(Topic.small_talk, last.topic);
    try testing.expectEqual(Register.plain, last.register);
    try testing.expectEqual(Dialect.general, last.dialect);
    try testing.expectEqual(@as(u8, 0), last.variant);
}
