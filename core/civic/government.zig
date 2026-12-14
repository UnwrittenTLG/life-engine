//! Elections, offices and public services. Winning puts a player inside a
//! modelled institution with a budget and a docket, where decisions change the
//! region their own children grow up in.
//!
//! Institutions are modelled as they function, with sourced shapes, not as
//! arguments. There is no editorial here; a player reaches their own view.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Office = enum(u8) {
    none = 0,
    school_board = 1,
    city_council,
    mayor,
    county_commission,
    state_legislature,
    governor,
    house,
    senate,
    presidency,

    pub const count: usize = 10;

    pub fn label(o: Office) []const u8 {
        return switch (o) {
            .none => "no office",
            .school_board => "the school board",
            .city_council => "the city council",
            .mayor => "mayor",
            .county_commission => "the county commission",
            .state_legislature => "the state legislature",
            .governor => "governor",
            .house => "the house",
            .senate => "the senate",
            .presidency => "the presidency",
        };
    }

    pub fn minimumAge(o: Office) u16 {
        return switch (o) {
            .none => 0,
            .school_board, .city_council, .county_commission => 18,
            .mayor => 21,
            .state_legislature => 25,
            .house => 25,
            .governor => 30,
            .senate => 30,
            .presidency => 35,
        };
    }

    pub fn termYears(o: Office) u8 {
        return switch (o) {
            .none => 0,
            .school_board, .city_council, .county_commission, .house => 2,
            .mayor, .state_legislature => 4,
            .governor, .presidency => 4,
            .senate => 6,
        };
    }

    /// What a campaign costs to be credible, in cents. The number is the
    /// reason most people never run.
    pub fn campaignCostCents(o: Office) Cents {
        return switch (o) {
            .none => 0,
            .school_board => 400_000,
            .city_council => 2_500_000,
            .county_commission => 6_000_000,
            .mayor => 25_000_000,
            .state_legislature => 15_000_000,
            .governor => 900_000_000,
            .house => 180_000_000,
            .senate => 1_200_000_000,
            .presidency => 50_000_000_000,
        };
    }

    /// Signatures to get on the ballot at all.
    pub fn signaturesRequired(o: Office) u32 {
        return switch (o) {
            .none => 0,
            .school_board => 50,
            .city_council => 250,
            .county_commission => 500,
            .mayor => 1_500,
            .state_legislature => 1_000,
            .governor => 15_000,
            .house => 2_000,
            .senate => 20_000,
            .presidency => 100_000,
        };
    }

    /// What the office can actually move, which is what makes holding it
    /// different from winning it.
    pub fn budgetAuthorityCents(o: Office) Cents {
        return switch (o) {
            .none => 0,
            .school_board => 8_000_000_000,
            .city_council => 20_000_000_000,
            .county_commission => 45_000_000_000,
            .mayor => 120_000_000_000,
            .state_legislature => 300_000_000_000,
            .governor => 4_000_000_000_000,
            .house, .senate => 1_000_000_000_000,
            .presidency => 60_000_000_000_000,
        };
    }

    pub fn next(o: Office) Office {
        return switch (o) {
            .none => .school_board,
            .school_board => .city_council,
            .city_council => .mayor,
            .county_commission => .state_legislature,
            .mayor => .state_legislature,
            .state_legislature => .governor,
            .governor => .senate,
            .house => .senate,
            .senate => .presidency,
            .presidency => .presidency,
        };
    }
};

/// A campaign. Signatures, money, endorsements along the relationship graph, a
/// platform drawn from the candidate's own history, and debates handled by the
/// dialogue system.
pub const Campaign = struct {
    office: Office = .none,
    region_id: u16 = 1,
    signatures: u32 = 0,
    raised_cents: Cents = 0,
    /// Endorsements, which come from relationship edges rather than from
    /// nowhere.
    endorsements: u16 = 0,
    /// How well known the candidate already is.
    name_recognition: Fx = 0,
    /// How well the platform matches what this region actually wants, which
    /// the engine computes and does not judge.
    platform_fit: Fx = fixed.half,
    debates_won: u8 = 0,
    /// A record, which costs more in some races than others.
    has_record: bool = false,
    incumbent: bool = false,
};

pub const Ballot = struct {
    qualified: bool = false,
    reason: Reason = .qualified,

    pub const Reason = enum(u8) {
        qualified = 0,
        too_young,
        not_enough_signatures,
        not_enough_money,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .qualified => "on the ballot",
                .too_young => "below the age for this office",
                .not_enough_signatures => "not enough signatures",
                .not_enough_money => "not enough money to be credible",
            };
        }
    };
};

pub fn qualifies(campaign: Campaign, age_years: u16) Ballot {
    if (age_years < campaign.office.minimumAge()) return .{ .reason = .too_young };
    if (campaign.signatures < campaign.office.signaturesRequired()) return .{ .reason = .not_enough_signatures };
    // A tenth of the credible cost gets a name on a ballot, not a win.
    if (campaign.raised_cents * 10 < campaign.office.campaignCostCents()) return .{ .reason = .not_enough_money };
    return .{ .qualified = true };
}

/// The result. An electorate drawn from the region's own demographic profile,
/// weighted by money, name recognition, endorsements and fit.
pub fn election(campaign: Campaign, opponent_strength: Fx, seed: u64, subject: u64, tick: u64) bool {
    const money_share = fixed.unit(fixed.div(
        fixed.fromInt(@intCast(@min(@divTrunc(campaign.raised_cents, 100_000), 10_000))),
        fixed.fromInt(@intCast(@max(@divTrunc(campaign.office.campaignCostCents(), 100_000), 1))),
    ));
    const endorsement_share = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(campaign.endorsements, 40))), fixed.fromInt(40)));
    const debate_share = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(campaign.debates_won, 3))), fixed.fromInt(3)));

    var strength = fixed.unit(
        fixed.mul(money_share, fixed.fromBps(3000)) +
            fixed.mul(campaign.name_recognition, fixed.fromBps(1800)) +
            fixed.mul(endorsement_share, fixed.fromBps(1500)) +
            fixed.mul(campaign.platform_fit, fixed.fromBps(2200)) +
            fixed.mul(debate_share, fixed.fromBps(1000)),
    );
    if (campaign.incumbent) strength = fixed.unit(strength + fixed.fromBps(1200));
    if (campaign.has_record) strength = fixed.unit(strength - fixed.fromBps(1500));

    const h = rng.derive(seed, subject, tick, .household_event);
    const margin = strength - fixed.mul(opponent_strength, fixed.fromBps(8000));
    return rng.chance(h, fixed.unit(fixed.half + fixed.mul(margin, fixed.fromBps(5000))));
}

/// Holding the office: a budget divided between the things a region needs, and
/// the consequence of that division on the region itself.
pub const Allocation = struct {
    schools_bps: i64 = 2500,
    health_bps: i64 = 1500,
    housing_bps: i64 = 1000,
    transport_bps: i64 = 1500,
    safety_bps: i64 = 2000,
    services_bps: i64 = 1500,

    pub fn total(a: Allocation) i64 {
        return a.schools_bps + a.health_bps + a.housing_bps + a.transport_bps + a.safety_bps + a.services_bps;
    }

    pub fn valid(a: Allocation) bool {
        return a.total() == 10_000;
    }
};

/// What an allocation does to a region, over a term. Small, slow and real:
/// nobody fixes a school system in two years, and the engine does not pretend
/// otherwise.
pub fn applyToRegion(region: region_mod.Region, allocation: Allocation, terms: u8) region_mod.Region {
    var out = region;
    const scale: i64 = @min(terms, 8);

    const school_delta = @divTrunc((allocation.schools_bps - 2500) * scale, 40);
    const care_delta = @divTrunc((allocation.health_bps - 1500) * scale, 40);
    const rent_delta = @divTrunc((allocation.housing_bps - 1000) * scale, 60);
    const transit_delta = @divTrunc((allocation.transport_bps - 1500) * scale, 50);

    out.school_index = fixed.unit(out.school_index + fixed.fromBps(@intCast(school_delta)));
    out.care_index = fixed.unit(out.care_index + fixed.fromBps(@intCast(care_delta)));
    // More housing money, lower rents, which is the direction the evidence
    // points and is stated as a mechanic rather than an argument.
    out.rent_index = fixed.unit(out.rent_index - fixed.fromBps(@intCast(rent_delta)));
    out.car_dependence = fixed.unit(out.car_dependence - fixed.fromBps(@intCast(transit_delta)));
    return out;
}

/// Public services a person can actually use, which is what government is for
/// most of the people in the simulation most of the time.
pub const Service = enum(u8) {
    library = 0,
    public_school,
    public_transit,
    public_health_clinic,
    workforce_centre,
    legal_aid,
    food_assistance_office,
    housing_authority,
    veteran_services,
    dmv,
    court,
    parks,

    pub const count: usize = 12;

    pub fn label(s: Service) []const u8 {
        return switch (s) {
            .library => "the library",
            .public_school => "a public school",
            .public_transit => "public transit",
            .public_health_clinic => "a public health clinic",
            .workforce_centre => "a workforce centre",
            .legal_aid => "legal aid",
            .food_assistance_office => "the food assistance office",
            .housing_authority => "the housing authority",
            .veteran_services => "veteran services",
            .dmv => "the licensing office",
            .court => "the courthouse",
            .parks => "the parks",
        };
    }

    /// Whether this is one of the services that is a genuine route out of a
    /// hardship rather than a convenience.
    pub fn isLifeline(s: Service) bool {
        return switch (s) {
            .workforce_centre, .legal_aid, .food_assistance_office, .housing_authority, .public_health_clinic, .veteran_services => true,
            else => false,
        };
    }
};

/// Whether a service is reachable here, which is where rural and urban differ
/// most sharply for the people who need them most.
pub fn serviceAvailable(service: Service, region: region_mod.Region) bool {
    return switch (service) {
        .public_transit => region.car_dependence < fixed.fromBps(7000),
        .legal_aid, .housing_authority => region.kind == .urban_core or region.kind == .suburb,
        .public_health_clinic => region.care_index > fixed.fromBps(3000),
        else => true,
    };
}

const testing = std.testing;

test "every office and service is complete" {
    inline for (0..Office.count) |i| {
        const office: Office = @enumFromInt(i);
        try testing.expect(office.label().len > 0);
        if (office != .none) {
            try testing.expect(office.termYears() > 0);
            try testing.expect(office.minimumAge() >= 18);
            try testing.expect(office.campaignCostCents() > 0);
        }
    }
    inline for (0..Service.count) |i| {
        const service: Service = @enumFromInt(i);
        try testing.expect(service.label().len > 0);
    }
}

test "the ballot refuses for a reason" {
    const council: Campaign = .{ .office = .city_council, .signatures = 250, .raised_cents = 250_000 };
    try testing.expectEqual(Ballot.Reason.too_young, qualifies(council, 17).reason);
    try testing.expect(qualifies(council, 25).qualified);

    const unsigned: Campaign = .{ .office = .city_council, .signatures = 10, .raised_cents = 250_000 };
    try testing.expectEqual(Ballot.Reason.not_enough_signatures, qualifies(unsigned, 30).reason);

    const broke: Campaign = .{ .office = .mayor, .signatures = 2_000, .raised_cents = 1_000 };
    try testing.expectEqual(Ballot.Reason.not_enough_money, qualifies(broke, 40).reason);
}

test "the office ladder climbs from a school board to the top" {
    var office = Office.school_board;
    var steps: u32 = 0;
    while (office != .presidency and steps < 10) : (steps += 1) office = office.next();
    try testing.expectEqual(Office.presidency, office);
    try testing.expect(steps <= 6);
}

test "money, endorsements and fit all move an election" {
    const base: Campaign = .{ .office = .city_council, .signatures = 250, .raised_cents = 1_000_000, .platform_fit = fixed.half };

    var base_wins: u32 = 0;
    var funded_wins: u32 = 0;
    var endorsed_wins: u32 = 0;
    var trial: u64 = 0;
    while (trial < 600) : (trial += 1) {
        if (election(base, fixed.half, 3, trial, 1)) base_wins += 1;
        var funded = base;
        funded.raised_cents = 3_000_000;
        if (election(funded, fixed.half, 3, trial, 1)) funded_wins += 1;
        var endorsed = base;
        endorsed.endorsements = 40;
        if (election(endorsed, fixed.half, 3, trial, 1)) endorsed_wins += 1;
    }
    try testing.expect(funded_wins > base_wins);
    try testing.expect(endorsed_wins > base_wins);
}

test "an incumbent has an advantage and a record is a cost" {
    const base: Campaign = .{ .office = .mayor, .signatures = 1_500, .raised_cents = 25_000_000, .platform_fit = fixed.fromBps(6000) };
    var incumbent_wins: u32 = 0;
    var record_wins: u32 = 0;
    var plain_wins: u32 = 0;
    var trial: u64 = 0;
    while (trial < 600) : (trial += 1) {
        if (election(base, fixed.half, 7, trial, 1)) plain_wins += 1;
        var incumbent = base;
        incumbent.incumbent = true;
        if (election(incumbent, fixed.half, 7, trial, 1)) incumbent_wins += 1;
        var recorded = base;
        recorded.has_record = true;
        if (election(recorded, fixed.half, 7, trial, 1)) record_wins += 1;
    }
    try testing.expect(incumbent_wins > plain_wins);
    try testing.expect(record_wins < plain_wins);
    // And a record does not close the door: somebody with one still wins races.
    try testing.expect(record_wins > 0);
}

test "a budget has to add up" {
    const default: Allocation = .{};
    try testing.expect(default.valid());
    const broken: Allocation = .{ .schools_bps = 9000 };
    try testing.expect(!broken.valid());
}

test "funding a region's schools raises its school index over terms" {
    const before = region_mod.byId(3);
    const schools_first: Allocation = .{ .schools_bps = 4500, .health_bps = 1500, .housing_bps = 1000, .transport_bps = 500, .safety_bps = 1500, .services_bps = 1000 };
    try testing.expect(schools_first.valid());

    const after_one = applyToRegion(before, schools_first, 1);
    const after_four = applyToRegion(before, schools_first, 4);
    try testing.expect(after_one.school_index > before.school_index);
    try testing.expect(after_four.school_index > after_one.school_index);

    // And it is slow: nobody fixes a school system in one term.
    try testing.expect(after_one.school_index - before.school_index < fixed.fromBps(800));
}

test "the lifeline services are named and are not available everywhere" {
    var lifelines: u32 = 0;
    inline for (0..Service.count) |i| {
        const service: Service = @enumFromInt(i);
        if (service.isLifeline()) lifelines += 1;
    }
    try testing.expect(lifelines >= 5);

    const rural = region_mod.byId(3);
    const urban = region_mod.byId(0);
    try testing.expect(!serviceAvailable(.public_transit, rural));
    try testing.expect(serviceAvailable(.public_transit, urban));
    try testing.expect(!serviceAvailable(.legal_aid, rural));
    // The library is everywhere, which is why it is the route it is.
    try testing.expect(serviceAvailable(.library, rural));
}
