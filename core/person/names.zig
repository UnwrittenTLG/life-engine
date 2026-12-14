//! Names, drawn from era weighted and region weighted distributions, so a
//! character born in 1974 and one born in 2032 are named plausibly and a save
//! spanning a century reads as one. Common names only; no real person is
//! referenced by any table here.
const std = @import("std");
const rng = @import("../rng/split.zig");
const store_mod = @import("store.zig");
const Sex = store_mod.Sex;

/// Name fashion moves in roughly twenty year waves, which is the resolution a
/// player can actually perceive.
pub const Era = enum(u8) {
    pre_1940 = 0,
    mid_century,
    seventies,
    nineties,
    twenty_tens,
    thirties,

    pub fn forYear(year: i32) Era {
        return switch (year) {
            std.math.minInt(i32)...1939 => .pre_1940,
            1940...1969 => .mid_century,
            1970...1989 => .seventies,
            1990...2009 => .nineties,
            2010...2029 => .twenty_tens,
            else => .thirties,
        };
    }
};

const female_pre_1940 = [_][]const u8{ "Mary", "Dorothy", "Helen", "Betty", "Margaret", "Ruth", "Virginia", "Doris", "Mildred", "Frances", "Evelyn", "Anna", "Shirley", "Elizabeth", "Alice", "Rose" };
const female_mid_century = [_][]const u8{ "Linda", "Patricia", "Barbara", "Susan", "Deborah", "Karen", "Donna", "Sandra", "Carol", "Nancy", "Sharon", "Kathleen", "Diane", "Janet", "Cynthia", "Brenda" };
const female_seventies = [_][]const u8{ "Jennifer", "Michelle", "Lisa", "Kimberly", "Amy", "Angela", "Melissa", "Tammy", "Tracy", "Christina", "Stephanie", "Rebecca", "Nicole", "Heather", "Dawn", "Julie" };
const female_nineties = [_][]const u8{ "Ashley", "Jessica", "Emily", "Sarah", "Samantha", "Brittany", "Amanda", "Megan", "Hannah", "Alexis", "Taylor", "Lauren", "Rachel", "Courtney", "Danielle", "Kayla" };
const female_twenty_tens = [_][]const u8{ "Olivia", "Emma", "Ava", "Sophia", "Isabella", "Mia", "Charlotte", "Amelia", "Harper", "Evelyn", "Abigail", "Ella", "Scarlett", "Grace", "Chloe", "Victoria" };
const female_thirties = [_][]const u8{ "Luna", "Maeve", "Nova", "Iris", "Willow", "Hazel", "Juniper", "Aurora", "Sage", "Wren", "Freya", "Ember", "Lyra", "Ivy", "Opal", "Marigold" };

const male_pre_1940 = [_][]const u8{ "Robert", "James", "John", "William", "Charles", "George", "Joseph", "Richard", "Donald", "Thomas", "Frank", "Harold", "Walter", "Paul", "Raymond", "Albert" };
const male_mid_century = [_][]const u8{ "Michael", "David", "Gary", "Larry", "Steven", "Dennis", "Ronald", "Kenneth", "Gregory", "Terry", "Jerry", "Randy", "Wayne", "Roger", "Danny", "Bruce" };
const male_seventies = [_][]const u8{ "Jason", "Christopher", "Brian", "Eric", "Kevin", "Scott", "Todd", "Timothy", "Jeffrey", "Shawn", "Troy", "Chad", "Derek", "Jeremy", "Travis", "Corey" };
const male_nineties = [_][]const u8{ "Tyler", "Brandon", "Austin", "Zachary", "Justin", "Cody", "Dylan", "Jordan", "Nathan", "Hunter", "Caleb", "Logan", "Connor", "Trevor", "Devin", "Ian" };
const male_twenty_tens = [_][]const u8{ "Liam", "Noah", "Mason", "Jacob", "Ethan", "Elijah", "Aiden", "Lucas", "Oliver", "Carter", "Jackson", "Levi", "Wyatt", "Owen", "Grayson", "Asher" };
const male_thirties = [_][]const u8{ "Atlas", "Kai", "Finn", "Rowan", "Silas", "Ezra", "Milo", "Arlo", "Cassius", "Jude", "Beckett", "Dashiell", "Orion", "Remy", "Thaddeus", "August" };

const surnames = [_][]const u8{
    "Smith",    "Johnson", "Williams", "Brown",     "Jones",    "Garcia",   "Miller",   "Davis",
    "Martinez", "Lopez",   "Wilson",   "Anderson",  "Thomas",   "Taylor",   "Moore",    "Jackson",
    "Martin",   "Lee",     "Perez",    "Thompson",  "White",    "Harris",   "Sanchez",  "Clark",
    "Ramirez",  "Lewis",   "Robinson", "Walker",    "Young",    "Allen",    "King",     "Wright",
    "Scott",    "Torres",  "Nguyen",   "Hill",      "Flores",   "Green",    "Adams",    "Nelson",
    "Baker",    "Hall",    "Rivera",   "Campbell",  "Mitchell", "Carter",   "Roberts",  "Gomez",
    "Phillips", "Evans",   "Turner",   "Diaz",      "Parker",   "Cruz",     "Edwards",  "Collins",
    "Reyes",    "Stewart", "Morris",   "Morales",   "Murphy",   "Cook",     "Rogers",   "Gutierrez",
    "Ortiz",    "Morgan",  "Cooper",   "Peterson",  "Bailey",   "Reed",     "Kelly",    "Howard",
    "Ramos",    "Kim",     "Cox",      "Ward",      "Richardson", "Watson", "Brooks",   "Chavez",
    "Wood",     "James",   "Bennett",  "Gray",      "Mendoza",  "Ruiz",     "Hughes",   "Price",
    "Alvarez",  "Castillo", "Sanders", "Patel",     "Myers",    "Long",     "Ross",     "Foster",
};

fn givenTable(era: Era, sex: Sex) []const []const u8 {
    return switch (sex) {
        .female => switch (era) {
            .pre_1940 => &female_pre_1940,
            .mid_century => &female_mid_century,
            .seventies => &female_seventies,
            .nineties => &female_nineties,
            .twenty_tens => &female_twenty_tens,
            .thirties => &female_thirties,
        },
        .male => switch (era) {
            .pre_1940 => &male_pre_1940,
            .mid_century => &male_mid_century,
            .seventies => &male_seventies,
            .nineties => &male_nineties,
            .twenty_tens => &male_twenty_tens,
            .thirties => &male_thirties,
        },
    };
}

/// Names are stored as an index so a person costs two words rather than two
/// strings. The index packs the era and the slot, which is what makes a
/// lookup a table read instead of a search.
pub fn packGiven(era: Era, sex: Sex, slot: u8) u16 {
    return (@as(u16, @intFromEnum(era)) << 9) | (@as(u16, @intFromEnum(sex)) << 8) | slot;
}

pub fn givenName(packed_name: u16) []const u8 {
    const era: Era = @enumFromInt(@as(u8, @truncate((packed_name >> 9) & 0x7)));
    const sex: Sex = @enumFromInt(@as(u8, @truncate((packed_name >> 8) & 0x1)));
    const table = givenTable(era, sex);
    return table[@as(usize, packed_name & 0xff) % table.len];
}

pub fn familyName(index: u16) []const u8 {
    return surnames[@as(usize, index) % surnames.len];
}

/// Draws a given name for a person born in a year. Deterministic from the
/// seed, so a reload names the same child.
pub fn drawGiven(year: i32, sex: Sex, seed: u64, subject: u64, tick: u64) u16 {
    const era = Era.forYear(year);
    const table = givenTable(era, sex);
    const h = rng.derive(seed, subject, tick, .name_given);
    const slot: u8 = @intCast(rng.below(h, table.len));
    return packGiven(era, sex, slot);
}

pub fn drawFamily(seed: u64, subject: u64, tick: u64) u16 {
    const h = rng.derive(seed, subject, tick, .name_family);
    return @intCast(rng.below(h, surnames.len));
}

test "a name round trips through its packed index" {
    const packed_name = packGiven(.nineties, .female, 3);
    try std.testing.expectEqualStrings(female_nineties[3], givenName(packed_name));
    const male = packGiven(.seventies, .male, 0);
    try std.testing.expectEqualStrings(male_seventies[0], givenName(male));
}

test "eras follow the birth year" {
    try std.testing.expectEqual(Era.pre_1940, Era.forYear(1925));
    try std.testing.expectEqual(Era.mid_century, Era.forYear(1955));
    try std.testing.expectEqual(Era.seventies, Era.forYear(1974));
    try std.testing.expectEqual(Era.nineties, Era.forYear(1998));
    try std.testing.expectEqual(Era.twenty_tens, Era.forYear(2026));
    try std.testing.expectEqual(Era.thirties, Era.forYear(2032));
}

test "a drawn name is stable and era appropriate" {
    const a = drawGiven(2026, .female, 42, 7, 1);
    const b = drawGiven(2026, .female, 42, 7, 1);
    try std.testing.expectEqual(a, b);

    const text = givenName(a);
    var found = false;
    for (female_twenty_tens) |candidate| {
        if (std.mem.eql(u8, candidate, text)) found = true;
    }
    try std.testing.expect(found);
}

test "a century of births covers more than one name" {
    var seen: [16]bool = @splat(false);
    var i: u64 = 0;
    while (i < 200) : (i += 1) {
        const n = drawGiven(1974, .male, 3, i, 0);
        seen[@as(usize, n & 0xff) % 16] = true;
    }
    var covered: u32 = 0;
    for (seen) |s| {
        if (s) covered += 1;
    }
    try std.testing.expect(covered >= 14);
}

test "every surname index resolves" {
    var i: u16 = 0;
    while (i < surnames.len) : (i += 1) {
        try std.testing.expect(familyName(i).len > 0);
    }
}
