const std = @import("std");

const pinned_zig = "0.17.1";

pub fn build(b: *std.Build) void {
    enforcePinnedZig(b);

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core = b.createModule(.{
        .root_source_file = b.path("core/root.zig"),
        .target = target,
        .optimize = optimize,
    });

    const lib = b.addLibrary(.{
        .name = "life",
        .linkage = .static,
        .root_module = core,
    });
    lib.installHeader(b.path("include/life.h"), "life.h");
    b.installArtifact(lib);

    const unit = b.addTest(.{ .root_module = core });
    const run_unit = b.addRunArtifact(unit);
    const test_step = b.step("test", "Run the unit tests under the leak-checking allocator");
    test_step.dependOn(&run_unit.step);

    const gate = b.step("gate", "Everything that must be green before a push");
    gate.dependOn(test_step);
}

fn enforcePinnedZig(b: *std.Build) void {
    const actual = @import("builtin").zig_version;
    const want = std.SemanticVersion.parse(pinned_zig) catch unreachable;
    if (actual.order(want) != .eq) {
        std.debug.print(
            "life-engine builds with zig {s}; this is {}\n",
            .{ pinned_zig, actual },
        );
        b.default_step.dependOn(&b.addFail("wrong zig").step);
    }
}
