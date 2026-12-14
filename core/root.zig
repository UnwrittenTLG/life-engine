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
pub const names = @import("person/names.zig");
pub const family = @import("social/family.zig");
pub const relation = @import("social/relation.zig");
pub const memory = @import("social/memory.zig");
pub const household = @import("household/household.zig");
pub const timeline = @import("timeline/timeline.zig");
pub const region = @import("population/region.zig");
pub const world = @import("world/world.zig");
pub const snapshot = @import("persist/snapshot.zig");
pub const ledger = @import("money/ledger.zig");
pub const tax = @import("money/tax.zig");
pub const credit = @import("money/credit.zig");
pub const benefit = @import("money/benefit.zig");
pub const housing = @import("money/housing.zig");
pub const credential = @import("school/credential.zig");
pub const academics = @import("school/academics.zig");
pub const school = @import("school/school.zig");
pub const career = @import("work/career.zig");
pub const hire = @import("work/hire.zig");
pub const shift = @import("work/shift.zig");
pub const workplace = @import("work/workplace.zig");
pub const health = @import("health/health.zig");
pub const care = @import("health/care.zig");
pub const mind = @import("health/mind.zig");
pub const abi = @import("abi/abi.zig");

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
    _ = @import("person/names.zig");
    _ = @import("social/family.zig");
    _ = @import("social/relation.zig");
    _ = @import("social/memory.zig");
    _ = @import("household/household.zig");
    _ = @import("timeline/timeline.zig");
    _ = @import("population/region.zig");
    _ = @import("world/world.zig");
    _ = @import("persist/snapshot.zig");
    _ = @import("money/ledger.zig");
    _ = @import("money/tax.zig");
    _ = @import("money/credit.zig");
    _ = @import("money/benefit.zig");
    _ = @import("money/housing.zig");
    _ = @import("school/credential.zig");
    _ = @import("school/academics.zig");
    _ = @import("school/school.zig");
    _ = @import("work/career.zig");
    _ = @import("work/hire.zig");
    _ = @import("work/shift.zig");
    _ = @import("work/workplace.zig");
    _ = @import("health/health.zig");
    _ = @import("health/care.zig");
    _ = @import("health/mind.zig");
    _ = @import("abi/abi.zig");
}

// The exports are referenced from the root so the static library carries them.
comptime {
    _ = @import("money/ledger.zig");
    _ = @import("money/tax.zig");
    _ = @import("money/credit.zig");
    _ = @import("money/benefit.zig");
    _ = @import("money/housing.zig");
    _ = @import("school/credential.zig");
    _ = @import("school/academics.zig");
    _ = @import("school/school.zig");
    _ = @import("work/career.zig");
    _ = @import("work/hire.zig");
    _ = @import("work/shift.zig");
    _ = @import("work/workplace.zig");
    _ = @import("health/health.zig");
    _ = @import("health/care.zig");
    _ = @import("health/mind.zig");
    _ = @import("abi/abi.zig");
}
