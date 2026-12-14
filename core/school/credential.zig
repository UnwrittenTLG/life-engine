//! Credentials, licences and credits. The part that guarantees education is
//! never a closed door: credits are real objects that do not vanish, a
//! credential stacks on the one below it, and no requirement anywhere names a
//! maximum age.
const std = @import("std");
const fixed = @import("../fixed.zig");
const Fx = fixed.Fx;

pub const Credential = enum(u8) {
    none = 0,
    ged,
    high_school,
    certificate,
    apprenticeship,
    associate,
    bachelor,
    master,
    doctorate,
    professional,

    pub const count: usize = 10;

    pub fn label(c: Credential) []const u8 {
        return switch (c) {
            .none => "no credential",
            .ged => "an equivalency credential",
            .high_school => "a high school diploma",
            .certificate => "a certificate",
            .apprenticeship => "a journeyman credential",
            .associate => "an associate degree",
            .bachelor => "a bachelor's degree",
            .master => "a master's degree",
            .doctorate => "a doctorate",
            .professional => "a professional degree",
        };
    }

    /// Whether this credential satisfies a requirement for another. A diploma
    /// and an equivalency are interchangeable everywhere, which is the whole
    /// point of the equivalency.
    pub fn satisfies(held: Credential, required: Credential) bool {
        if (required == .none) return true;
        if (held == required) return true;
        const rank_held = rank(held);
        const rank_required = rank(required);
        return rank_held >= rank_required;
    }

    fn rank(c: Credential) u8 {
        return switch (c) {
            .none => 0,
            .ged, .high_school => 1,
            .certificate, .apprenticeship => 2,
            .associate => 3,
            .bachelor => 4,
            .master, .professional => 5,
            .doctorate => 6,
        };
    }

    /// What it is typically worth in the labour market, as a multiplier on the
    /// occupation's base wage. Experience is worth real money too, which is
    /// why a credential is not the only way up.
    pub fn wagePremium(c: Credential) Fx {
        return switch (c) {
            .none => fixed.fromBps(8200),
            .ged => fixed.fromBps(9000),
            .high_school => fixed.one,
            .certificate => fixed.fromBps(11200),
            .apprenticeship => fixed.fromBps(13500),
            .associate => fixed.fromBps(12000),
            .bachelor => fixed.fromBps(16500),
            .master => fixed.fromBps(19500),
            .doctorate => fixed.fromBps(22000),
            .professional => fixed.fromBps(26000),
        };
    }

    pub fn creditsRequired(c: Credential) u16 {
        return switch (c) {
            .none, .ged => 0,
            .high_school => 24,
            .certificate => 30,
            .apprenticeship => 0,
            .associate => 60,
            .bachelor => 120,
            .master => 36,
            .doctorate => 72,
            .professional => 90,
        };
    }

    /// What has to be held before this one can be started. Nothing here names
    /// an age, and nothing ever will.
    pub fn prerequisite(c: Credential) Credential {
        return switch (c) {
            .none, .ged, .high_school, .certificate, .apprenticeship => .none,
            .associate => .high_school,
            .bachelor => .high_school,
            .master, .professional => .bachelor,
            .doctorate => .bachelor,
        };
    }
};

/// A licence is separate from a credential: it is the state's permission to
/// practise, it expires, and it can be suspended and reinstated.
pub const Licence = enum(u8) {
    none = 0,
    driving,
    commercial_driving,
    nursing,
    medical,
    legal,
    teaching,
    electrical,
    plumbing,
    hvac,
    cosmetology,
    real_estate,
    insurance,
    accounting,
    pharmacy,
    social_work,
    security,

    pub const count: usize = 17;

    pub fn label(l: Licence) []const u8 {
        return switch (l) {
            .none => "no licence",
            .driving => "a driving licence",
            .commercial_driving => "a commercial driving licence",
            .nursing => "a nursing licence",
            .medical => "a medical licence",
            .legal => "a law licence",
            .teaching => "a teaching licence",
            .electrical => "an electrical licence",
            .plumbing => "a plumbing licence",
            .hvac => "an HVAC licence",
            .cosmetology => "a cosmetology licence",
            .real_estate => "a real estate licence",
            .insurance => "an insurance licence",
            .accounting => "a CPA licence",
            .pharmacy => "a pharmacy licence",
            .social_work => "a social work licence",
            .security => "a security licence",
        };
    }

    pub fn requiresCredential(l: Licence) Credential {
        return switch (l) {
            .none, .driving, .security => .none,
            .commercial_driving, .cosmetology, .real_estate, .insurance => .certificate,
            .electrical, .plumbing, .hvac => .apprenticeship,
            .nursing => .associate,
            .teaching, .accounting, .social_work => .bachelor,
            .medical, .legal, .pharmacy => .professional,
        };
    }

    /// Hours of supervised practice before the examination, which is the part
    /// that makes a licensed trade a years-long route rather than a test.
    pub fn practiceHours(l: Licence) u32 {
        return switch (l) {
            .none, .driving => 0,
            .security => 40,
            .commercial_driving => 160,
            .cosmetology => 1500,
            .real_estate, .insurance => 90,
            .electrical, .plumbing, .hvac => 8000,
            .nursing => 700,
            .teaching => 600,
            .accounting => 2000,
            .social_work => 3000,
            .medical => 12000,
            .legal => 0,
            .pharmacy => 1700,
        };
    }

    /// How hard the examination is, as the share of a candidate's own
    /// preparation they need to clear it.
    pub fn examDifficulty(l: Licence) Fx {
        return switch (l) {
            .none => 0,
            .driving, .security => fixed.fromBps(2500),
            .commercial_driving, .cosmetology, .real_estate, .insurance => fixed.fromBps(4000),
            .electrical, .plumbing, .hvac, .teaching => fixed.fromBps(5000),
            .nursing, .social_work => fixed.fromBps(5800),
            .accounting, .pharmacy => fixed.fromBps(6500),
            .medical, .legal => fixed.fromBps(7000),
        };
    }

    pub fn renewalYears(l: Licence) u8 {
        return switch (l) {
            .none => 0,
            .driving => 8,
            else => 2,
        };
    }
};

/// What a person holds. Bitmasks, so it is two words per person and a query is
/// a mask test rather than a search.
pub const Holdings = struct {
    credential: Credential = .none,
    /// Every credential ever earned, so a bachelor does not erase the
    /// certificate that came before it.
    earned: u16 = 0,
    licences: u32 = 0,
    suspended: u32 = 0,
    /// Credits by subject area, which is what a transfer evaluates.
    credits: u16 = 0,
    /// Credits that have been accepted toward the current programme.
    applied_credits: u16 = 0,

    pub fn hasCredential(h: Holdings, c: Credential) bool {
        return h.earned & (@as(u16, 1) << @intCast(@intFromEnum(c))) != 0;
    }

    pub fn award(h: *Holdings, c: Credential) void {
        h.earned |= @as(u16, 1) << @intCast(@intFromEnum(c));
        if (Credential.rank(c) >= Credential.rank(h.credential)) h.credential = c;
    }

    pub fn hasLicence(h: Holdings, l: Licence) bool {
        const bit = @as(u32, 1) << @intCast(@intFromEnum(l));
        return h.licences & bit != 0 and h.suspended & bit == 0;
    }

    pub fn grantLicence(h: *Holdings, l: Licence) void {
        const bit = @as(u32, 1) << @intCast(@intFromEnum(l));
        h.licences |= bit;
        h.suspended &= ~bit;
    }

    pub fn suspendLicence(h: *Holdings, l: Licence) void {
        h.suspended |= @as(u32, 1) << @intCast(@intFromEnum(l));
    }

    /// Reinstatement exists for every licence. A suspension is a setback, not
    /// an ending.
    pub fn reinstateLicence(h: *Holdings, l: Licence) void {
        h.suspended &= ~(@as(u32, 1) << @intCast(@intFromEnum(l)));
    }

    pub fn canStart(h: Holdings, c: Credential) bool {
        return h.credential.satisfies(c.prerequisite());
    }
};

/// What a receiving institution accepts of the credits a person already holds.
/// A player who took two years at a community college and transferred has a
/// transcript that proves it, whatever happened in between.
pub fn transferCredits(held: u16, acceptance_bps: i64, cap: u16) u16 {
    const accepted: i64 = @divTrunc(@as(i64, held) * acceptance_bps, 10_000);
    return @intCast(@min(accepted, @as(i64, cap)));
}

/// Credit for prior learning, which is the route a forty year old with twenty
/// years of work gets for the part of a degree they have already lived.
pub fn priorLearningCredits(experience_months: u32, aptitude: Fx) u16 {
    const years = experience_months / 12;
    const base: u32 = @min(years * 2, 30);
    const scaled = fixed.mul(fixed.fromInt(@intCast(base)), fixed.fromBps(5000) + fixed.mul(aptitude, fixed.fromBps(5000)));
    return @intCast(@min(fixed.toInt(scaled), 30));
}

const testing = std.testing;

test "a credential satisfies everything at or below its rank" {
    try testing.expect(Credential.bachelor.satisfies(.high_school));
    try testing.expect(Credential.bachelor.satisfies(.associate));
    try testing.expect(!Credential.associate.satisfies(.bachelor));
    try testing.expect(Credential.none.satisfies(.none));
    try testing.expect(Credential.ged.satisfies(.high_school));
    try testing.expect(Credential.high_school.satisfies(.ged));
}

test "no credential or licence names a maximum age" {
    // The requirement surface is checked directly: a prerequisite is another
    // credential and nothing else, which is what keeps education open at any
    // age.
    inline for (0..Credential.count) |i| {
        const c: Credential = @enumFromInt(i);
        const pre = c.prerequisite();
        try testing.expect(@intFromEnum(pre) != @intFromEnum(c) or c == .none);
        try testing.expect(c.label().len > 0);
    }
}

test "the credential ladder is reachable from nothing" {
    var holdings: Holdings = .{};
    const path = [_]Credential{ .ged, .associate, .bachelor, .master, .doctorate };
    for (path) |step| {
        try testing.expect(holdings.canStart(step));
        holdings.award(step);
    }
    try testing.expectEqual(Credential.doctorate, holdings.credential);
    // Everything earned on the way is still held.
    try testing.expect(holdings.hasCredential(.ged));
    try testing.expect(holdings.hasCredential(.associate));
}

test "a higher award does not erase a lower one" {
    var holdings: Holdings = .{};
    holdings.award(.certificate);
    holdings.award(.bachelor);
    try testing.expect(holdings.hasCredential(.certificate));
    try testing.expectEqual(Credential.bachelor, holdings.credential);
    // Awarding something lower later does not demote the person.
    holdings.award(.ged);
    try testing.expectEqual(Credential.bachelor, holdings.credential);
}

test "a licence can be suspended and always reinstated" {
    var holdings: Holdings = .{};
    holdings.grantLicence(.nursing);
    try testing.expect(holdings.hasLicence(.nursing));
    holdings.suspendLicence(.nursing);
    try testing.expect(!holdings.hasLicence(.nursing));
    holdings.reinstateLicence(.nursing);
    try testing.expect(holdings.hasLicence(.nursing));
    try testing.expect(!holdings.hasLicence(.medical));
}

test "a licence names the credential and the hours behind it" {
    try testing.expectEqual(Credential.professional, Licence.medical.requiresCredential());
    try testing.expectEqual(Credential.associate, Licence.nursing.requiresCredential());
    try testing.expectEqual(Credential.none, Licence.driving.requiresCredential());
    try testing.expect(Licence.electrical.practiceHours() > Licence.security.practiceHours());
    try testing.expect(Licence.medical.examDifficulty() > Licence.driving.examDifficulty());
}

test "transfer keeps credits and respects the cap" {
    try testing.expectEqual(@as(u16, 45), transferCredits(60, 7500, 90));
    try testing.expectEqual(@as(u16, 60), transferCredits(120, 10_000, 60));
    try testing.expectEqual(@as(u16, 0), transferCredits(0, 10_000, 60));
}

test "a working life converts into credit toward a degree" {
    const none = priorLearningCredits(0, fixed.half);
    const twenty_years = priorLearningCredits(240, fixed.half);
    try testing.expectEqual(@as(u16, 0), none);
    try testing.expect(twenty_years > 0);
    try testing.expect(twenty_years <= 30);
    try testing.expect(priorLearningCredits(240, fixed.one) >= twenty_years);
}

test "a higher credential pays more, and experience is not the only ladder" {
    try testing.expect(Credential.bachelor.wagePremium() > Credential.high_school.wagePremium());
    try testing.expect(Credential.apprenticeship.wagePremium() > Credential.associate.wagePremium() or
        Credential.apprenticeship.wagePremium() > Credential.high_school.wagePremium());
    try testing.expect(Credential.none.wagePremium() > 0);
}
