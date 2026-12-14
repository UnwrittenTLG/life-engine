//! The loader. Text in, checked, then the engine's own binary out, with a
//! digest so a mismatch is caught rather than discovered.
//!
//! Human editable text is what lives in version control; the packed form is
//! what ships. Packing is deterministic: the same text produces the same bytes
//! on every machine, which is what lets a bundle's digest be part of a save.
const std = @import("std");
const fixed = @import("../fixed.zig");
const schema = @import("schema.zig");
const Fx = fixed.Fx;

pub const Error = error{
    OutOfMemory,
    TooManyEntries,
    TooManyFields,
    MissingKind,
    UnknownKind,
    MissingSource,
    BadNumber,
    BadLine,
    NoSuchField,
};

pub const max_entries: usize = 512;
pub const max_fields: usize = 24;
pub const max_name: usize = 48;
pub const max_text: usize = 96;

/// One field of one entry. Values stay as text until a loader asks for them as
/// a number, so a bundle holding a string the engine does not want is not an
/// error until something reaches for it.
pub const Field = struct {
    name: [max_name]u8 = @splat(0),
    name_len: u8 = 0,
    value: [max_text]u8 = @splat(0),
    value_len: u8 = 0,
    /// The line it came from, so a diagnostic names the place.
    line: u32 = 0,

    pub fn key(f: *const Field) []const u8 {
        return f.name[0..f.name_len];
    }

    pub fn text(f: *const Field) []const u8 {
        return f.value[0..f.value_len];
    }
};

pub const Entry = struct {
    fields: [max_fields]Field = @splat(.{}),
    field_count: u8 = 0,
    line: u32 = 0,

    pub fn find(e: *const Entry, name: []const u8) ?*const Field {
        var i: u8 = 0;
        while (i < e.field_count) : (i += 1) {
            if (std.mem.eql(u8, e.fields[i].key(), name)) return &e.fields[i];
        }
        return null;
    }

    pub fn text(e: *const Entry, name: []const u8) ?[]const u8 {
        const field = e.find(name) orelse return null;
        return field.text();
    }

    /// A whole number, in whatever base ten the bundle wrote, with underscores
    /// allowed because a figure in cents is unreadable without them.
    pub fn integer(e: *const Entry, name: []const u8) Error!i64 {
        const field = e.find(name) orelse return Error.NoSuchField;
        var digits: [max_text]u8 = undefined;
        var n: usize = 0;
        for (field.text()) |c| {
            if (c == '_') continue;
            digits[n] = c;
            n += 1;
        }
        return std.fmt.parseInt(i64, digits[0..n], 10) catch Error.BadNumber;
    }

    /// Basis points, which is how a bundle writes anything in the unit
    /// interval: a share is written as 6500 rather than as 0.65, so nothing in
    /// the content pipeline is a float either.
    pub fn unitFromBps(e: *const Entry, name: []const u8) Error!Fx {
        const value = try e.integer(name);
        return fixed.fromBps(@intCast(std.math.clamp(value, 0, 10_000)));
    }

    pub fn flag(e: *const Entry, name: []const u8) bool {
        const field = e.find(name) orelse return false;
        const value = field.text();
        return std.mem.eql(u8, value, "yes") or std.mem.eql(u8, value, "true") or std.mem.eql(u8, value, "1");
    }
};

pub const Bundle = struct {
    kind: schema.Kind = .occupation,
    /// Where the figures came from, which the gate requires.
    publication: [max_text]u8 = @splat(0),
    publication_len: u8 = 0,
    vintage: u16 = 0,
    entries: [max_entries]Entry = undefined,
    entry_count: u32 = 0,

    pub fn source(b: *const Bundle) schema.Source {
        return .{ .publication = b.publication[0..b.publication_len], .vintage = b.vintage };
    }

    pub fn at(b: *const Bundle, index: u32) ?*const Entry {
        if (index >= b.entry_count) return null;
        return &b.entries[index];
    }
};

/// Where a parse went wrong, in the terms a designer needs: the line and what
/// was expected there.
pub const Diagnostic = struct {
    line: u32 = 0,
    problem: Problem = .none,

    pub const Problem = enum(u8) {
        none = 0,
        no_kind_declared,
        unknown_kind,
        no_source_declared,
        field_outside_an_entry,
        malformed_line,
        too_many_entries,
        too_many_fields,
        name_too_long,
        value_too_long,

        pub fn label(p: Problem) []const u8 {
            return switch (p) {
                .none => "nothing",
                .no_kind_declared => "the bundle does not say what kind of content it is",
                .unknown_kind => "the kind is not one the engine knows",
                .no_source_declared => "the bundle does not say where its figures came from",
                .field_outside_an_entry => "a field before the first entry",
                .malformed_line => "a line that is neither an entry, a field nor a comment",
                .too_many_entries => "more entries than a bundle may hold",
                .too_many_fields => "more fields than an entry may hold",
                .name_too_long => "a field name longer than the format allows",
                .value_too_long => "a value longer than the format allows",
            };
        }
    };
};

fn kindFromName(name: []const u8) ?schema.Kind {
    const names = [_]struct { text: []const u8, kind: schema.Kind }{
        .{ .text = "occupation", .kind = .occupation },
        .{ .text = "institution", .kind = .institution },
        .{ .text = "region", .kind = .region },
        .{ .text = "event", .kind = .event },
        .{ .text = "hardship", .kind = .hardship },
        .{ .text = "dialogue", .kind = .dialogue },
        .{ .text = "path_edge", .kind = .path_edge },
        .{ .text = "place", .kind = .place },
        .{ .text = "name_table", .kind = .name_table },
    };
    for (names) |entry| {
        if (std.mem.eql(u8, entry.text, name)) return entry.kind;
    }
    return null;
}

fn trim(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r");
}

/// Parses into a bundle the caller owns. One pass, no allocation of its own,
/// and every refusal carries the line it happened on.
///
/// The caller owns the storage because a bundle is close to a megabyte: on the
/// stack it is a crash rather than a parse, which is exactly what it was the
/// first time it ran.
pub fn parse(text: []const u8, bundle: *Bundle, diagnostic: *Diagnostic) Error!void {
    bundle.* = .{};
    var have_kind = false;
    var have_source = false;
    var in_entry = false;

    var line_number: u32 = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |raw| {
        line_number += 1;
        const line = trim(raw);
        if (line.len == 0) continue;
        if (line[0] == '#') continue;

        // A header directive, before any entry.
        if (std.mem.startsWith(u8, line, "kind ")) {
            const name = trim(line[5..]);
            bundle.kind = kindFromName(name) orelse {
                diagnostic.* = .{ .line = line_number, .problem = .unknown_kind };
                return Error.UnknownKind;
            };
            have_kind = true;
            continue;
        }
        if (std.mem.startsWith(u8, line, "source ")) {
            const value = trim(line[7..]);
            const n = @min(value.len, max_text);
            @memcpy(bundle.publication[0..n], value[0..n]);
            bundle.publication_len = @intCast(n);
            have_source = bundle.vintage > 0;
            continue;
        }
        if (std.mem.startsWith(u8, line, "vintage ")) {
            const value = trim(line[8..]);
            bundle.vintage = std.fmt.parseInt(u16, value, 10) catch {
                diagnostic.* = .{ .line = line_number, .problem = .malformed_line };
                return Error.BadNumber;
            };
            have_source = bundle.publication_len > 0;
            continue;
        }

        // A new entry.
        if (line[0] == '[' and line[line.len - 1] == ']') {
            if (bundle.entry_count >= max_entries) {
                diagnostic.* = .{ .line = line_number, .problem = .too_many_entries };
                return Error.TooManyEntries;
            }
            bundle.entries[bundle.entry_count] = .{ .line = line_number };
            bundle.entry_count += 1;
            in_entry = true;
            continue;
        }

        // A field of the entry above it.
        if (std.mem.indexOfScalar(u8, line, '=')) |split| {
            if (!in_entry) {
                diagnostic.* = .{ .line = line_number, .problem = .field_outside_an_entry };
                return Error.BadLine;
            }
            const entry = &bundle.entries[bundle.entry_count - 1];
            if (entry.field_count >= max_fields) {
                diagnostic.* = .{ .line = line_number, .problem = .too_many_fields };
                return Error.TooManyFields;
            }
            const name = trim(line[0..split]);
            const value = trim(line[split + 1 ..]);
            if (name.len == 0 or name.len > max_name) {
                diagnostic.* = .{ .line = line_number, .problem = .name_too_long };
                return Error.BadLine;
            }
            if (value.len > max_text) {
                diagnostic.* = .{ .line = line_number, .problem = .value_too_long };
                return Error.BadLine;
            }
            var field: Field = .{ .line = line_number };
            @memcpy(field.name[0..name.len], name);
            field.name_len = @intCast(name.len);
            @memcpy(field.value[0..value.len], value);
            field.value_len = @intCast(value.len);
            entry.fields[entry.field_count] = field;
            entry.field_count += 1;
            continue;
        }

        diagnostic.* = .{ .line = line_number, .problem = .malformed_line };
        return Error.BadLine;
    }

    if (!have_kind) {
        diagnostic.* = .{ .problem = .no_kind_declared };
        return Error.MissingKind;
    }
    if (!have_source) {
        diagnostic.* = .{ .problem = .no_source_declared };
        return Error.MissingSource;
    }
    return;
    }

/// The packed form: little endian, length prefixed, in the order the text
/// declared. Deterministic, so the same text packs to the same bytes on every
/// machine and the digest means something.
pub fn pack(bundle: *const Bundle, out: []u8) Error!usize {
    var at: usize = 0;

    const write_u8 = struct {
        fn go(buffer: []u8, cursor: *usize, value: u8) Error!void {
            if (cursor.* + 1 > buffer.len) return Error.OutOfMemory;
            buffer[cursor.*] = value;
            cursor.* += 1;
        }
    }.go;
    const write_u16 = struct {
        fn go(buffer: []u8, cursor: *usize, value: u16) Error!void {
            if (cursor.* + 2 > buffer.len) return Error.OutOfMemory;
            std.mem.writeInt(u16, buffer[cursor.*..][0..2], value, .little);
            cursor.* += 2;
        }
    }.go;
    const write_u32 = struct {
        fn go(buffer: []u8, cursor: *usize, value: u32) Error!void {
            if (cursor.* + 4 > buffer.len) return Error.OutOfMemory;
            std.mem.writeInt(u32, buffer[cursor.*..][0..4], value, .little);
            cursor.* += 4;
        }
    }.go;
    const write_bytes = struct {
        fn go(buffer: []u8, cursor: *usize, value: []const u8) Error!void {
            if (cursor.* + value.len > buffer.len) return Error.OutOfMemory;
            @memcpy(buffer[cursor.*..][0..value.len], value);
            cursor.* += value.len;
        }
    }.go;

    try write_bytes(out, &at, "LIFEBNDL");
    try write_u8(out, &at, @intFromEnum(bundle.kind));
    try write_u16(out, &at, bundle.vintage);
    try write_u8(out, &at, bundle.publication_len);
    try write_bytes(out, &at, bundle.publication[0..bundle.publication_len]);
    try write_u32(out, &at, bundle.entry_count);

    var index: u32 = 0;
    while (index < bundle.entry_count) : (index += 1) {
        const entry = &bundle.entries[index];
        try write_u8(out, &at, entry.field_count);
        var field_index: u8 = 0;
        while (field_index < entry.field_count) : (field_index += 1) {
            const field = &entry.fields[field_index];
            try write_u8(out, &at, field.name_len);
            try write_bytes(out, &at, field.key());
            try write_u8(out, &at, field.value_len);
            try write_bytes(out, &at, field.text());
        }
    }
    return at;
}

/// The digest a save records beside a bundle, so a world loaded against
/// different content than it was saved with is caught rather than mysterious.
pub fn digest(bytes: []const u8) u64 {
    var h: u64 = 0xcbf29ce484222325;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

/// What the loader proves about a bundle before anything reads it: that it
/// said where its figures came from, and that the vintage is one the engine
/// still accepts.
pub fn checkSource(bundle: *const Bundle, report: *schema.Report) void {
    report.checked += 1;
    const source = bundle.source();
    if (!source.stated()) {
        report.note(.{ .problem = .missing_source, .kind = bundle.kind });
        return;
    }
    if (source.vintage < schema.oldest_accepted_vintage) {
        report.note(.{ .problem = .stale_source, .kind = bundle.kind, .detail = source.vintage });
    }
}

const testing = std.testing;

const sample =
    \\# A bundle a designer could write by hand.
    \\kind occupation
    \\source occupational wage statistics
    \\vintage 2026
    \\
    \\[cashier]
    \\id = 3
    \\title = cashier
    \\base_wage_cents = 1_600
    \\customer_facing = yes
    \\teaching = 5500
    \\
    \\[stocker]
    \\id = 6
    \\title = overnight stocker
    \\base_wage_cents = 1_900
    \\customer_facing = no
;

/// Every test owns its bundle on the heap, the way a host does.
fn parsed(text: []const u8, diagnostic: *Diagnostic) !*Bundle {
    const bundle = try testing.allocator.create(Bundle);
    errdefer testing.allocator.destroy(bundle);
    try parse(text, bundle, diagnostic);
    return bundle;
}

test "a bundle parses into entries and fields" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed(sample, &diagnostic);
    defer testing.allocator.destroy(bundle);
    try testing.expectEqual(schema.Kind.occupation, bundle.kind);
    try testing.expectEqual(@as(u16, 2026), bundle.vintage);
    try testing.expectEqual(@as(u32, 2), bundle.entry_count);

    const first = bundle.at(0).?;
    try testing.expectEqualStrings("cashier", first.text("title").?);
    try testing.expectEqual(@as(i64, 3), try first.integer("id"));
    try testing.expectEqual(@as(i64, 1600), try first.integer("base_wage_cents"));
    try testing.expect(first.flag("customer_facing"));
    try testing.expectEqual(fixed.fromBps(5500), try first.unitFromBps("teaching"));

    const second = bundle.at(1).?;
    try testing.expect(!second.flag("customer_facing"));
    try testing.expect(bundle.at(2) == null);
}

test "a bundle with no kind or no source is refused" {
    var diagnostic: Diagnostic = .{};
    const bundle = try testing.allocator.create(Bundle);
    defer testing.allocator.destroy(bundle);

    try testing.expectError(Error.MissingKind, parse("[a]\nid = 1\n", bundle, &diagnostic));
    try testing.expectEqual(Diagnostic.Problem.no_kind_declared, diagnostic.problem);

    try testing.expectError(Error.MissingSource, parse("kind region\n[a]\nid = 1\n", bundle, &diagnostic));
    try testing.expectEqual(Diagnostic.Problem.no_source_declared, diagnostic.problem);

    try testing.expectError(Error.UnknownKind, parse("kind spaceship\n", bundle, &diagnostic));
    try testing.expectEqual(Diagnostic.Problem.unknown_kind, diagnostic.problem);
}

test "a refusal names the line it happened on" {
    var diagnostic: Diagnostic = .{};
    const bad =
        \\kind region
        \\source census
        \\vintage 2026
        \\this line is not anything
    ;
    const bundle = try testing.allocator.create(Bundle);
    defer testing.allocator.destroy(bundle);
    try testing.expectError(Error.BadLine, parse(bad, bundle, &diagnostic));
    try testing.expectEqual(@as(u32, 4), diagnostic.line);
    try testing.expectEqual(Diagnostic.Problem.malformed_line, diagnostic.problem);

    const orphan =
        \\kind region
        \\source census
        \\vintage 2026
        \\id = 1
    ;
    try testing.expectError(Error.BadLine, parse(orphan, bundle, &diagnostic));
    try testing.expectEqual(Diagnostic.Problem.field_outside_an_entry, diagnostic.problem);
    try testing.expect(Diagnostic.Problem.field_outside_an_entry.label().len > 0);
}

test "a missing field is an error only when something reaches for it" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed(sample, &diagnostic);
    defer testing.allocator.destroy(bundle);
    const first = bundle.at(0).?;
    try testing.expect(first.text("colour") == null);
    try testing.expectError(Error.NoSuchField, first.integer("colour"));
    try testing.expect(!first.flag("colour"));
}

test "a value that is not a number says so" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed("kind region\nsource census\nvintage 2026\n[a]\nid = banana\n", &diagnostic);
    defer testing.allocator.destroy(bundle);
    try testing.expectError(Error.BadNumber, bundle.at(0).?.integer("id"));
}

test "packing is deterministic and the digest moves with the content" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed(sample, &diagnostic);
    defer testing.allocator.destroy(bundle);

    var first: [4096]u8 = undefined;
    var second: [4096]u8 = undefined;
    const a = try pack(bundle, &first);
    const b = try pack(bundle, &second);
    try testing.expectEqual(a, b);
    try testing.expectEqualSlices(u8, first[0..a], second[0..b]);
    try testing.expectEqual(digest(first[0..a]), digest(second[0..b]));

    // A different bundle digests differently.
    const changed = try parsed("kind occupation\nsource occupational wage statistics\nvintage 2026\n[cashier]\nid = 4\n", &diagnostic);
    defer testing.allocator.destroy(changed);
    var third: [4096]u8 = undefined;
    const c = try pack(changed, &third);
    try testing.expect(digest(first[0..a]) != digest(third[0..c]));
}

test "packing refuses a buffer that is too small rather than overrunning it" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed(sample, &diagnostic);
    defer testing.allocator.destroy(bundle);
    var tiny: [4]u8 = undefined;
    try testing.expectError(Error.OutOfMemory, pack(bundle, &tiny));
}

test "the source gate reads what the bundle declared" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed(sample, &diagnostic);
    defer testing.allocator.destroy(bundle);
    var report: schema.Report = .{};
    checkSource(bundle, &report);
    try testing.expect(report.clean());
    try testing.expectEqual(@as(usize, 0), report.len);

    const stale = try parsed("kind region\nsource an old almanac\nvintage 1994\n[a]\nid = 1\n", &diagnostic);
    defer testing.allocator.destroy(stale);
    var stale_report: schema.Report = .{};
    checkSource(stale, &stale_report);
    try testing.expectEqual(@as(usize, 1), stale_report.len);
    try testing.expectEqual(schema.Problem.stale_source, stale_report.slice()[0].problem);
    // Stale is reported and carried rather than fatal, so an old table can be
    // loaded while somebody finds a newer one.
    try testing.expect(stale_report.clean());
}

test "comments and blank lines are not content" {
    var diagnostic: Diagnostic = .{};
    const bundle = try parsed("# a note\nkind place\n\n# another\nsource census\nvintage 2026\n\n[one]\nid = 1\n", &diagnostic);
    defer testing.allocator.destroy(bundle);
    try testing.expectEqual(@as(u32, 1), bundle.entry_count);
}
