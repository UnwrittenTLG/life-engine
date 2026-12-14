//! The library root. Every module the engine owns is reachable from here, and
//! the test block names each one so no file's tests go unrun.
pub const fixed = @import("fixed.zig");
pub const rng = @import("rng/split.zig");
pub const calendar = @import("time/calendar.zig");
pub const clock = @import("time/clock.zig");
pub const traits = @import("person/traits.zig");
pub const needs = @import("person/needs.zig");
pub const store = @import("person/store.zig");
pub const genetics = @import("person/genetics.zig");
pub const aging = @import("person/aging.zig");
pub const mortality = @import("person/mortality.zig");

test {
    _ = @import("fixed.zig");
    _ = @import("rng/split.zig");
    _ = @import("time/calendar.zig");
    _ = @import("time/clock.zig");
    _ = @import("person/traits.zig");
    _ = @import("person/needs.zig");
    _ = @import("person/store.zig");
    _ = @import("person/genetics.zig");
    _ = @import("person/aging.zig");
    _ = @import("person/mortality.zig");
}
