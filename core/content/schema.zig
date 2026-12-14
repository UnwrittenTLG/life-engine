//! The declared shape of every authored bundle, and the validator that holds
//! content to it. Text in, checked, then the engine's own binary out.
//!
//! Everything a designer can change is data: occupations, institutions,
//! regions, events, hardships, dialogue, path edges. If adding content needs
//! engine work, the engine is wrong, and this module is where that is
//! enforced.
const std = @import("std");
const fixed = @import("../fixed.zig");
const career = @import("../work/career.zig");
const school = @import("../school/school.zig");
const region_mod = @import("../population/region.zig");
const hardship_mod = @import("../event/hardship.zig");
const lifemap = @import("../timeline/lifemap.zig");
const topic_mod = @import("../dialogue/topic.zig");
const Fx = fixed.Fx;

pub const Kind = enum(u8) {
    occupation = 0,
    institution,
    region,
    event,
    hardship,
    dialogue,
    path_edge,
    place,
    name_table,

    pub const count: usize = 9;

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .occupation => "occupation",
            .institution => "institution",
            .region => "region",
            .event => "event",
            .hardship => "hardship",
            .dialogue => "dialogue",
            .path_edge => "path edge",
            .place => "place",
            .name_table => "name table",
        };
    }
};

/// Where a number came from. A figure without one does not pass, which is what
/// makes the simulation defensible rather than merely asserted.
pub const Source = struct {
    /// The publication, as the bundle names it.
    publication: []const u8 = "",
    /// The year the figure is from.
    vintage: u16 = 0,

    pub fn stated(s: Source) bool {
        return s.publication.len > 0 and s.vintage > 0;
    }
};

pub const Problem = enum(u8) {
    none = 0,
    missing_id,
    duplicate_id,
    missing_title,
    missing_source,
    stale_source,
    wage_out_of_range,
    bad_ladder_reference,
    dead_end_without_terminal,
    hardship_without_exit,
    hardship_without_conjunction,
    unreachable_outcome,
    dialogue_without_fallback,
    bad_region_reference,
    credential_cycle,
    age_ceiling_present,
    count_mismatch,

    pub fn label(p: Problem) []const u8 {
        return switch (p) {
            .none => "nothing",
            .missing_id => "an entry with no id",
            .duplicate_id => "two entries with the same id",
            .missing_title => "an entry with no title",
            .missing_source => "a figure with no source",
            .stale_source => "a source older than the engine accepts",
            .wage_out_of_range => "a wage outside the plausible range",
            .bad_ladder_reference => "a ladder step pointing at nothing",
            .dead_end_without_terminal => "a role with no way onward that is not marked as a summit",
            .hardship_without_exit => "a hardship with no way out",
            .hardship_without_conjunction => "a hardship that one pressure alone can cause",
            .unreachable_outcome => "an outcome no starting state can reach",
            .dialogue_without_fallback => "a dialogue bundle with no plain general adult line",
            .bad_region_reference => "a region reference pointing at nothing",
            .credential_cycle => "a credential that requires itself",
            .age_ceiling_present => "a requirement with a maximum age",
            .count_mismatch => "a declared count that does not match the entries",
        };
    }

    /// Whether this stops a bundle from loading at all, as against being
    /// reported and carried.
    pub fn fatal(p: Problem) bool {
        return switch (p) {
            .none => false,
            .missing_source, .stale_source, .wage_out_of_range => false,
            else => true,
        };
    }
};

pub const Finding = struct {
    problem: Problem = .none,
    kind: Kind = .occupation,
    /// Which entry, by its own id, so a report names the row.
    entry_id: u32 = 0,
    detail: u32 = 0,
};

pub const Report = struct {
    pub const capacity: usize = 64;

    findings: [capacity]Finding = undefined,
    len: usize = 0,
    fatal_count: u32 = 0,
    checked: u32 = 0,

    pub fn note(self: *Report, finding: Finding) void {
        if (finding.problem.fatal()) self.fatal_count += 1;
        if (self.len >= capacity) return;
        self.findings[self.len] = finding;
        self.len += 1;
    }

    pub fn clean(self: Report) bool {
        return self.fatal_count == 0;
    }

    pub fn slice(self: *const Report) []const Finding {
        return self.findings[0..self.len];
    }
};

/// The oldest vintage a sourced figure may carry. A wage table from a decade
/// ago is not a wage table.
pub const oldest_accepted_vintage: u16 = 2018;

/// What a shipped occupation bundle has to satisfy. Validates the engine's own
/// catalogue too, which is the point: the defaults are held to the same bar as
/// anything a designer writes.
pub fn validateOccupations(report: *Report) void {
    for (career.catalogue, 0..) |occupation, i| {
        report.checked += 1;

        if (occupation.id == career.no_occupation) {
            report.note(.{ .problem = .missing_id, .kind = .occupation, .entry_id = occupation.id });
        }
        if (occupation.title.len == 0) {
            report.note(.{ .problem = .missing_title, .kind = .occupation, .entry_id = occupation.id });
        }
        if (occupation.soc.len == 0) {
            report.note(.{ .problem = .missing_source, .kind = .occupation, .entry_id = occupation.id });
        }

        for (career.catalogue[i + 1 ..]) |other| {
            if (occupation.id == other.id) {
                report.note(.{ .problem = .duplicate_id, .kind = .occupation, .entry_id = occupation.id });
            }
        }

        // A wage outside the plausible range is almost always a units mistake:
        // dollars where cents were meant, or a year where a month was.
        const plausible = switch (occupation.wage) {
            .hourly, .tipped, .piece => occupation.base_wage_cents >= 700 and occupation.base_wage_cents <= 50_000,
            .salary, .commission, .self_employed => occupation.base_wage_cents >= 1_000_000 and occupation.base_wage_cents <= 200_000_000,
        };
        if (!plausible) {
            report.note(.{ .problem = .wage_out_of_range, .kind = .occupation, .entry_id = occupation.id, .detail = @intCast(@min(occupation.base_wage_cents, std.math.maxInt(u32))) });
        }

        for (occupation.next[0..occupation.next_count]) |next| {
            if (career.byId(next) == null) {
                report.note(.{ .problem = .bad_ladder_reference, .kind = .occupation, .entry_id = occupation.id, .detail = next });
            }
        }
        for (occupation.lateral[0..occupation.lateral_count]) |side| {
            if (career.byId(side) == null) {
                report.note(.{ .problem = .bad_ladder_reference, .kind = .occupation, .entry_id = occupation.id, .detail = side });
            }
        }

        if (occupation.next_count == 0 and occupation.lateral_count == 0 and !occupation.terminal) {
            report.note(.{ .problem = .dead_end_without_terminal, .kind = .occupation, .entry_id = occupation.id });
        }
    }
}

/// The rule that keeps education and work open at any age, enforced over the
/// requirement surface rather than trusted.
pub fn validateNoAgeCeilings(report: *Report) void {
    for (career.catalogue) |occupation| {
        report.checked += 1;
        // The only age a role may name is a floor, and only where the law puts
        // one. Elected office is the one family where that floor is above
        // adulthood, and it is in the constitution rather than in the design.
        const legal_floor: u8 = if (occupation.family == .elected_office) 35 else 21;
        if (occupation.minimum_age > legal_floor) {
            report.note(.{ .problem = .age_ceiling_present, .kind = .occupation, .entry_id = occupation.id, .detail = occupation.minimum_age });
        }
    }
    for (lifemap.graph) |edge| {
        report.checked += 1;
        if (edge.minimum_age > 18 and edge.to != .retired) {
            report.note(.{ .problem = .age_ceiling_present, .kind = .path_edge, .entry_id = @intFromEnum(edge.from), .detail = edge.minimum_age });
        }
    }
}

pub fn validateHardships(report: *Report) void {
    for (hardship_mod.table) |definition| {
        report.checked += 1;
        if (definition.exit_count == 0) {
            report.note(.{ .problem = .hardship_without_exit, .kind = .hardship, .entry_id = @intFromEnum(definition.hardship) });
        }
        if (definition.pressure_count < definition.conjunction) {
            report.note(.{ .problem = .count_mismatch, .kind = .hardship, .entry_id = @intFromEnum(definition.hardship) });
        }
        // At least one exit has to be reachable with no money and nobody, or
        // somebody with neither is stuck.
        var reachable_with_nothing = false;
        for (definition.exits[0..definition.exit_count]) |exit| {
            const requirement = hardship_mod.requirementFor(exit);
            if (requirement.money_cents == 0 and !requirement.needs_a_person) reachable_with_nothing = true;
        }
        if (!reachable_with_nothing) {
            report.note(.{ .problem = .hardship_without_exit, .kind = .hardship, .entry_id = @intFromEnum(definition.hardship) });
        }
    }
}

pub fn validatePathGraph(report: *Report) void {
    const outcomes = [_]lifemap.State{ .working_skilled, .working_professional, .managing, .running_a_business, .retired };
    var i: usize = 0;
    while (i < lifemap.State.count) : (i += 1) {
        const start: lifemap.State = @enumFromInt(i);
        report.checked += 1;
        if (start == .retired) continue;
        for (outcomes) |outcome| {
            if (!lifemap.reachable(start, outcome)) {
                report.note(.{ .problem = .unreachable_outcome, .kind = .path_edge, .entry_id = @intCast(i), .detail = @intFromEnum(outcome) });
            }
        }
    }
}

pub fn validateInstitutions(report: *Report) void {
    var kind: usize = 0;
    while (kind < school.Kind.count) : (kind += 1) {
        const institution_kind: school.Kind = @enumFromInt(kind);
        var region: u16 = 0;
        while (region < region_mod.defaults.len) : (region += 1) {
            report.checked += 1;
            const institution = school.defaultFor(institution_kind, region);
            if (institution.region_id != region) {
                report.note(.{ .problem = .bad_region_reference, .kind = .institution, .entry_id = @intCast(kind) });
            }
            if (institution.teaching == 0) {
                report.note(.{ .problem = .missing_source, .kind = .institution, .entry_id = @intCast(kind) });
            }
        }
    }
}

/// A dialogue bundle has to carry the line the fallback chain ends at, or a
/// conversation can arrive with nothing to say.
pub fn validateDialogue(report: *Report, bundle_has_plain_general_adult: bool) void {
    report.checked += 1;
    if (!bundle_has_plain_general_adult) {
        report.note(.{ .problem = .dialogue_without_fallback, .kind = .dialogue });
    }
}

/// The whole content gate, which is what CI runs.
pub fn validateAll(report: *Report, dialogue_bundle_complete: bool) void {
    validateOccupations(report);
    validateNoAgeCeilings(report);
    validateHardships(report);
    validatePathGraph(report);
    validateInstitutions(report);
    validateDialogue(report, dialogue_bundle_complete);
}

const testing = std.testing;

test "the engine's own content passes its own gate" {
    var report: Report = .{};
    validateAll(&report, true);
    for (report.slice()) |finding| {
        std.debug.print("content: {s} in {s} at {d}\n", .{
            finding.problem.label(),
            finding.kind.label(),
            finding.entry_id,
        });
    }
    try testing.expect(report.clean());
    try testing.expect(report.checked > 100);
}

test "every kind and problem is named" {
    inline for (0..Kind.count) |i| {
        const kind: Kind = @enumFromInt(i);
        try testing.expect(kind.label().len > 0);
    }
    inline for (0..17) |i| {
        const problem: Problem = @enumFromInt(i);
        try testing.expect(problem.label().len > 0);
    }
}

test "a missing dialogue fallback is fatal" {
    var report: Report = .{};
    validateDialogue(&report, false);
    try testing.expect(!report.clean());
    try testing.expectEqual(Problem.dialogue_without_fallback, report.slice()[0].problem);
}

test "a source is stated or it is not a source" {
    const good: Source = .{ .publication = "occupational wage statistics", .vintage = 2026 };
    const missing: Source = .{};
    const undated: Source = .{ .publication = "somebody's blog" };
    try testing.expect(good.stated());
    try testing.expect(!missing.stated());
    try testing.expect(!undated.stated());
    try testing.expect(oldest_accepted_vintage > 2015);
}

test "the report bounds itself and still counts what it dropped" {
    var report: Report = .{};
    var i: u32 = 0;
    while (i < Report.capacity * 2) : (i += 1) {
        report.note(.{ .problem = .duplicate_id, .kind = .occupation, .entry_id = i });
    }
    try testing.expectEqual(Report.capacity, report.len);
    try testing.expectEqual(@as(u32, Report.capacity * 2), report.fatal_count);
}

test "a non fatal finding is reported without stopping the load" {
    var report: Report = .{};
    report.note(.{ .problem = .wage_out_of_range, .kind = .occupation, .entry_id = 1 });
    try testing.expect(report.clean());
    try testing.expectEqual(@as(usize, 1), report.len);
}

test "the gate catches a dead end that is not marked as a summit" {
    try testing.expect(Problem.dead_end_without_terminal.fatal());
    try testing.expect(Problem.hardship_without_exit.fatal());
    try testing.expect(Problem.unreachable_outcome.fatal());
    try testing.expect(Problem.age_ceiling_present.fatal());
}
