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

    // The static library a host links, and the one header it includes.
    const lib = b.addLibrary(.{
        .name = "life",
        .linkage = .static,
        .root_module = core,
    });
    lib.installHeader(b.path("include/life.h"), "life.h");
    b.installArtifact(lib);

    const shared = b.addLibrary(.{
        .name = "life",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("core/root.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const install_shared = b.addInstallArtifact(shared, .{});
    const shared_step = b.step("shared", "Build the shared library a host can load at run time");
    shared_step.dependOn(&install_shared.step);

    // Unit tests, under the leak checking allocator.
    const unit = b.addTest(.{ .root_module = core });
    const run_unit = b.addRunArtifact(unit);
    const test_step = b.step("test", "Run the unit tests under the leak checking allocator");
    test_step.dependOn(&run_unit.step);

    const harness = struct {
        name: []const u8,
        source: []const u8,
        description: []const u8,
    };
    const harnesses = [_]harness{
        .{ .name = "live", .source = "harness/live.zig", .description = "Live one life from birth to death, headless" },
        .{ .name = "determinism", .source = "harness/determinism.zig", .description = "Prove a seeded lifetime replays bit for bit" },
        .{ .name = "fuzz", .source = "harness/fuzz.zig", .description = "Run random lifetimes and assert the invariants" },
        .{ .name = "bench", .source = "harness/bench.zig", .description = "Measure the hot paths against population size" },
    };

    var runs: [harnesses.len]*std.Build.Step.Run = undefined;
    inline for (harnesses, 0..) |entry, i| {
        const module = b.createModule(.{
            .root_source_file = b.path(entry.source),
            .target = target,
            .optimize = optimize,
        });
        module.addImport("core", core);
        const exe = b.addExecutable(.{ .name = entry.name, .root_module = module });
        b.installArtifact(exe);
        const run = b.addRunArtifact(exe);
        run.step.dependOn(b.getInstallStep());
        runs[i] = run;
        const step = b.step(entry.name, entry.description);
        step.dependOn(&run.step);
    }

    // The command line, which is how a person drives the engine without a host.
    const cli_module = b.createModule(.{
        .root_source_file = b.path("tools/life.zig"),
        .target = target,
        .optimize = optimize,
    });
    cli_module.addImport("core", core);
    const cli = b.addExecutable(.{ .name = "life", .root_module = cli_module });
    b.installArtifact(cli);
    const run_cli = b.addRunArtifact(cli);
    run_cli.step.dependOn(b.getInstallStep());
    run_cli.addArg("run");
    // Arguments are given to the installed binary rather than through the
    // build graph: zig-out/bin/life run <seed> <region>.
    const cli_step = b.step("run", "Live one life through the life command");
    cli_step.dependOn(&run_cli.step);

    // The ABI gate, which holds the header and the engine to each other and
    // both to a recorded baseline.
    const abi_module = b.createModule(.{
        .root_source_file = b.path("tools/abi_check.zig"),
        .target = target,
        .optimize = optimize,
    });
    abi_module.addImport("core", core);
    const abi_exe = b.addExecutable(.{ .name = "abi-check", .root_module = abi_module });
    const run_abi = b.addRunArtifact(abi_exe);
    const abi_step = b.step("abi", "Check the header against the engine and the baseline");
    abi_step.dependOn(&run_abi.step);

    const run_abi_update = b.addRunArtifact(abi_exe);
    run_abi_update.addArg("--update");
    const abi_update_step = b.step("abi-update", "Record the current ABI surface as the baseline");
    abi_update_step.dependOn(&run_abi_update.step);

    // The C smoke test, which is the only real proof that the shipped header
    // and the engine agree: it compiles against life.h and links the library.
    const c_module = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true });
    c_module.addCSourceFile(.{ .file = b.path("tests/abi_smoke.c"), .flags = &.{ "-std=c99", "-Wall", "-Wextra", "-Werror" } });
    c_module.addIncludePath(b.path("include"));
    c_module.linkLibrary(lib);
    const c_smoke = b.addExecutable(.{ .name = "c-abi-smoke", .root_module = c_module });
    const run_c_smoke = b.addRunArtifact(c_smoke);
    const c_step = b.step("c-abi", "Compile and run a C host against the shipped header");
    c_step.dependOn(&run_c_smoke.step);

    // Everything that must be green before a push, in the order that fails
    // fastest first.
    const gate = b.step("gate", "Every gate that must be green before a push");
    gate.dependOn(test_step);
    gate.dependOn(abi_step);
    gate.dependOn(c_step);
    gate.dependOn(&runs[1].step); // determinism
    gate.dependOn(&runs[2].step); // fuzz
    gate.dependOn(&runs[0].step); // live
    gate.dependOn(&runs[3].step); // bench
}

fn enforcePinnedZig(b: *std.Build) void {
    const actual = @import("builtin").zig_version;
    const want = std.SemanticVersion.parse(pinned_zig) catch unreachable;
    if (actual.order(want) != .eq) {
        std.debug.print("life-engine builds with zig {s}; this is {f}\n", .{ pinned_zig, actual });
        b.default_step.dependOn(&b.addFail("wrong zig").step);
    }
}
