//! The ABI gate. Holds the header and the engine's own operation list to each
//! other, and holds both to a recorded baseline, so a surface change cannot
//! land while the version stands still.
const std = @import("std");
const abi = @import("core").abi;

const baseline_path = "tools/abi-baseline.txt";
const header_path = "include/life.h";

fn read(io: std.Io, arena: std.mem.Allocator, path: []const u8) ![]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 20));
}

/// Every life_ name the header declares, in the order it declares them.
fn headerOps(arena: std.mem.Allocator, header: []const u8) ![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, header, at, "life_")) |found| {
        at = found + 5;
        // Only at a word boundary: "life_" appears inside longer names too,
        // and matching there invents operations that do not exist.
        if (found > 0) {
            const before = header[found - 1];
            if (std.ascii.isAlphanumeric(before) or before == '_') continue;
        }
        // A declaration is a name followed by an open paren with no space.
        var end = found;
        while (end < header.len and (std.ascii.isAlphanumeric(header[end]) or header[end] == '_')) end += 1;
        if (end >= header.len or header[end] != '(') continue;
        const name = header[found..end];
        // Skip the typedef'd struct names, which are not operations.
        if (std.mem.endsWith(u8, name, "_desc") or std.mem.endsWith(u8, name, "_report")) continue;
        var already = false;
        for (out.items) |seen| {
            if (std.mem.eql(u8, seen, name)) already = true;
        }
        if (!already) try out.append(arena, name);
    }
    return out.toOwnedSlice(arena);
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;

    const header = read(io, arena, header_path) catch {
        std.debug.print("abi: cannot read {s}\n", .{header_path});
        return 2;
    };

    var failures: u32 = 0;
    const declared = try headerOps(arena, header);

    // Every operation the engine exports is declared in the header.
    for (abi.abi_functions) |name| {
        var found = false;
        for (declared) |candidate| {
            if (std.mem.eql(u8, candidate, name)) found = true;
        }
        if (!found) {
            std.debug.print("abi: {s} is exported but not declared in {s}\n", .{ name, header_path });
            failures += 1;
        }
    }

    // And every operation the header declares is one the engine exports.
    for (declared) |name| {
        var found = false;
        for (abi.abi_functions) |candidate| {
            if (std.mem.eql(u8, candidate, name)) found = true;
        }
        if (!found) {
            std.debug.print("abi: {s} is declared but not in abi_functions\n", .{name});
            failures += 1;
        }
    }

    // The baseline holds the version and every struct size, so an appended
    // field moves the number or fails here.
    var current: std.ArrayList(u8) = .empty;
    try current.print(arena, "version {d}\n", .{abi.life_abi_version()});
    var i: u32 = 0;
    while (i < abi.abi_surface_types.len) : (i += 1) {
        const name = abi.life_abi_struct_name(i).?;
        try current.print(arena, "struct {s} {d}\n", .{ std.mem.span(name), abi.life_abi_struct_bytes(i) });
    }
    for (abi.abi_functions) |name| try current.print(arena, "op {s}\n", .{name});

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    _ = args.next();
    var update = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--update")) update = true;
    }

    if (update) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = baseline_path, .data = current.items });
        std.debug.print("abi: baseline written, {d} ops, {d} structs\n", .{ abi.abi_functions.len, abi.abi_surface_types.len });
        return 0;
    }

    const baseline = read(io, arena, baseline_path) catch {
        std.debug.print("abi: no baseline at {s}; run zig build abi-update\n", .{baseline_path});
        return 2;
    };

    if (!std.mem.eql(u8, baseline, current.items)) {
        std.debug.print("abi: the surface moved against {s}\n", .{baseline_path});
        var baseline_lines = std.mem.splitScalar(u8, baseline, '\n');
        var current_lines = std.mem.splitScalar(u8, current.items, '\n');
        while (true) {
            const a = baseline_lines.next();
            const b = current_lines.next();
            if (a == null and b == null) break;
            const left = a orelse "";
            const right = b orelse "";
            if (!std.mem.eql(u8, left, right)) {
                std.debug.print("  was: {s}\n  now: {s}\n", .{ left, right });
            }
        }
        failures += 1;
    }

    std.debug.print("abi: {d} ops, {d} structs, version {d}, {d} failures\n", .{
        abi.abi_functions.len,
        abi.abi_surface_types.len,
        abi.life_abi_version(),
        failures,
    });
    return if (failures == 0) 0 else 1;
}
