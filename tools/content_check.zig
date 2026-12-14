//! The content gate. Holds every authored bundle, the engine's own defaults
//! included, to its declared schema, and prints what it found rather than
//! exiting quietly.
const std = @import("std");
const life = @import("core");

pub fn main() !u8 {
    var report: life.content.Report = .{};
    life.content.validateAll(&report, true);

    for (report.slice()) |finding| {
        std.debug.print("content: {s}: {s} at entry {d}\n", .{
            finding.kind.label(),
            finding.problem.label(),
            finding.entry_id,
        });
    }

    std.debug.print("content: {d} entries checked, {d} findings, {d} fatal\n", .{
        report.checked,
        report.len,
        report.fatal_count,
    });
    return if (report.clean()) 0 else 1;
}
