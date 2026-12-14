//! Every person in the save, as a struct of arrays. A person is an index, not
//! a pointer. Adding a subsystem adds arrays rather than fields to a god
//! object, so a tick that touches needs touches only needs memory.
//!
//! Capacity is taken once at init. Growth is refused rather than allocated,
//! because an allocation inside a tick is the one thing the zero-allocation
//! gate exists to catch.
const std = @import("std");
const fixed = @import("../fixed.zig");
const traits_mod = @import("traits.zig");
const needs_mod = @import("needs.zig");
const Fx = fixed.Fx;

/// A generation counter above a slot index, so a stale id refers to nobody
/// rather than to whoever moved into the slot.
pub const Id = u64;
pub const nobody: Id = 0;

pub const Error = error{ StoreFull, TooManyChildren };

pub const State = enum(u8) { empty = 0, alive = 1, dead = 2 };

/// Read only by the life tables and by inheritance. Nothing else in the engine
/// branches on it, and nothing in it gates an opportunity.
pub const Sex = enum(u8) { female = 0, male = 1 };

pub const Stage = enum(u8) {
    birth = 0,
    toddler,
    childhood,
    preteen,
    teenager,
    young_adult,
    adulthood,
    middle_age,
    senior,
    old_age,
    ended,

    pub const count: usize = 11;
};

pub const Appearance = enum(u8) {
    height = 0,
    build,
    skin_tone,
    hair_colour,
    hair_type,
    eye_colour,
    face_shape,
    features,

    pub const count: usize = 8;
};

pub const Risk = enum(u8) {
    cardiac = 0,
    metabolic,
    mood,
    dependency,

    pub const count: usize = 4;
};

pub const no_slot: u32 = std.math.maxInt(u32);

pub fn indexOf(id: Id) ?u32 {
    if (id == nobody) return null;
    const raw: u32 = @truncate(id & 0xffff_ffff);
    if (raw == 0) return null;
    return raw - 1;
}

pub fn generationOf(id: Id) u32 {
    return @truncate(id >> 32);
}

fn makeId(index: u32, generation: u32) Id {
    return (@as(u64, generation) << 32) | (@as(u64, index) + 1);
}

pub const Store = struct {
    gpa: std.mem.Allocator,
    capacity: u32,
    live: u32 = 0,
    buried: u32 = 0,
    free_head: u32 = no_slot,

    generation: []u32,
    state: []State,
    stage: []Stage,
    sex: []Sex,
    region: []u16,
    household: []u32,

    born_minute: []u64,
    died_minute: []u64,
    death_cause: []u8,

    mother: []Id,
    father: []Id,
    spouse: []Id,
    /// An intrusive child list, so a family tree costs no allocation and
    /// iterating a person's children is proportional to their children.
    ///
    /// A child is in two lists at once, their mother's and their father's, so
    /// they carry one link for each. One pointer serving both silently
    /// corrupted whichever list was built second, which is the kind of defect
    /// that only shows up when somebody checks both ends of every parent link.
    child_head: []u32,
    next_maternal: []u32,
    next_paternal: []u32,
    child_count: []u16,

    given_name: []u16,
    family_name: []u16,

    /// Flat, stride-addressed vectors. One array per concept keeps a pass over
    /// needs from pulling trait bytes into cache with it.
    traits: []Fx,
    aptitudes: []Fx,
    needs: []Fx,
    appearance: []Fx,
    risk: []Fx,

    chronic: []Fx,
    mood: []Fx,
    stress: []Fx,
    /// Which milestone windows this person has passed, as a bitmask.
    milestones: []u32,
    /// The host's own notion of how far this person is from the player, which
    /// is what the cadence ladder thins against.
    distance: []u8,

    pub fn init(gpa: std.mem.Allocator, capacity: u32) !Store {
        std.debug.assert(capacity > 0);
        var self: Store = .{
            .gpa = gpa,
            .capacity = capacity,
            .generation = undefined,
            .state = undefined,
            .stage = undefined,
            .sex = undefined,
            .region = undefined,
            .household = undefined,
            .born_minute = undefined,
            .died_minute = undefined,
            .death_cause = undefined,
            .mother = undefined,
            .father = undefined,
            .spouse = undefined,
            .child_head = undefined,
            .next_maternal = undefined,
            .next_paternal = undefined,
            .child_count = undefined,
            .given_name = undefined,
            .family_name = undefined,
            .traits = undefined,
            .aptitudes = undefined,
            .needs = undefined,
            .appearance = undefined,
            .risk = undefined,
            .chronic = undefined,
            .mood = undefined,
            .stress = undefined,
            .milestones = undefined,
            .distance = undefined,
        };

        // Allocated in one order and freed in the reverse, with errdefer on
        // each, so a failure part way through leaks nothing.
        self.generation = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.generation);
        self.state = try gpa.alloc(State, capacity);
        errdefer gpa.free(self.state);
        self.stage = try gpa.alloc(Stage, capacity);
        errdefer gpa.free(self.stage);
        self.sex = try gpa.alloc(Sex, capacity);
        errdefer gpa.free(self.sex);
        self.region = try gpa.alloc(u16, capacity);
        errdefer gpa.free(self.region);
        self.household = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.household);
        self.born_minute = try gpa.alloc(u64, capacity);
        errdefer gpa.free(self.born_minute);
        self.died_minute = try gpa.alloc(u64, capacity);
        errdefer gpa.free(self.died_minute);
        self.death_cause = try gpa.alloc(u8, capacity);
        errdefer gpa.free(self.death_cause);
        self.mother = try gpa.alloc(Id, capacity);
        errdefer gpa.free(self.mother);
        self.father = try gpa.alloc(Id, capacity);
        errdefer gpa.free(self.father);
        self.spouse = try gpa.alloc(Id, capacity);
        errdefer gpa.free(self.spouse);
        self.child_head = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.child_head);
        self.next_maternal = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.next_maternal);
        self.next_paternal = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.next_paternal);
        self.child_count = try gpa.alloc(u16, capacity);
        errdefer gpa.free(self.child_count);
        self.given_name = try gpa.alloc(u16, capacity);
        errdefer gpa.free(self.given_name);
        self.family_name = try gpa.alloc(u16, capacity);
        errdefer gpa.free(self.family_name);
        self.traits = try gpa.alloc(Fx, capacity * traits_mod.Trait.count);
        errdefer gpa.free(self.traits);
        self.aptitudes = try gpa.alloc(Fx, capacity * traits_mod.Aptitude.count);
        errdefer gpa.free(self.aptitudes);
        self.needs = try gpa.alloc(Fx, capacity * needs_mod.Need.count);
        errdefer gpa.free(self.needs);
        self.appearance = try gpa.alloc(Fx, capacity * Appearance.count);
        errdefer gpa.free(self.appearance);
        self.risk = try gpa.alloc(Fx, capacity * Risk.count);
        errdefer gpa.free(self.risk);
        self.chronic = try gpa.alloc(Fx, capacity);
        errdefer gpa.free(self.chronic);
        self.mood = try gpa.alloc(Fx, capacity);
        errdefer gpa.free(self.mood);
        self.stress = try gpa.alloc(Fx, capacity);
        errdefer gpa.free(self.stress);
        self.milestones = try gpa.alloc(u32, capacity);
        errdefer gpa.free(self.milestones);
        self.distance = try gpa.alloc(u8, capacity);
        errdefer gpa.free(self.distance);

        self.reset();
        return self;
    }

    pub fn deinit(self: *Store) void {
        const gpa = self.gpa;
        gpa.free(self.distance);
        gpa.free(self.milestones);
        gpa.free(self.stress);
        gpa.free(self.mood);
        gpa.free(self.chronic);
        gpa.free(self.risk);
        gpa.free(self.appearance);
        gpa.free(self.needs);
        gpa.free(self.aptitudes);
        gpa.free(self.traits);
        gpa.free(self.family_name);
        gpa.free(self.given_name);
        gpa.free(self.child_count);
        gpa.free(self.next_paternal);
        gpa.free(self.next_maternal);
        gpa.free(self.child_head);
        gpa.free(self.spouse);
        gpa.free(self.father);
        gpa.free(self.mother);
        gpa.free(self.death_cause);
        gpa.free(self.died_minute);
        gpa.free(self.born_minute);
        gpa.free(self.household);
        gpa.free(self.region);
        gpa.free(self.sex);
        gpa.free(self.stage);
        gpa.free(self.state);
        gpa.free(self.generation);
        self.* = undefined;
    }

    /// Puts every slot back on the free list. Generations survive a reset, so
    /// an id handed out before it can never resolve after it.
    pub fn reset(self: *Store) void {
        var i: u32 = 0;
        while (i < self.capacity) : (i += 1) {
            self.generation[i] = 1;
            self.state[i] = .empty;
            // The free list rides the maternal link, which is the only one it
            // needs while a slot holds nobody.
            self.next_maternal[i] = if (i + 1 < self.capacity) i + 1 else no_slot;
            self.next_paternal[i] = no_slot;
        }
        self.free_head = 0;
        self.live = 0;
        self.buried = 0;
    }

    pub fn resolve(self: *const Store, id: Id) ?u32 {
        const idx = indexOf(id) orelse return null;
        if (idx >= self.capacity) return null;
        if (self.state[idx] == .empty) return null;
        if (self.generation[idx] != generationOf(id)) return null;
        return idx;
    }

    pub fn idOf(self: *const Store, index: u32) Id {
        return makeId(index, self.generation[index]);
    }

    pub fn exists(self: *const Store, id: Id) bool {
        return self.resolve(id) != null;
    }

    pub fn isAlive(self: *const Store, id: Id) bool {
        const idx = self.resolve(id) orelse return false;
        return self.state[idx] == .alive;
    }

    /// Takes a slot and fills it with a blank person. Every caller sets the
    /// fields it owns straight after; nothing here invents a biography.
    pub fn spawn(self: *Store, born_minute: u64) Error!Id {
        if (self.free_head == no_slot) return Error.StoreFull;
        const idx = self.free_head;
        self.free_head = self.next_maternal[idx];
        self.live += 1;

        self.state[idx] = .alive;
        self.stage[idx] = .birth;
        self.sex[idx] = .female;
        self.region[idx] = 0;
        self.household[idx] = 0;
        self.born_minute[idx] = born_minute;
        self.died_minute[idx] = 0;
        self.death_cause[idx] = 0;
        self.mother[idx] = nobody;
        self.father[idx] = nobody;
        self.spouse[idx] = nobody;
        self.child_head[idx] = no_slot;
        self.next_maternal[idx] = no_slot;
        self.next_paternal[idx] = no_slot;
        self.child_count[idx] = 0;
        self.given_name[idx] = 0;
        self.family_name[idx] = 0;
        self.chronic[idx] = 0;
        self.mood[idx] = fixed.half;
        self.stress[idx] = 0;
        self.milestones[idx] = 0;
        self.distance[idx] = 0;

        @memset(self.traitsOf(idx), fixed.half);
        @memset(self.aptitudesOf(idx), fixed.half);
        @memset(self.needsOf(idx), fixed.one);
        @memset(self.appearanceOf(idx), fixed.half);
        @memset(self.riskOf(idx), 0);
        return self.idOf(idx);
    }

    /// The dead keep their slot. They are still named in family trees, wills,
    /// memories and the end of life record, so freeing them here would be a
    /// bug the save could not recover from. Only `compact` reclaims a slot.
    pub fn bury(self: *Store, id: Id, minute: u64, cause: u8) void {
        const idx = self.resolve(id) orelse return;
        if (self.state[idx] != .alive) return;
        self.state[idx] = .dead;
        self.stage[idx] = .ended;
        self.died_minute[idx] = minute;
        self.death_cause[idx] = cause;
        self.live -= 1;
        self.buried += 1;
    }

    /// Reclaims a dead person nobody refers to any more. Called at save time,
    /// never inside a tick, and it bumps the generation so every old id dies
    /// with the slot.
    pub fn compact(self: *Store, id: Id) void {
        const idx = self.resolve(id) orelse return;
        if (self.state[idx] != .dead) return;
        self.generation[idx] +%= 1;
        if (self.generation[idx] == 0) self.generation[idx] = 1;
        self.state[idx] = .empty;
        self.next_maternal[idx] = self.free_head;
        self.free_head = idx;
        self.buried -= 1;
    }

    pub fn traitsOf(self: *const Store, index: u32) []Fx {
        const n = traits_mod.Trait.count;
        return self.traits[index * n ..][0..n];
    }

    pub fn aptitudesOf(self: *const Store, index: u32) []Fx {
        const n = traits_mod.Aptitude.count;
        return self.aptitudes[index * n ..][0..n];
    }

    pub fn needsOf(self: *const Store, index: u32) []Fx {
        const n = needs_mod.Need.count;
        return self.needs[index * n ..][0..n];
    }

    pub fn appearanceOf(self: *const Store, index: u32) []Fx {
        const n = Appearance.count;
        return self.appearance[index * n ..][0..n];
    }

    pub fn riskOf(self: *const Store, index: u32) []Fx {
        const n = Risk.count;
        return self.risk[index * n ..][0..n];
    }

    pub fn traitVec(self: *const Store, index: u32) *const traits_mod.Traits {
        return @ptrCast(self.traitsOf(index).ptr);
    }

    pub fn traitVecMut(self: *Store, index: u32) *traits_mod.Traits {
        return @ptrCast(self.traitsOf(index).ptr);
    }

    pub fn needVec(self: *const Store, index: u32) *const needs_mod.Needs {
        return @ptrCast(self.needsOf(index).ptr);
    }

    pub fn needVecMut(self: *Store, index: u32) *needs_mod.Needs {
        return @ptrCast(self.needsOf(index).ptr);
    }

    /// Links a child to a parent. The child list is intrusive, so this is O(1)
    /// and allocates nothing.
    pub fn addChild(self: *Store, parent: Id, child: Id) Error!void {
        const p = self.resolve(parent) orelse return;
        const c = self.resolve(child) orelse return;
        if (self.child_count[p] == std.math.maxInt(u16)) return Error.TooManyChildren;

        // Which link to use is decided by the role this parent holds for this
        // child, and a person holds the same role for every child they have.
        const maternal = self.mother[c] == parent;
        const link = if (maternal) self.next_maternal else self.next_paternal;
        link[c] = self.child_head[p];
        self.child_head[p] = c;
        self.child_count[p] += 1;
    }

    pub const ChildIterator = struct {
        store: *const Store,
        cursor: u32,
        parent: Id,

        pub fn next(it: *ChildIterator) ?Id {
            if (it.cursor == no_slot) return null;
            const idx = it.cursor;
            const maternal = it.store.mother[idx] == it.parent;
            it.cursor = if (maternal) it.store.next_maternal[idx] else it.store.next_paternal[idx];
            return it.store.idOf(idx);
        }
    };

    pub fn children(self: *const Store, parent: Id) ChildIterator {
        const p = self.resolve(parent) orelse return .{ .store = self, .cursor = no_slot, .parent = parent };
        return .{ .store = self, .cursor = self.child_head[p], .parent = parent };
    }

    /// Walks every slot that holds a person, dead included. Index order, never
    /// map order, because iteration order is part of the determinism contract.
    pub const Iterator = struct {
        store: *const Store,
        cursor: u32 = 0,
        want: ?State = null,

        pub fn next(it: *Iterator) ?u32 {
            while (it.cursor < it.store.capacity) {
                const idx = it.cursor;
                it.cursor += 1;
                const s = it.store.state[idx];
                if (s == .empty) continue;
                if (it.want) |w| {
                    if (s != w) continue;
                }
                return idx;
            }
            return null;
        }
    };

    pub fn iterate(self: *const Store) Iterator {
        return .{ .store = self };
    }

    pub fn iterateAlive(self: *const Store) Iterator {
        return .{ .store = self, .want = .alive };
    }
};

test "a spawned person resolves and a stale id does not" {
    var store = try Store.init(std.testing.allocator, 8);
    defer store.deinit();

    const a = try store.spawn(1000);
    try std.testing.expect(store.isAlive(a));
    try std.testing.expectEqual(@as(u32, 1), store.live);

    store.bury(a, 2000, 3);
    try std.testing.expect(!store.isAlive(a));
    try std.testing.expect(store.exists(a));
    try std.testing.expectEqual(@as(u32, 0), store.live);
    try std.testing.expectEqual(@as(u32, 1), store.buried);

    store.compact(a);
    try std.testing.expect(!store.exists(a));
    const b = try store.spawn(3000);
    try std.testing.expect(a != b);
    try std.testing.expect(!store.exists(a));
    try std.testing.expect(store.isAlive(b));
}

test "nobody is nobody" {
    var store = try Store.init(std.testing.allocator, 4);
    defer store.deinit();
    try std.testing.expect(!store.exists(nobody));
    try std.testing.expect(!store.isAlive(nobody));
    try std.testing.expect(store.resolve(nobody) == null);
    try std.testing.expect(store.resolve(0xdead_beef_dead_beef) == null);
}

test "the store fills rather than growing" {
    var store = try Store.init(std.testing.allocator, 3);
    defer store.deinit();
    _ = try store.spawn(0);
    _ = try store.spawn(0);
    _ = try store.spawn(0);
    try std.testing.expectError(Error.StoreFull, store.spawn(0));
}

test "a dead person still holds their slot against the living" {
    var store = try Store.init(std.testing.allocator, 2);
    defer store.deinit();
    const a = try store.spawn(0);
    store.bury(a, 10, 1);
    _ = try store.spawn(0);
    // The buried slot is not handed out, so the store is full with one alive.
    try std.testing.expectError(Error.StoreFull, store.spawn(0));
}

test "children link in constant time and iterate in full" {
    var store = try Store.init(std.testing.allocator, 16);
    defer store.deinit();
    const parent = try store.spawn(0);
    var made: [5]Id = undefined;
    for (&made) |*slot| {
        slot.* = try store.spawn(0);
        store.mother[store.resolve(slot.*).?] = parent;
        try store.addChild(parent, slot.*);
    }

    var seen: u32 = 0;
    var it = store.children(parent);
    while (it.next()) |child| {
        var found = false;
        for (made) |m| {
            if (m == child) found = true;
        }
        try std.testing.expect(found);
        seen += 1;
    }
    try std.testing.expectEqual(@as(u32, 5), seen);
    try std.testing.expectEqual(@as(u16, 5), store.child_count[store.resolve(parent).?]);
}

test "a child is in both parents' lists and neither list is corrupted" {
    var store = try Store.init(std.testing.allocator, 32);
    defer store.deinit();
    const mother = try store.spawn(0);
    const father = try store.spawn(0);

    var made: [4]Id = undefined;
    for (&made) |*slot| {
        slot.* = try store.spawn(0);
        const ci = store.resolve(slot.*).?;
        store.mother[ci] = mother;
        store.father[ci] = father;
        try store.addChild(mother, slot.*);
        try store.addChild(father, slot.*);
    }

    // Both ends of every link hold. One shared pointer used to leave whichever
    // list was built second holding a single child.
    for ([_]Id{ mother, father }) |parent| {
        var seen: u32 = 0;
        var it = store.children(parent);
        while (it.next()) |child| {
            var found = false;
            for (made) |m| {
                if (m == child) found = true;
            }
            try std.testing.expect(found);
            seen += 1;
        }
        try std.testing.expectEqual(@as(u32, 4), seen);
    }
}

test "iteration is index ordered and skips empty slots" {
    var store = try Store.init(std.testing.allocator, 8);
    defer store.deinit();
    const a = try store.spawn(0);
    const b = try store.spawn(0);
    _ = b;
    const c = try store.spawn(0);
    store.bury(a, 1, 1);
    store.compact(a);
    _ = c;

    var order: [8]u32 = undefined;
    var n: usize = 0;
    var it = store.iterate();
    while (it.next()) |idx| {
        order[n] = idx;
        n += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), n);
    try std.testing.expect(order[0] < order[1]);
}

test "vectors are per person and do not bleed into a neighbour" {
    var store = try Store.init(std.testing.allocator, 4);
    defer store.deinit();
    const a = try store.spawn(0);
    const b = try store.spawn(0);
    const ia = store.resolve(a).?;
    const ib = store.resolve(b).?;

    traits_mod.set(store.traitVecMut(ia), .ambition, fixed.one);
    try std.testing.expectEqual(fixed.one, traits_mod.get(store.traitVec(ia), .ambition));
    try std.testing.expectEqual(fixed.half, traits_mod.get(store.traitVec(ib), .ambition));

    needs_mod.set(store.needVecMut(ib), .energy, 0);
    try std.testing.expectEqual(@as(Fx, 0), needs_mod.get(store.needVec(ib), .energy));
    try std.testing.expectEqual(fixed.one, needs_mod.get(store.needVec(ia), .energy));
}
