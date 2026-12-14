//! The words. The selector picks a topic, a register and a dialect; this is
//! what somebody actually says. Composed from authored fragments rather than
//! one table of whole sentences, so a few hundred written pieces produce tens
//! of thousands of lines, and nothing here allocates: the caller hands in the
//! buffer and gets back a slice of it.
const std = @import("std");
const topic_mod = @import("topic.zig");
const select = @import("select.zig");
const Topic = topic_mod.Topic;
const Register = select.Register;
const Dialect = select.Dialect;
const Line = select.Line;
const Stage = @import("../person/store.zig").Stage;

/// How many distinct variants each fragment table carries. Three is enough
/// that the same topic twice in an evening is not the same words twice.
pub const variants: u8 = 3;

/// What the line is about, in the speaker's own words. The subject clause,
/// written plainly, with the register and the dialect wrapped around it.
pub fn subject(topic: Topic, variant: u8) []const u8 {
    const v = variant % variants;
    return switch (topic) {
        .small_talk => switch (v) {
            0 => "it has been a week",
            1 => "nothing much, same as ever",
            else => "I was just passing",
        },
        .the_weather => switch (v) {
            0 => "the heat has not let up",
            1 => "it came down all morning",
            else => "the cold got in early this year",
        },
        .the_place_itself => switch (v) {
            0 => "this place has changed",
            1 => "they put something new up on the corner",
            else => "I grew up two streets from here",
        },
        .how_you_have_been => switch (v) {
            0 => "how have you been keeping",
            1 => "you look like you have been busy",
            else => "I have been meaning to ask how you are",
        },
        .work => switch (v) {
            0 => "work has been steady",
            1 => "they cut the hours again",
            else => "I have a new shift now",
        },
        .the_schedule => switch (v) {
            0 => "I am on until close",
            1 => "I swapped my Saturday",
            else => "the rota went up and I am on nights",
        },
        .money_worries => switch (v) {
            0 => "the rent went up again",
            1 => "I am short this month",
            else => "the car needs work I cannot pay for",
        },
        .school => switch (v) {
            0 => "the term is nearly over",
            1 => "I have an exam on Thursday",
            else => "the school called about the fees",
        },
        .a_shared_memory => switch (v) {
            0 => "I was thinking about that summer",
            1 => "you remember what we did that night",
            else => "that was the year everything happened at once",
        },
        .an_old_grievance => switch (v) {
            0 => "you never did say sorry for that",
            1 => "I have not forgotten what was said",
            else => "we never finished talking about it",
        },
        .an_apology => switch (v) {
            0 => "I was wrong and I know it",
            1 => "I should not have said what I said",
            else => "I have owed you this for a long time",
        },
        .a_favour_asked => switch (v) {
            0 => "I need to ask you something",
            1 => "could you cover me this once",
            else => "I would not ask if I had anybody else",
        },
        .a_favour_owed => switch (v) {
            0 => "I still owe you for last time",
            1 => "tell me what you need and it is done",
            else => "I have not forgotten what you did",
        },
        .advice_sought => switch (v) {
            0 => "what would you do in my place",
            1 => "I cannot see a way through this",
            else => "I need somebody to tell me straight",
        },
        .advice_given => switch (v) {
            0 => "take the hours while they are there",
            1 => "do not sign anything yet",
            else => "sleep on it before you decide",
        },
        .family_news => switch (v) {
            0 => "my sister is moving back",
            1 => "there is news at home",
            else => "my mother is not well",
        },
        .a_death => switch (v) {
            0 => "we lost somebody",
            1 => "the funeral is on Friday",
            else => "I still pick up the phone to call them",
        },
        .a_birth => switch (v) {
            0 => "the baby came early and is fine",
            1 => "we are having another",
            else => "she has her grandfather's hands",
        },
        .a_breakup => switch (v) {
            0 => "it is over, properly this time",
            1 => "we are done",
            else => "I moved my things out at the weekend",
        },
        .a_new_relationship => switch (v) {
            0 => "I have been seeing somebody",
            1 => "it is early but it is good",
            else => "I want you to meet them",
        },
        .plans => switch (v) {
            0 => "I am going to try for it",
            1 => "I put my name down",
            else => "next year is the year",
        },
        .a_shared_plan => switch (v) {
            0 => "we said we would do this together",
            1 => "are we still going through with it",
            else => "I held up my end",
        },
        .an_argument_resumed => switch (v) {
            0 => "we are back to this again",
            1 => "nothing has changed since last time",
            else => "say it to my face then",
        },
        .reconciliation => switch (v) {
            0 => "I do not want to carry this any more",
            1 => "can we leave it where it is",
            else => "you matter more to me than being right",
        },
        .catching_up => switch (v) {
            0 => "it has been too long",
            1 => "tell me everything I missed",
            else => "I kept meaning to call",
        },
        .gossip => switch (v) {
            0 => "you did not hear this from me",
            1 => "apparently it has been going on a while",
            else => "everybody knows except the one who should",
        },
        .a_complaint_about_somebody => switch (v) {
            0 => "he has done it again",
            1 => "I cannot work with them",
            else => "they said they would and they did not",
        },
        .pride_in_somebody => switch (v) {
            0 => "she did it, first in the family",
            1 => "I could not be prouder",
            else => "he worked for that, nobody gave it to him",
        },
        .worry_about_somebody => switch (v) {
            0 => "I am worried about him",
            1 => "she will not pick up",
            else => "something is wrong and nobody is saying it",
        },
        .health => switch (v) {
            0 => "the results came back",
            1 => "I have been putting off the appointment",
            else => "it is the same pain, only worse",
        },
        .the_future => switch (v) {
            0 => "I do not know where I will be in a year",
            1 => "I want more than this",
            else => "something has to give eventually",
        },
        .the_past => switch (v) {
            0 => "I think about who I was then",
            1 => "I would do most of it the same",
            else => "there is a lot I would take back",
        },
        .nothing_to_say => switch (v) {
            0 => "",
            1 => "",
            else => "",
        },
    };
}

/// What the register puts in front of it. The same news told warmly and told
/// sharply is two different conversations.
pub fn opener(register: Register, variant: u8) []const u8 {
    const v = variant % variants;
    return switch (register) {
        .plain => switch (v) {
            0 => "",
            1 => "So, ",
            else => "Anyway, ",
        },
        .warm => switch (v) {
            0 => "Listen, ",
            1 => "Hey, ",
            else => "Come here, ",
        },
        .blunt => switch (v) {
            0 => "Look, ",
            1 => "Right, ",
            else => "I will say it plain, ",
        },
        .guarded => switch (v) {
            0 => "Maybe this is nothing, but ",
            1 => "I do not want to make a thing of it, but ",
            else => "Between us, ",
        },
        .joking => switch (v) {
            0 => "You will love this, ",
            1 => "Do not laugh, ",
            else => "Picture it, ",
        },
        .formal => switch (v) {
            0 => "I wanted to let you know that ",
            1 => "If you have a moment, ",
            else => "For what it is worth, ",
        },
        .weary => switch (v) {
            0 => "Honestly, ",
            1 => "I am tired, and ",
            else => "You know what, ",
        },
        .sharp => switch (v) {
            0 => "No, ",
            1 => "Let us not pretend, ",
            else => "You know exactly why, ",
        },
    };
}

/// What the register leaves hanging at the end of it.
pub fn closer(register: Register, variant: u8) []const u8 {
    const v = variant % variants;
    return switch (register) {
        .plain => switch (v) {
            0 => ".",
            1 => ", that is all.",
            else => ".",
        },
        .warm => switch (v) {
            0 => ", you know that.",
            1 => ". I mean it.",
            else => ", and I am glad you are here.",
        },
        .blunt => switch (v) {
            0 => ". That is it.",
            1 => ", and that is the end of it.",
            else => ".",
        },
        .guarded => switch (v) {
            0 => ", I suppose.",
            1 => ". Forget I said anything.",
            else => ", maybe.",
        },
        .joking => switch (v) {
            0 => ", I swear.",
            1 => ". You cannot write this.",
            else => ", God help us.",
        },
        .formal => switch (v) {
            0 => ".",
            1 => ", if that suits you.",
            else => ". Thank you.",
        },
        .weary => switch (v) {
            0 => ". I am done talking about it.",
            1 => ", and I have nothing left for it.",
            else => ". That is where I am.",
        },
        .sharp => switch (v) {
            0 => ".",
            1 => ", and you know it.",
            else => ". Do not ask me again.",
        },
    };
}

/// Where somebody is from, as it lands in the words. A small layer, because a
/// dialect is a hundred small things and the engine only carries the ones that
/// change a sentence.
pub fn flavour(dialect: Dialect, variant: u8) []const u8 {
    const v = variant % variants;
    return switch (dialect) {
        .general => "",
        .northeast => switch (v) {
            0 => " I am telling you.",
            1 => "",
            else => " Whatever.",
        },
        .southern => switch (v) {
            0 => " Bless it.",
            1 => " I tell you what.",
            else => "",
        },
        .midwest => switch (v) {
            0 => " Anyhow.",
            1 => "",
            else => " You bet.",
        },
        .western => switch (v) {
            0 => "",
            1 => " It is what it is.",
            else => " For sure.",
        },
        .southwestern => switch (v) {
            0 => " No question.",
            1 => "",
            else => " Simple as that.",
        },
    };
}

/// How a child, a teenager and an old person say the same thing. Not a
/// different script, a different ending.
pub fn stageTint(stage: Stage, variant: u8) []const u8 {
    const v = variant % variants;
    return switch (stage) {
        .birth, .toddler, .childhood => "",
        .preteen => switch (v) {
            0 => "",
            1 => " I think.",
            else => " Probably.",
        },
        .teenager => switch (v) {
            0 => " Whatever.",
            1 => "",
            else => " I guess.",
        },
        .young_adult => switch (v) {
            0 => "",
            1 => " I am figuring it out.",
            else => "",
        },
        .adulthood => "",
        .middle_age => switch (v) {
            0 => "",
            1 => " At my age you learn.",
            else => "",
        },
        .senior, .old_age => switch (v) {
            0 => " I have seen it before.",
            1 => "",
            else => " Long time ago now.",
        },
        .ended => "",
    };
}

/// The whole line, written into the caller's buffer. Returns the slice that
/// holds it, which is empty only when there is genuinely nothing to say.
pub fn render(line: Line, out: []u8) []const u8 {
    const body = subject(line.topic, line.variant);
    if (body.len == 0) return out[0..0];

    var written: usize = 0;
    const pieces = [_][]const u8{
        opener(line.register, line.variant),
        body,
        closer(line.register, line.variant),
        flavour(line.dialect, line.variant),
        stageTint(line.stage, line.variant),
    };
    for (pieces) |piece| {
        if (written + piece.len > out.len) break;
        @memcpy(out[written..][0..piece.len], piece);
        written += piece.len;
    }
    // A sentence starts with a capital, whether the opener supplied one or the
    // subject clause did.
    if (written > 0 and out[0] >= 'a' and out[0] <= 'z') out[0] = out[0] - 32;
    return out[0..written];
}

/// The longest a rendered line can be, so a host can size one buffer once and
/// never check again.
pub const max_bytes: usize = 256;

const testing = std.testing;

test "every topic and register renders real words" {
    @setEvalBranchQuota(20000);
    var buffer: [max_bytes]u8 = undefined;
    for (0..Topic.count) |t| {
        const topic: Topic = @enumFromInt(@as(u8, @intCast(t)));
        for (0..Register.count) |r| {
            var variant: u8 = 0;
            while (variant < variants) : (variant += 1) {
                const line: Line = .{
                    .topic = topic,
                    .register = @enumFromInt(@as(u8, @intCast(r))),
                    .variant = variant,
                };
                const text = render(line, &buffer);
                if (topic == .nothing_to_say) {
                    try testing.expectEqual(@as(usize, 0), text.len);
                } else {
                    try testing.expect(text.len > 4);
                    try testing.expect(text[0] >= 'A' and text[0] <= 'Z');
                }
            }
        }
    }
}

test "the same topic twice is not the same words twice" {
    var a: [max_bytes]u8 = undefined;
    var b: [max_bytes]u8 = undefined;
    const first = render(.{ .topic = .money_worries, .register = .weary, .variant = 0 }, &a);
    const second = render(.{ .topic = .money_worries, .register = .weary, .variant = 1 }, &b);
    try testing.expect(!std.mem.eql(u8, first, second));
}

test "a register changes the line and not only the label" {
    var a: [max_bytes]u8 = undefined;
    var b: [max_bytes]u8 = undefined;
    const warm = render(.{ .topic = .a_death, .register = .warm }, &a);
    const sharp = render(.{ .topic = .a_death, .register = .sharp }, &b);
    try testing.expect(!std.mem.eql(u8, warm, sharp));
}

test "a line never runs past the buffer it was given" {
    var small: [8]u8 = undefined;
    const text = render(.{ .topic = .an_argument_resumed, .register = .blunt }, &small);
    try testing.expect(text.len <= small.len);
}

test "the longest line any combination can produce fits the published bound" {
    @setEvalBranchQuota(20000);
    var buffer: [max_bytes * 2]u8 = undefined;
    var longest: usize = 0;
    for (0..Topic.count) |t| {
        for (0..Register.count) |r| {
            for (0..Dialect.count) |d| {
                var variant: u8 = 0;
                while (variant < variants) : (variant += 1) {
                    const text = render(.{
                        .topic = @enumFromInt(@as(u8, @intCast(t))),
                        .register = @enumFromInt(@as(u8, @intCast(r))),
                        .dialect = @enumFromInt(@as(u8, @intCast(d))),
                        .stage = .old_age,
                        .variant = variant,
                    }, &buffer);
                    longest = @max(longest, text.len);
                }
            }
        }
    }
    try testing.expect(longest > 0);
    try testing.expect(longest <= max_bytes);
}
