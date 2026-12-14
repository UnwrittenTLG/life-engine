//! The civil calendar, in integers. A tick is a minute since the epoch, and
//! every date question is answered by arithmetic rather than by a platform clock.
const std = @import("std");

pub const minutes_per_hour: u64 = 60;
pub const minutes_per_day: u64 = 24 * 60;
pub const days_per_week: u32 = 7;

/// The engine's day zero is 1900-01-01. A save that opens in the 2020s holds
/// people born a century earlier, so an epoch at 1970 would make a ninety year
/// old unrepresentable. The civil arithmetic below stays on the standard
/// 1970 pivot and the engine's own minutes are offset from it.
pub const epoch_year: i32 = 1900;
pub const epoch_civil_day: i64 = -25567;

pub const Date = struct {
    year: i32,
    month: u8,
    day: u8,
};

pub const Weekday = enum(u8) {
    sunday = 0,
    monday,
    tuesday,
    wednesday,
    thursday,
    friday,
    saturday,

    pub fn isWeekend(w: Weekday) bool {
        return w == .saturday or w == .sunday;
    }
};

pub fn isLeap(year: i32) bool {
    return (@rem(year, 4) == 0 and @rem(year, 100) != 0) or @rem(year, 400) == 0;
}

pub fn daysInMonth(year: i32, month: u8) u8 {
    return switch (month) {
        1, 3, 5, 7, 8, 10, 12 => 31,
        4, 6, 9, 11 => 30,
        2 => if (isLeap(year)) 29 else 28,
        else => 0,
    };
}

/// Days since the epoch for a civil date.
pub fn daysFromCivil(date: Date) i64 {
    var y: i64 = date.year;
    const m: i64 = date.month;
    const d: i64 = date.day;
    y -= if (m <= 2) 1 else 0;
    const era = @divFloor(y, 400);
    const yoe = y - era * 400;
    const mp = @mod(m + 9, 12);
    const doy = @divTrunc(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divTrunc(yoe, 4) - @divTrunc(yoe, 100) + doy;
    return era * 146097 + doe - 719468;
}

/// The civil date for a day since the epoch.
pub fn civilFromDays(days: i64) Date {
    var z = days + 719468;
    const era = @divFloor(z, 146097);
    z -= era * 146097;
    const doe = z;
    const yoe = @divTrunc(doe - @divTrunc(doe, 1460) + @divTrunc(doe, 36524) - @divTrunc(doe, 146096), 365);
    const y = yoe + era * 400;
    const doy = doe - (365 * yoe + @divTrunc(yoe, 4) - @divTrunc(yoe, 100));
    const mp = @divTrunc(5 * doy + 2, 153);
    const d = doy - @divTrunc(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    return .{
        .year = @intCast(y + @as(i64, if (m <= 2) 1 else 0)),
        .month = @intCast(m),
        .day = @intCast(d),
    };
}

pub fn minuteOfDate(date: Date) u64 {
    const days = daysFromCivil(date) - epoch_civil_day;
    std.debug.assert(days >= 0);
    return @as(u64, @intCast(days)) * minutes_per_day;
}

pub fn dateOfMinute(minute: u64) Date {
    return civilFromDays(civilDayOfMinute(minute));
}

/// The standard 1970 pivot day for an engine minute, which is what every
/// calendar rule below is written against.
pub fn civilDayOfMinute(minute: u64) i64 {
    return @as(i64, @intCast(minute / minutes_per_day)) + epoch_civil_day;
}

pub fn dayOfMinute(minute: u64) u64 {
    return minute / minutes_per_day;
}

pub fn minuteOfDay(minute: u64) u32 {
    return @intCast(minute % minutes_per_day);
}

pub fn hourOfMinute(minute: u64) u8 {
    return @intCast(minuteOfDay(minute) / 60);
}

/// Takes a day on the 1970 pivot, where 1970-01-01 was a thursday.
pub fn weekdayOf(civil_day: i64) Weekday {
    return @enumFromInt(@as(u8, @intCast(@mod(civil_day + 4, 7))));
}

/// Takes a day since the engine's own epoch.
pub fn weekdayOfDay(day: u64) Weekday {
    return weekdayOf(@as(i64, @intCast(day)) + epoch_civil_day);
}

pub fn weekdayOfMinute(minute: u64) Weekday {
    return weekdayOf(civilDayOfMinute(minute));
}

/// Whole years between two minutes, which is what an age is.
pub fn yearsBetween(from: u64, to: u64) u32 {
    if (to <= from) return 0;
    const a = dateOfMinute(from);
    const b = dateOfMinute(to);
    var years: i32 = b.year - a.year;
    if (b.month < a.month or (b.month == a.month and b.day < a.day)) years -= 1;
    return @intCast(@max(years, 0));
}

/// The month index since the epoch, which is the quantum the bulk cadence runs on.
pub fn monthIndex(minute: u64) u32 {
    const d = dateOfMinute(minute);
    return @intCast((d.year - epoch_year) * 12 + @as(i32, d.month) - 1);
}

/// Federal holidays that move a school or a workplace. Observed dates are not
/// resolved here; a place decides what it does with the day.
pub const Holiday = enum {
    new_year,
    martin_luther_king,
    presidents,
    memorial,
    juneteenth,
    independence,
    labor,
    columbus,
    veterans,
    thanksgiving,
    christmas,
};

fn nthWeekdayOfMonth(year: i32, month: u8, weekday: Weekday, nth: u32) u8 {
    const first = daysFromCivil(.{ .year = year, .month = month, .day = 1 });
    const first_wd = @intFromEnum(weekdayOf(first));
    const want = @intFromEnum(weekday);
    const delta = @mod(@as(i32, want) - @as(i32, first_wd), 7);
    return @intCast(1 + @as(u32, @intCast(delta)) + (nth - 1) * 7);
}

fn lastWeekdayOfMonth(year: i32, month: u8, weekday: Weekday) u8 {
    const len = daysInMonth(year, month);
    const last = daysFromCivil(.{ .year = year, .month = month, .day = len });
    const last_wd = @intFromEnum(weekdayOf(last));
    const want = @intFromEnum(weekday);
    const back = @mod(@as(i32, last_wd) - @as(i32, want), 7);
    return @intCast(@as(i32, len) - back);
}

pub fn holidayOn(date: Date) ?Holiday {
    return switch (date.month) {
        1 => if (date.day == 1) .new_year else if (date.day == nthWeekdayOfMonth(date.year, 1, .monday, 3)) .martin_luther_king else null,
        2 => if (date.day == nthWeekdayOfMonth(date.year, 2, .monday, 3)) .presidents else null,
        5 => if (date.day == lastWeekdayOfMonth(date.year, 5, .monday)) .memorial else null,
        6 => if (date.day == 19) .juneteenth else null,
        7 => if (date.day == 4) .independence else null,
        9 => if (date.day == nthWeekdayOfMonth(date.year, 9, .monday, 1)) .labor else null,
        10 => if (date.day == nthWeekdayOfMonth(date.year, 10, .monday, 2)) .columbus else null,
        11 => if (date.day == 11) .veterans else if (date.day == nthWeekdayOfMonth(date.year, 11, .thursday, 4)) .thanksgiving else null,
        12 => if (date.day == 25) .christmas else null,
        else => null,
    };
}

/// The school year, which drives enrolment, terms and the summer a child
/// actually feels. Term boundaries are the same shape in every region; a
/// region shifts them by its own offset.
pub const SchoolTerm = enum { fall, spring, summer };

pub fn schoolTerm(date: Date) SchoolTerm {
    return switch (date.month) {
        8, 9, 10, 11, 12 => .fall,
        1, 2, 3, 4, 5 => .spring,
        else => .summer,
    };
}

pub fn inSchoolSession(date: Date) bool {
    if (schoolTerm(date) == .summer) return false;
    if (date.month == 8 and date.day < 15) return false;
    if (date.month == 5 and date.day > 25) return false;
    if (date.month == 12 and date.day > 20) return false;
    if (date.month == 1 and date.day < 5) return false;
    return true;
}

/// Pay periods. A wage arriving on a schedule rather than on the minute it is
/// earned is the pressure a character with no buffer actually lives under.
pub const PayPeriod = enum(u8) { weekly, biweekly, semimonthly, monthly };

pub fn isPayday(period: PayPeriod, minute: u64) bool {
    const date = dateOfMinute(minute);
    const day = dayOfMinute(minute);
    return switch (period) {
        .weekly => weekdayOfMinute(minute) == .friday,
        .biweekly => weekdayOfMinute(minute) == .friday and (day / 7) % 2 == 0,
        .semimonthly => date.day == 15 or date.day == daysInMonth(date.year, date.month),
        .monthly => date.day == daysInMonth(date.year, date.month),
    };
}

test "civil dates round trip across four centuries" {
    var day: i64 = -36500;
    while (day < 109500) : (day += 7) {
        const date = civilFromDays(day);
        try std.testing.expectEqual(day, daysFromCivil(date));
    }
}

test "the pivot is a thursday and the engine epoch is a monday" {
    try std.testing.expectEqual(@as(i64, 0), daysFromCivil(.{ .year = 1970, .month = 1, .day = 1 }));
    try std.testing.expectEqual(Weekday.thursday, weekdayOf(0));
    try std.testing.expectEqual(@as(i64, epoch_civil_day), daysFromCivil(.{ .year = 1900, .month = 1, .day = 1 }));
    try std.testing.expectEqual(Weekday.monday, weekdayOfDay(0));
}

test "a person born before 1970 is representable" {
    const born = minuteOfDate(.{ .year = 1925, .month = 3, .day = 4 });
    const date = dateOfMinute(born);
    try std.testing.expectEqual(@as(i32, 1925), date.year);
    try std.testing.expectEqual(@as(u8, 3), date.month);
    try std.testing.expectEqual(@as(u8, 4), date.day);
    try std.testing.expectEqual(@as(u32, 101), yearsBetween(born, minuteOfDate(.{ .year = 2026, .month = 12, .day = 11 })));
}

test "a known date lands on its real weekday" {
    try std.testing.expectEqual(Weekday.friday, weekdayOfMinute(minuteOfDate(.{ .year = 2026, .month = 12, .day = 11 })));
    try std.testing.expectEqual(Weekday.wednesday, weekdayOfMinute(minuteOfDate(.{ .year = 2000, .month = 1, .day = 5 })));
}

test "leap years follow the rule" {
    try std.testing.expect(isLeap(2024));
    try std.testing.expect(!isLeap(2023));
    try std.testing.expect(!isLeap(1900));
    try std.testing.expect(isLeap(2000));
    try std.testing.expectEqual(@as(u8, 29), daysInMonth(2024, 2));
    try std.testing.expectEqual(@as(u8, 28), daysInMonth(2023, 2));
}

test "age counts whole years and respects the birthday" {
    const born = minuteOfDate(.{ .year = 2000, .month = 6, .day = 15 });
    try std.testing.expectEqual(@as(u32, 0), yearsBetween(born, born));
    try std.testing.expectEqual(@as(u32, 17), yearsBetween(born, minuteOfDate(.{ .year = 2018, .month = 6, .day = 14 })));
    try std.testing.expectEqual(@as(u32, 18), yearsBetween(born, minuteOfDate(.{ .year = 2018, .month = 6, .day = 15 })));
}

test "holidays land on their rule" {
    try std.testing.expectEqual(Holiday.thanksgiving, holidayOn(.{ .year = 2026, .month = 11, .day = 26 }).?);
    try std.testing.expectEqual(Holiday.independence, holidayOn(.{ .year = 2026, .month = 7, .day = 4 }).?);
    try std.testing.expectEqual(Holiday.memorial, holidayOn(.{ .year = 2026, .month = 5, .day = 25 }).?);
    try std.testing.expectEqual(Holiday.labor, holidayOn(.{ .year = 2026, .month = 9, .day = 7 }).?);
    try std.testing.expect(holidayOn(.{ .year = 2026, .month = 3, .day = 3 }) == null);
}

test "school is out in july and in session in october" {
    try std.testing.expect(!inSchoolSession(.{ .year = 2026, .month = 7, .day = 10 }));
    try std.testing.expect(inSchoolSession(.{ .year = 2026, .month = 10, .day = 10 }));
    try std.testing.expect(!inSchoolSession(.{ .year = 2026, .month = 12, .day = 28 }));
}

test "a biweekly payday lands every other friday" {
    var count: u32 = 0;
    var day: u64 = 0;
    while (day < 28) : (day += 1) {
        if (isPayday(.biweekly, day * minutes_per_day)) count += 1;
    }
    try std.testing.expectEqual(@as(u32, 2), count);
}
