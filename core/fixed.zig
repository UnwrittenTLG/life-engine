//! Q16.16 fixed point. Every continuous value a branch can read is this type,
//! so a comparison decides the same way on every target and a replay cannot
//! drift.
const std = @import("std");

pub const Fx = i32;

pub const frac_bits: u5 = 16;
pub const one: Fx = 1 << frac_bits;
pub const half: Fx = one >> 1;
pub const zero: Fx = 0;

pub fn fromInt(v: i32) Fx {
    return v *% one;
}

pub fn toInt(v: Fx) i32 {
    return v >> frac_bits;
}

/// Only for authoring content and printing. Never called on a path a branch reads.
pub fn fromFloat(v: f64) Fx {
    return @intFromFloat(@round(v * @as(f64, one)));
}

pub fn toFloat(v: Fx) f64 {
    return @as(f64, @floatFromInt(v)) / @as(f64, one);
}

pub fn mul(a: Fx, b: Fx) Fx {
    const wide = @as(i64, a) * @as(i64, b);
    return @intCast(wide >> frac_bits);
}

pub fn div(a: Fx, b: Fx) Fx {
    if (b == 0) return if (a < 0) std.math.minInt(Fx) else std.math.maxInt(Fx);
    const wide = (@as(i64, a) << frac_bits);
    return @intCast(@divTrunc(wide, @as(i64, b)));
}

pub fn clamp(v: Fx, lo: Fx, hi: Fx) Fx {
    return @min(@max(v, lo), hi);
}

/// Clamped to the unit interval, which is where every trait, need and
/// probability lives.
pub fn unit(v: Fx) Fx {
    return clamp(v, 0, one);
}

pub fn lerp(a: Fx, b: Fx, t: Fx) Fx {
    return a + mul(b - a, unit(t));
}

/// Basis points, the unit every probability crosses an interface in.
pub fn toBps(v: Fx) i32 {
    return @intCast(@divTrunc(@as(i64, unit(v)) * 10_000, one));
}

pub fn fromBps(bps: i32) Fx {
    return @intCast(@divTrunc(@as(i64, bps) * one, 10_000));
}

test "unit interval round trips through basis points" {
    try std.testing.expectEqual(@as(i32, 0), toBps(0));
    try std.testing.expectEqual(@as(i32, 10_000), toBps(one));
    try std.testing.expectEqual(@as(i32, 5_000), toBps(half));
    try std.testing.expectEqual(half, fromBps(5_000));
}

test "multiply and divide stay inside the type" {
    try std.testing.expectEqual(half, mul(one, half));
    try std.testing.expectEqual(one, div(half, half));
    try std.testing.expectEqual(@as(Fx, 0), mul(0, one));
}

test "lerp clamps its parameter" {
    const a = fromInt(10);
    const b = fromInt(20);
    try std.testing.expectEqual(a, lerp(a, b, 0));
    try std.testing.expectEqual(b, lerp(a, b, one));
    try std.testing.expectEqual(b, lerp(a, b, one * 4));
}

test "division by zero saturates rather than trapping" {
    try std.testing.expectEqual(std.math.maxInt(Fx), div(one, 0));
    try std.testing.expectEqual(std.math.minInt(Fx), div(-one, 0));
}
