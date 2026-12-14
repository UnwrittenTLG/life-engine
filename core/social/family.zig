//! Kinship, answered from the parent links the store already holds. Bounded
//! depth, no allocation, and the one place in the engine that knows what a
//! cousin is.
const std = @import("std");
const store_mod = @import("../person/store.zig");
const Store = store_mod.Store;
const Id = store_mod.Id;

/// How far back a kinship question looks. Four generations covers everything a
/// player can name without a chart, and bounds the walk.
pub const max_depth: u32 = 4;

pub const Kinship = enum(u8) {
    unrelated = 0,
    self,
    parent,
    child,
    sibling,
    half_sibling,
    grandparent,
    grandchild,
    aunt_or_uncle,
    niece_or_nephew,
    cousin,
    great_grandparent,
    great_grandchild,
    spouse,
    in_law,

    pub fn label(k: Kinship) []const u8 {
        return switch (k) {
            .unrelated => "unrelated",
            .self => "self",
            .parent => "parent",
            .child => "child",
            .sibling => "sibling",
            .half_sibling => "half sibling",
            .grandparent => "grandparent",
            .grandchild => "grandchild",
            .aunt_or_uncle => "aunt or uncle",
            .niece_or_nephew => "niece or nephew",
            .cousin => "cousin",
            .great_grandparent => "great grandparent",
            .great_grandchild => "great grandchild",
            .spouse => "spouse",
            .in_law => "in law",
        };
    }
};

/// A person's ancestors to `max_depth`, with the generation each was found at.
/// Fixed size, so the walk allocates nothing.
pub const Ancestry = struct {
    pub const capacity: usize = 32;

    ids: [capacity]Id = @splat(store_mod.nobody),
    depth: [capacity]u8 = @splat(0),
    len: usize = 0,

    pub fn find(a: *const Ancestry, id: Id) ?u8 {
        for (a.ids[0..a.len], a.depth[0..a.len]) |candidate, d| {
            if (candidate == id) return d;
        }
        return null;
    }

    fn push(a: *Ancestry, id: Id, d: u8) void {
        if (a.len >= capacity) return;
        if (a.find(id) != null) return;
        a.ids[a.len] = id;
        a.depth[a.len] = d;
        a.len += 1;
    }
};

/// Collects ancestors breadth first. The frontier is the fixed array itself,
/// so there is no queue and no recursion.
pub fn ancestryOf(st: *const Store, id: Id) Ancestry {
    var out: Ancestry = .{};
    if (st.resolve(id) == null) return out;
    out.push(id, 0);

    var cursor: usize = 0;
    while (cursor < out.len) : (cursor += 1) {
        const d = out.depth[cursor];
        if (d >= max_depth) continue;
        const idx = st.resolve(out.ids[cursor]) orelse continue;
        const mother = st.mother[idx];
        const father = st.father[idx];
        if (mother != store_mod.nobody) out.push(mother, d + 1);
        if (father != store_mod.nobody) out.push(father, d + 1);
    }
    return out;
}

fn sharesAParent(st: *const Store, a: u32, b: u32) bool {
    const am = st.mother[a];
    const af = st.father[a];
    const bm = st.mother[b];
    const bf = st.father[b];
    if (am != store_mod.nobody and (am == bm or am == bf)) return true;
    if (af != store_mod.nobody and (af == bm or af == bf)) return true;
    return false;
}

fn sharesBothParents(st: *const Store, a: u32, b: u32) bool {
    const am = st.mother[a];
    const af = st.father[a];
    if (am == store_mod.nobody or af == store_mod.nobody) return false;
    return am == st.mother[b] and af == st.father[b];
}

fn isParentOf(st: *const Store, parent: Id, child: Id) bool {
    const c = st.resolve(child) orelse return false;
    return st.mother[c] == parent or st.father[c] == parent;
}

/// What `b` is to `a`, read in that direction: relation(child, grandmother) is
/// grandparent. Closest wins, so a half sibling who is also a cousin reads as
/// a half sibling.
pub fn relation(st: *const Store, a: Id, b: Id) Kinship {
    const blood = bloodRelation(st, a, b);
    if (blood != .unrelated) return blood;

    // Married into the family: a spouse of a blood relative, or the blood
    // relative of a spouse. Checked against blood only, never against another
    // in-law, because a chain of spouses has no end and following one is how
    // this function recursed until the stack ran out.
    const ia = st.resolve(a) orelse return .unrelated;
    const ib = st.resolve(b) orelse return .unrelated;
    const spouse_a = st.spouse[ia];
    const spouse_b = st.spouse[ib];
    if (spouse_a != store_mod.nobody and bloodRelation(st, spouse_a, b) != .unrelated) return .in_law;
    if (spouse_b != store_mod.nobody and bloodRelation(st, a, spouse_b) != .unrelated) return .in_law;
    if (spouse_a != store_mod.nobody and spouse_b != store_mod.nobody and
        bloodRelation(st, spouse_a, spouse_b) != .unrelated) return .in_law;
    return .unrelated;
}

/// Blood and marriage to this person only. Never recurses through anybody
/// else's spouse.
fn bloodRelation(st: *const Store, a: Id, b: Id) Kinship {
    if (a == store_mod.nobody or b == store_mod.nobody) return .unrelated;
    if (a == b) return .self;
    const ia = st.resolve(a) orelse return .unrelated;
    const ib = st.resolve(b) orelse return .unrelated;

    if (st.spouse[ia] == b) return .spouse;

    if (isParentOf(st, a, b)) return .child;
    if (isParentOf(st, b, a)) return .parent;

    if (sharesBothParents(st, ia, ib)) return .sibling;
    if (sharesAParent(st, ia, ib)) return .half_sibling;

    const anc_a = ancestryOf(st, a);
    const anc_b = ancestryOf(st, b);

    if (anc_a.find(b)) |d| {
        return switch (d) {
            2 => .grandparent,
            3 => .great_grandparent,
            else => .unrelated,
        };
    }
    if (anc_b.find(a)) |d| {
        return switch (d) {
            2 => .grandchild,
            3 => .great_grandchild,
            else => .unrelated,
        };
    }

    // A shared ancestor at differing depths is an aunt or uncle one way and a
    // niece or nephew the other; at equal depth it is a cousin.
    var best: ?Kinship = null;
    for (anc_a.ids[0..anc_a.len], anc_a.depth[0..anc_a.len]) |candidate, da| {
        if (anc_b.find(candidate)) |db| {
            if (da == 0 or db == 0) continue;
            // Whoever is nearer the shared ancestor is the elder of the two.
            const k: Kinship = if (da == db) .cousin else if (da > db) .aunt_or_uncle else .niece_or_nephew;
            if (best == null or @intFromEnum(k) < @intFromEnum(best.?)) best = k;
        }
    }
    if (best) |k| return k;
    return .unrelated;
}

/// Whether a romantic edge between these two is permissible at all. Blood
/// kinship inside the walk is refused, in the engine, failing closed.
pub fn romanceForbidden(st: *const Store, a: Id, b: Id) bool {
    return switch (relation(st, a, b)) {
        .unrelated, .in_law, .spouse => false,
        else => true,
    };
}

/// How many living descendants a person has, to a bounded depth. Walks the
/// intrusive child lists, so it costs the descendants and nothing else.
pub fn livingDescendants(st: *const Store, id: Id, depth: u32) u32 {
    if (depth == 0) return 0;
    var total: u32 = 0;
    var it = st.children(id);
    while (it.next()) |child| {
        if (st.isAlive(child)) total += 1;
        total += livingDescendants(st, child, depth - 1);
    }
    return total;
}

test "parents, children and siblings read both ways" {
    var st = try Store.init(std.testing.allocator, 32);
    defer st.deinit();

    const mother = try st.spawn(0);
    const father = try st.spawn(0);
    const first = try st.spawn(0);
    const second = try st.spawn(0);

    for ([_]Id{ first, second }) |child| {
        const ci = st.resolve(child).?;
        st.mother[ci] = mother;
        st.father[ci] = father;
        try st.addChild(mother, child);
        try st.addChild(father, child);
    }

    try std.testing.expectEqual(Kinship.child, relation(&st, mother, first));
    try std.testing.expectEqual(Kinship.parent, relation(&st, first, mother));
    try std.testing.expectEqual(Kinship.sibling, relation(&st, first, second));
    try std.testing.expectEqual(Kinship.self, relation(&st, first, first));
}

test "a half sibling is not a sibling" {
    var st = try Store.init(std.testing.allocator, 32);
    defer st.deinit();
    const mother = try st.spawn(0);
    const father_one = try st.spawn(0);
    const father_two = try st.spawn(0);
    const a = try st.spawn(0);
    const b = try st.spawn(0);

    st.mother[st.resolve(a).?] = mother;
    st.father[st.resolve(a).?] = father_one;
    st.mother[st.resolve(b).?] = mother;
    st.father[st.resolve(b).?] = father_two;

    try std.testing.expectEqual(Kinship.half_sibling, relation(&st, a, b));
}

test "grandparents, aunts and cousins resolve" {
    var st = try Store.init(std.testing.allocator, 64);
    defer st.deinit();

    const grandmother = try st.spawn(0);
    const grandfather = try st.spawn(0);
    const parent = try st.spawn(0);
    const aunt = try st.spawn(0);
    const child = try st.spawn(0);
    const cousin = try st.spawn(0);

    for ([_]Id{ parent, aunt }) |p| {
        const pi = st.resolve(p).?;
        st.mother[pi] = grandmother;
        st.father[pi] = grandfather;
        try st.addChild(grandmother, p);
    }
    st.mother[st.resolve(child).?] = parent;
    try st.addChild(parent, child);
    st.mother[st.resolve(cousin).?] = aunt;
    try st.addChild(aunt, cousin);

    try std.testing.expectEqual(Kinship.grandparent, relation(&st, child, grandmother));
    try std.testing.expectEqual(Kinship.grandchild, relation(&st, grandmother, child));
    try std.testing.expectEqual(Kinship.aunt_or_uncle, relation(&st, child, aunt));
    try std.testing.expectEqual(Kinship.niece_or_nephew, relation(&st, aunt, child));
    try std.testing.expectEqual(Kinship.cousin, relation(&st, child, cousin));
}

test "an in law is an in law and a chain of spouses is not a relation" {
    var st = try Store.init(std.testing.allocator, 32);
    defer st.deinit();

    const mother = try st.spawn(0);
    const sibling_one = try st.spawn(0);
    const sibling_two = try st.spawn(0);
    st.mother[st.resolve(sibling_one).?] = mother;
    st.mother[st.resolve(sibling_two).?] = mother;
    st.father[st.resolve(sibling_one).?] = mother;
    st.father[st.resolve(sibling_two).?] = mother;

    const spouse_of_one = try st.spawn(0);
    st.spouse[st.resolve(sibling_one).?] = spouse_of_one;
    st.spouse[st.resolve(spouse_of_one).?] = sibling_one;

    // Your sibling's husband is your in law.
    try std.testing.expectEqual(Kinship.in_law, relation(&st, sibling_two, spouse_of_one));

    // And his sibling's husband is nothing to you at all, which is the chain
    // that used to recurse until the stack ran out.
    const his_sibling = try st.spawn(0);
    const their_spouse = try st.spawn(0);
    st.spouse[st.resolve(his_sibling).?] = their_spouse;
    st.spouse[st.resolve(their_spouse).?] = his_sibling;
    try std.testing.expectEqual(Kinship.unrelated, relation(&st, sibling_two, their_spouse));
}

test "romance is refused between blood relatives and allowed otherwise" {
    var st = try Store.init(std.testing.allocator, 32);
    defer st.deinit();
    const mother = try st.spawn(0);
    const a = try st.spawn(0);
    const b = try st.spawn(0);
    const stranger = try st.spawn(0);
    st.mother[st.resolve(a).?] = mother;
    st.mother[st.resolve(b).?] = mother;
    st.father[st.resolve(a).?] = try st.spawn(0);
    st.father[st.resolve(b).?] = st.father[st.resolve(a).?];

    try std.testing.expect(romanceForbidden(&st, a, b));
    try std.testing.expect(romanceForbidden(&st, a, mother));
    try std.testing.expect(!romanceForbidden(&st, a, stranger));
}

test "the ancestry walk is bounded and finds no duplicates" {
    var st = try Store.init(std.testing.allocator, 64);
    defer st.deinit();

    // A chain ten deep, so the walk has to stop on its own.
    var previous = try st.spawn(0);
    var i: u32 = 0;
    while (i < 10) : (i += 1) {
        const next = try st.spawn(0);
        st.mother[st.resolve(next).?] = previous;
        previous = next;
    }
    const anc = ancestryOf(&st, previous);
    try std.testing.expect(anc.len <= max_depth + 1);
    var seen: usize = 0;
    for (anc.ids[0..anc.len]) |id| {
        var count: usize = 0;
        for (anc.ids[0..anc.len]) |other| {
            if (id == other) count += 1;
        }
        try std.testing.expectEqual(@as(usize, 1), count);
        seen += 1;
    }
    try std.testing.expect(seen > 1);
}

test "descendants are counted to a depth and only when living" {
    var st = try Store.init(std.testing.allocator, 32);
    defer st.deinit();
    const founder = try st.spawn(0);
    const child = try st.spawn(0);
    const grandchild = try st.spawn(0);
    try st.addChild(founder, child);
    try st.addChild(child, grandchild);

    try std.testing.expectEqual(@as(u32, 2), livingDescendants(&st, founder, 4));
    try std.testing.expectEqual(@as(u32, 1), livingDescendants(&st, founder, 1));
    st.bury(grandchild, 10, 1);
    try std.testing.expectEqual(@as(u32, 1), livingDescendants(&st, founder, 4));
}
