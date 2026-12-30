//! Who lives with whom, and who pays for what. A household is the unit a child
//! is born into and the unit an adult leaves, and almost every pressure in the
//! simulation arrives through it.
const std = @import("std");
const fixed = @import("../fixed.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;

pub const Error = error{ HouseholdsFull, HouseholdFull };

pub const no_household: u32 = 0;

pub const Tenure = enum(u8) {
    with_family = 0,
    renting,
    subsidised,
    owned_mortgaged,
    owned_outright,
    shared,
    unstable,
    vehicle,
    shelter,
    unsheltered,

    pub fn label(t: Tenure) []const u8 {
        return switch (t) {
            .with_family => "living with family",
            .renting => "renting",
            .subsidised => "subsidised housing",
            .owned_mortgaged => "owned with a mortgage",
            .owned_outright => "owned outright",
            .shared => "shared with roommates",
            .unstable => "unstable housing",
            .vehicle => "living in a vehicle",
            .shelter => "a shelter",
            .unsheltered => "unsheltered",
        };
    }

    /// Whether this tenure is a hardship state the recovery policy has to be
    /// able to leave. Every one of these has a tested route out.
    pub fn isHardship(t: Tenure) bool {
        return t == .unstable or t == .vehicle or t == .shelter or t == .unsheltered;
    }

    /// How settled this is, which is what a child's development reads.
    pub fn stability(t: Tenure) Fx {
        return switch (t) {
            .owned_outright => fixed.one,
            .owned_mortgaged => fixed.fromBps(9000),
            .subsidised => fixed.fromBps(7000),
            .renting => fixed.fromBps(6500),
            .with_family => fixed.fromBps(6000),
            .shared => fixed.fromBps(5000),
            .unstable => fixed.fromBps(2000),
            // A car is a roof and a lock and nothing else: no address, no
            // shower, and a knock on the window at four in the morning.
            .vehicle => fixed.fromBps(1500),
            .shelter => fixed.fromBps(1200),
            .unsheltered => 0,
        };
    }
};

pub const Role = enum(u8) {
    head = 0,
    partner,
    child,
    dependent_adult,
    roommate,
    relative,

    pub fn label(r: Role) []const u8 {
        return switch (r) {
            .head => "the head of the household",
            .partner => "a partner",
            .child => "a child",
            .dependent_adult => "a dependent adult",
            .roommate => "a roommate",
            .relative => "a relative",
        };
    }
};

pub const Household = struct {
    pub const max_members: usize = 12;

    id: u32 = no_household,
    region: u16 = 0,
    tenure: Tenure = .with_family,
    /// Monthly housing cost in whole cents, which is how every money value in
    /// the engine is held.
    housing_cost_cents: u32 = 0,
    /// Pooled monthly income in cents, recomputed when a member's work changes.
    income_cents: u32 = 0,
    members: [max_members]Id = @splat(store_mod.nobody),
    roles: [max_members]Role = @splat(.child),
    member_count: u8 = 0,
    /// How much adult attention there is to go round, which a child reads and
    /// which falls as children are added without adults.
    attention: Fx = fixed.half,
    live: bool = false,

    pub fn indexOfMember(h: *const Household, person: Id) ?u8 {
        var i: u8 = 0;
        while (i < h.member_count) : (i += 1) {
            if (h.members[i] == person) return i;
        }
        return null;
    }

    pub fn adults(h: *const Household) u8 {
        var n: u8 = 0;
        var i: u8 = 0;
        while (i < h.member_count) : (i += 1) {
            switch (h.roles[i]) {
                .head, .partner, .roommate, .relative, .dependent_adult => n += 1,
                .child => {},
            }
        }
        return n;
    }

    pub fn childrenCount(h: *const Household) u8 {
        var n: u8 = 0;
        var i: u8 = 0;
        while (i < h.member_count) : (i += 1) {
            if (h.roles[i] == .child) n += 1;
        }
        return n;
    }

    /// Resources per person, as the region sees them. The number a child's
    /// aptitude and a household's stress both read.
    pub fn resourcesPerHead(h: *const Household) u32 {
        if (h.member_count == 0) return 0;
        return h.income_cents / h.member_count;
    }

    /// What share of income the housing takes. Above a third is the pressure
    /// that precedes most housing instability, and the engine says so plainly.
    pub fn housingBurden(h: *const Household) Fx {
        if (h.income_cents == 0) return fixed.one;
        // Cents are far too large for the fixed point type, so the ratio is
        // taken in sixty four bits and only the result is narrowed.
        const ratio = @divTrunc(@as(i64, h.housing_cost_cents) * fixed.one, @as(i64, h.income_cents));
        return fixed.unit(@intCast(@min(ratio, @as(i64, fixed.one))));
    }
};

pub const Registry = struct {
    gpa: std.mem.Allocator,
    households: []Household,
    capacity: u32,
    next_id: u32 = 1,
    live: u32 = 0,

    pub fn init(gpa: std.mem.Allocator, capacity: u32) !Registry {
        const households = try gpa.alloc(Household, capacity);
        errdefer gpa.free(households);
        @memset(households, .{});
        return .{ .gpa = gpa, .households = households, .capacity = capacity };
    }

    pub fn deinit(self: *Registry) void {
        self.gpa.free(self.households);
        self.* = undefined;
    }

    pub fn get(self: *const Registry, id: u32) ?*Household {
        if (id == no_household or id >= self.capacity) return null;
        const h = &self.households[id];
        if (!h.live) return null;
        return @constCast(h);
    }

    pub fn create(self: *Registry, region: u16, tenure: Tenure) Error!u32 {
        var id = self.next_id;
        var scanned: u32 = 0;
        while (scanned < self.capacity) : (scanned += 1) {
            if (id == no_household or id >= self.capacity) id = 1;
            if (!self.households[id].live) break;
            id += 1;
        }
        if (id == no_household or id >= self.capacity or self.households[id].live) return Error.HouseholdsFull;

        self.households[id] = .{
            .id = id,
            .region = region,
            .tenure = tenure,
            .attention = fixed.half,
            .live = true,
        };
        self.next_id = id + 1;
        self.live += 1;
        return id;
    }

    /// Moving in. A person belongs to exactly one household, so this removes
    /// them from the one they were in first.
    pub fn join(self: *Registry, st: *Store, id: u32, person: Id, role: Role) Error!void {
        const idx = st.resolve(person) orelse return;
        const h = self.get(id) orelse return;
        if (h.member_count >= Household.max_members) return Error.HouseholdFull;
        if (h.indexOfMember(person) != null) return;

        if (st.household[idx] != no_household and st.household[idx] != id) {
            self.leave(st, st.household[idx], person);
        }
        h.members[h.member_count] = person;
        h.roles[h.member_count] = role;
        h.member_count += 1;
        st.household[idx] = id;
        self.recomputeAttention(h);
    }

    pub fn leave(self: *Registry, st: *Store, id: u32, person: Id) void {
        const h = self.get(id) orelse return;
        const at = h.indexOfMember(person) orelse return;
        var i: u8 = at;
        while (i + 1 < h.member_count) : (i += 1) {
            h.members[i] = h.members[i + 1];
            h.roles[i] = h.roles[i + 1];
        }
        h.member_count -= 1;
        h.members[h.member_count] = store_mod.nobody;
        if (st.resolve(person)) |idx| {
            if (st.household[idx] == id) st.household[idx] = no_household;
        }
        if (h.member_count == 0) {
            h.live = false;
            self.live -= 1;
        } else {
            self.recomputeAttention(h);
        }
    }

    /// Adult attention divided by the children who need it, which is what a
    /// household with four children and one adult actually feels like.
    fn recomputeAttention(self: *Registry, h: *Household) void {
        _ = self;
        const adults_n = h.adults();
        const children_n = h.childrenCount();
        if (children_n == 0) {
            h.attention = fixed.one;
            return;
        }
        if (adults_n == 0) {
            h.attention = 0;
            return;
        }
        const per_child = fixed.div(fixed.fromInt(adults_n), fixed.fromInt(children_n));
        h.attention = fixed.unit(fixed.mul(per_child, fixed.fromBps(7000)));
    }

    /// Everyone a person lives with, which is who they argue with over a
    /// bathroom and who notices when they do not come home.
    pub fn housemates(self: *const Registry, st: *const Store, person: Id, out: []Id) usize {
        const idx = st.resolve(person) orelse return 0;
        const h = self.get(st.household[idx]) orelse return 0;
        var n: usize = 0;
        var i: u8 = 0;
        while (i < h.member_count and n < out.len) : (i += 1) {
            if (h.members[i] != person) {
                out[n] = h.members[i];
                n += 1;
            }
        }
        return n;
    }
};

const testing = std.testing;

test "a household takes members and tracks who is in it" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 8);
    defer registry.deinit();

    const id = try registry.create(3, .renting);
    const mother = try st.spawn(0);
    const child = try st.spawn(0);
    try registry.join(&st, id, mother, .head);
    try registry.join(&st, id, child, .child);

    const h = registry.get(id).?;
    try testing.expectEqual(@as(u8, 2), h.member_count);
    try testing.expectEqual(@as(u8, 1), h.adults());
    try testing.expectEqual(@as(u8, 1), h.childrenCount());
    try testing.expectEqual(id, st.household[st.resolve(child).?]);
}

test "a person belongs to exactly one household" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 8);
    defer registry.deinit();

    const first = try registry.create(1, .with_family);
    const second = try registry.create(1, .renting);
    const person = try st.spawn(0);

    try registry.join(&st, first, person, .child);
    try registry.join(&st, second, person, .head);

    try testing.expectEqual(second, st.household[st.resolve(person).?]);
    try testing.expect(registry.get(first) == null);
    try testing.expectEqual(@as(u8, 1), registry.get(second).?.member_count);
}

test "an emptied household stops existing and its slot comes back" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 4);
    defer registry.deinit();

    const id = try registry.create(1, .renting);
    const person = try st.spawn(0);
    try registry.join(&st, id, person, .head);
    try testing.expectEqual(@as(u32, 1), registry.live);

    registry.leave(&st, id, person);
    try testing.expectEqual(@as(u32, 0), registry.live);
    try testing.expect(registry.get(id) == null);
    try testing.expectEqual(no_household, st.household[st.resolve(person).?]);

    const reused = try registry.create(1, .renting);
    try testing.expect(reused != no_household);
}

test "attention falls as children outnumber adults" {
    var st = try Store.init(testing.allocator, 32);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 8);
    defer registry.deinit();

    const id = try registry.create(1, .renting);
    try registry.join(&st, id, try st.spawn(0), .head);
    try registry.join(&st, id, try st.spawn(0), .partner);
    const two_adults_no_children = registry.get(id).?.attention;

    try registry.join(&st, id, try st.spawn(0), .child);
    const one_child = registry.get(id).?.attention;
    try registry.join(&st, id, try st.spawn(0), .child);
    try registry.join(&st, id, try st.spawn(0), .child);
    const three_children = registry.get(id).?.attention;

    try testing.expectEqual(fixed.one, two_adults_no_children);
    try testing.expect(one_child > three_children);
    try testing.expect(three_children > 0);
}

test "the housing burden reads the way a budget does" {
    var h: Household = .{ .income_cents = 300_000, .housing_cost_cents = 100_000 };
    try testing.expect(h.housingBurden() > fixed.fromBps(3200));
    try testing.expect(h.housingBurden() < fixed.fromBps(3400));
    h.income_cents = 0;
    try testing.expectEqual(fixed.one, h.housingBurden());
}

test "hardship tenures are named and ordered by how settled they are" {
    try testing.expect(Tenure.vehicle.isHardship());
    try testing.expect(Tenure.vehicle.stability() < Tenure.unstable.stability());
    try testing.expect(Tenure.vehicle.stability() > Tenure.shelter.stability());
    try testing.expect(Tenure.unsheltered.isHardship());
    try testing.expect(Tenure.shelter.isHardship());
    try testing.expect(!Tenure.renting.isHardship());
    try testing.expect(Tenure.owned_outright.stability() > Tenure.renting.stability());
    try testing.expect(Tenure.renting.stability() > Tenure.unstable.stability());
    try testing.expectEqual(@as(Fx, 0), Tenure.unsheltered.stability());
}

test "the household fills rather than growing" {
    var st = try Store.init(testing.allocator, 32);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 4);
    defer registry.deinit();
    const id = try registry.create(1, .shared);
    var i: usize = 0;
    while (i < Household.max_members) : (i += 1) {
        try registry.join(&st, id, try st.spawn(0), .roommate);
    }
    try testing.expectError(Error.HouseholdFull, registry.join(&st, id, try st.spawn(0), .roommate));
}

test "housemates lists everyone but the person asking" {
    var st = try Store.init(testing.allocator, 16);
    defer st.deinit();
    var registry = try Registry.init(testing.allocator, 8);
    defer registry.deinit();
    const id = try registry.create(1, .renting);
    const a = try st.spawn(0);
    const b = try st.spawn(0);
    const c = try st.spawn(0);
    try registry.join(&st, id, a, .head);
    try registry.join(&st, id, b, .partner);
    try registry.join(&st, id, c, .child);

    var out: [8]Id = undefined;
    const n = registry.housemates(&st, a, &out);
    try testing.expectEqual(@as(usize, 2), n);
    for (out[0..n]) |m| try testing.expect(m != a);
}
