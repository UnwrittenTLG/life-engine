//! A region is the unit of geography the simulation understands. It carries
//! the indices every other system reads: what work pays here, what housing
//! costs, what the schools are like, how much the weather asks of a person.
//!
//! Regions are authored data validated by the content loader, never code. The
//! table below is the minimum set the engine ships with so a world can come up
//! before any content exists, and every figure in it is a placeholder for a
//! sourced one.
const std = @import("std");
const fixed = @import("../fixed.zig");
const Fx = fixed.Fx;

pub const Kind = enum(u8) {
    urban_core = 0,
    suburb,
    small_town,
    rural,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .urban_core => "urban core",
            .suburb => "suburb",
            .small_town => "small town",
            .rural => "rural",
        };
    }
};

pub const Region = struct {
    id: u16 = 0,
    kind: Kind = .suburb,
    /// Multipliers against the national figure, in the unit interval doubled:
    /// half is the national average, one is twice it.
    wage_index: Fx = fixed.half,
    rent_index: Fx = fixed.half,
    /// School funding and outcome index, which is the mechanism by which a
    /// starting circumstance matters and the one the reachability gate watches.
    school_index: Fx = fixed.half,
    /// How reliably care is available here, which feeds the mortality hazard.
    care_index: Fx = fixed.half,
    /// How much a person needs a car to have a life at all.
    car_dependence: Fx = fixed.half,
    /// How hard the winter is, which drives utility cost and mood.
    winter_severity: Fx = fixed.half,
    /// Openings per thousand working age people, which the labour market reads.
    openings_per_thousand: u16 = 40,
};

/// The default set. Four regions, one of each kind, so a world can be created
/// and a life lived before a single content bundle is loaded.
pub const defaults = [_]Region{
    .{
        .id = 0,
        .kind = .urban_core,
        .wage_index = fixed.fromBps(6400),
        .rent_index = fixed.fromBps(8200),
        .school_index = fixed.fromBps(5200),
        .care_index = fixed.fromBps(7200),
        .car_dependence = fixed.fromBps(2500),
        .winter_severity = fixed.fromBps(5500),
        .openings_per_thousand = 62,
    },
    .{
        .id = 1,
        .kind = .suburb,
        .wage_index = fixed.fromBps(5400),
        .rent_index = fixed.fromBps(5600),
        .school_index = fixed.fromBps(7000),
        .care_index = fixed.fromBps(6400),
        .car_dependence = fixed.fromBps(8000),
        .winter_severity = fixed.fromBps(5000),
        .openings_per_thousand = 44,
    },
    .{
        .id = 2,
        .kind = .small_town,
        .wage_index = fixed.fromBps(4300),
        .rent_index = fixed.fromBps(3600),
        .school_index = fixed.fromBps(4600),
        .care_index = fixed.fromBps(4200),
        .car_dependence = fixed.fromBps(9000),
        .winter_severity = fixed.fromBps(6000),
        .openings_per_thousand = 28,
    },
    .{
        .id = 3,
        .kind = .rural,
        .wage_index = fixed.fromBps(3800),
        .rent_index = fixed.fromBps(2800),
        .school_index = fixed.fromBps(3800),
        .care_index = fixed.fromBps(2800),
        .car_dependence = fixed.one,
        .winter_severity = fixed.fromBps(6500),
        .openings_per_thousand = 18,
    },
};

pub fn byId(id: u16) Region {
    if (id < defaults.len) return defaults[id];
    return defaults[1];
}

test "every default region is complete and distinct" {
    for (defaults, 0..) |region, i| {
        try std.testing.expectEqual(@as(u16, @intCast(i)), region.id);
        try std.testing.expect(region.wage_index > 0);
        try std.testing.expect(region.openings_per_thousand > 0);
    }
    try std.testing.expect(defaults[0].rent_index > defaults[3].rent_index);
    try std.testing.expect(defaults[0].care_index > defaults[3].care_index);
    try std.testing.expect(defaults[3].car_dependence > defaults[0].car_dependence);
}

test "an unknown region falls back rather than failing" {
    try std.testing.expectEqual(Kind.suburb, byId(999).kind);
    try std.testing.expectEqual(Kind.rural, byId(3).kind);
}

test "no region is uniformly better than another" {
    // The urban core pays more and costs more; the rural region is the
    // reverse. A region that won on every axis would close a ceiling.
    for (defaults) |a| {
        var dominated = false;
        for (defaults) |b| {
            if (a.id == b.id) continue;
            if (b.wage_index >= a.wage_index and b.rent_index <= a.rent_index and
                b.school_index >= a.school_index and b.care_index >= a.care_index and
                (b.wage_index > a.wage_index or b.rent_index < a.rent_index)) dominated = true;
        }
        try std.testing.expect(!dominated);
    }
}
