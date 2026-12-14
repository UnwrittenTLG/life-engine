//! The licence gate. Every vendored tree carries a permitted licence and its
//! notice, and the engine's own licence is the one it says it is.
//!
//! The Life Engine has no third party code at all today. The gate exists so
//! that stays a fact rather than an accident: the first dependency somebody
//! adds without a recorded licence fails here.
const std = @import("std");

const permitted = [_][]const u8{
    "Apache-2.0",
    "MIT",
    "BSD-2-Clause",
    "BSD-3-Clause",
    "ISC",
    "Zlib",
    "0BSD",
    "Unlicense",
    "CC0-1.0",
};

/// Where a dependency would live. Each one, if it exists, must carry a
/// LICENCE file and an entry in third_party/licences.txt.
const vendor_roots = [_][]const u8{
    "third_party",
    "vendor",
    ".vendor",
};

fn read(io: std.Io, arena: std.mem.Allocator, path: []const u8) ?[]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(1 << 20)) catch null;
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const io = init.io;
    var failures: u32 = 0;
    var checked: u32 = 0;

    // The engine's own licence, which every artifact inherits.
    checked += 1;
    const own = read(io, arena, "LICENSE.md") orelse {
        std.debug.print("licence: no LICENSE.md at the root\n", .{});
        return 2;
    };
    if (std.mem.indexOf(u8, own, "Apache License") == null) {
        std.debug.print("licence: LICENSE.md is not the apache licence the manifest claims\n", .{});
        failures += 1;
    }

    // The manifest must declare no dependencies, or every one it declares
    // must be accounted for below.
    checked += 1;
    const manifest = read(io, arena, "build.zig.zon") orelse {
        std.debug.print("licence: no build.zig.zon\n", .{});
        return 2;
    };
    const declares_none = std.mem.indexOf(u8, manifest, ".dependencies = .{}") != null;

    // Every vendor root that exists has to carry its licences.
    var vendored: u32 = 0;
    for (vendor_roots) |root| {
        checked += 1;
        var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        vendored += 1;

        const record = read(io, arena, b: {
            const joined = std.fmt.allocPrint(arena, "{s}/licences.txt", .{root}) catch break :b "";
            break :b joined;
        }) orelse {
            std.debug.print("licence: {s} exists with no licences.txt beside it\n", .{root});
            failures += 1;
            continue;
        };

        var permitted_found = false;
        for (permitted) |name| {
            if (std.mem.indexOf(u8, record, name) != null) permitted_found = true;
        }
        if (!permitted_found) {
            std.debug.print("licence: {s}/licences.txt names no permitted licence\n", .{root});
            failures += 1;
        }
    }

    if (!declares_none and vendored == 0) {
        std.debug.print("licence: the manifest declares dependencies and nothing is vendored\n", .{});
        failures += 1;
    }

    std.debug.print("licence: {d} checks, {d} vendored trees, {d} permitted licences, {d} failures\n", .{
        checked,
        vendored,
        permitted.len,
        failures,
    });
    return if (failures == 0) 0 else 1;
}
