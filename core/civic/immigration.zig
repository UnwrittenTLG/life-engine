//! Status, and what happens when it ends. The part of the American story the
//! rest of the engine had no words for: arriving, working, waiting, losing a
//! status nobody chose to lose, and either making a life here or not.
//!
//! No agency, programme or form is named. The engine holds what a status
//! permits, what it costs, how long it lasts and what it turns into, because
//! those are the mechanics; the names are a host's and a lawyer's.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

/// What somebody holds. Ordered roughly from most secure to least, which is
/// also the order most lives move through in reverse.
pub const Status = enum(u8) {
    citizen_by_birth = 0,
    citizen_naturalised,
    permanent_resident,
    conditional_resident,
    /// Granted protection after arriving and asking for it.
    protected,
    refugee,
    /// Brought as a child, no status of their own, permitted to stay and work
    /// for now and only for now.
    deferred_as_a_child,
    /// Protected because of what is happening where they came from, renewed
    /// in blocks and withdrawn by a decision nobody in the simulation makes.
    temporary_protected,
    work_visa_specialty,
    work_visa_transfer,
    work_visa_seasonal,
    work_visa_investor,
    student_visa,
    exchange_visa,
    visitor_visa,
    /// Asked for protection and waiting, which can take years.
    asylum_pending,
    /// Let in for a specific reason, for a specific while.
    humanitarian_parole,
    /// A status that ran out.
    overstayed,
    /// Arrived without being inspected at all.
    entered_without_inspection,
    /// A status that was taken away.
    out_of_status,
    /// In proceedings, which is a status of its own because of what it stops.
    in_proceedings,
    removed,
    departed_voluntarily,
    renounced,

    pub const count: usize = 24;

    pub fn label(s: Status) []const u8 {
        return switch (s) {
            .citizen_by_birth => "a citizen by birth",
            .citizen_naturalised => "a naturalised citizen",
            .permanent_resident => "a permanent resident",
            .conditional_resident => "a conditional resident",
            .protected => "granted protection",
            .refugee => "resettled",
            .deferred_as_a_child => "deferred action, brought here as a child",
            .temporary_protected => "temporary protection",
            .work_visa_specialty => "a specialty work visa",
            .work_visa_transfer => "an intracompany transfer",
            .work_visa_seasonal => "a seasonal work visa",
            .work_visa_investor => "an investor visa",
            .student_visa => "a student visa",
            .exchange_visa => "an exchange visa",
            .visitor_visa => "a visitor visa",
            .asylum_pending => "waiting on a protection claim",
            .humanitarian_parole => "humanitarian parole",
            .overstayed => "a status that ran out",
            .entered_without_inspection => "arrived without inspection",
            .out_of_status => "out of status",
            .in_proceedings => "in removal proceedings",
            .removed => "removed",
            .departed_voluntarily => "left on their own terms",
            .renounced => "renounced their citizenship",
        };
    }

    /// Whether the status is permanent in itself. Everything else expires,
    /// renews, or is withdrawn by somebody else's decision.
    pub fn permanent(s: Status) bool {
        return switch (s) {
            .citizen_by_birth, .citizen_naturalised, .permanent_resident => true,
            else => false,
        };
    }

    /// Whether somebody may work at all. This is the single most consequential
    /// fact about a status and the one the rest of the engine reads.
    pub fn mayWork(s: Status) bool {
        return switch (s) {
            .citizen_by_birth, .citizen_naturalised, .permanent_resident, .conditional_resident => true,
            .protected, .refugee, .deferred_as_a_child, .temporary_protected => true,
            .work_visa_specialty, .work_visa_transfer, .work_visa_seasonal, .work_visa_investor => true,
            // A student may work a little, on campus, which the hours cap below
            // is what actually models.
            .student_visa, .exchange_visa => true,
            .asylum_pending => true,
            .humanitarian_parole => true,
            .visitor_visa, .overstayed, .entered_without_inspection, .out_of_status => false,
            .in_proceedings, .removed, .departed_voluntarily, .renounced => false,
        };
    }

    /// Whether the work has to be for one named employer, which is what makes
    /// a bad job on a work visa so hard to leave.
    pub fn tiedToOneEmployer(s: Status) bool {
        return switch (s) {
            .work_visa_specialty, .work_visa_transfer, .work_visa_seasonal => true,
            else => false,
        };
    }

    /// The hours a week the status permits, where it caps them.
    pub fn hoursCap(s: Status) u8 {
        return switch (s) {
            .student_visa, .exchange_visa => 20,
            else => 60,
        };
    }

    /// Whether somebody works anyway, without permission, which a great many
    /// people do and which the engine models rather than pretending away. It
    /// pays cash, carries no protection, and counts for nothing afterwards.
    pub fn worksWithoutPermission(s: Status) bool {
        return switch (s) {
            .overstayed, .entered_without_inspection, .out_of_status => true,
            else => false,
        };
    }

    /// Whether the status can be built on: adjusted, extended, or turned into
    /// something that lasts.
    pub fn hasAWayUp(s: Status) bool {
        return switch (s) {
            .removed, .departed_voluntarily, .renounced => false,
            else => true,
        };
    }

    /// Months before it has to be renewed or it is gone. Zero is permanent.
    pub fn durationMonths(s: Status) u16 {
        return switch (s) {
            .citizen_by_birth, .citizen_naturalised, .permanent_resident => 0,
            .conditional_resident => 24,
            .protected, .refugee => 12,
            .deferred_as_a_child => 24,
            .temporary_protected => 18,
            .work_visa_specialty => 36,
            .work_visa_transfer => 36,
            .work_visa_seasonal => 10,
            .work_visa_investor => 60,
            .student_visa => 48,
            .exchange_visa => 24,
            .visitor_visa => 6,
            .asylum_pending => 60,
            .humanitarian_parole => 24,
            else => 0,
        };
    }

    /// What renewing costs, in cents, which for a household on one wage is a
    /// real decision and not a formality.
    pub fn renewalCostCents(s: Status) Cents {
        return switch (s) {
            .deferred_as_a_child => 55_500,
            .temporary_protected => 54_500,
            .work_visa_specialty, .work_visa_transfer => 46_000,
            .work_visa_seasonal => 46_000,
            .work_visa_investor => 48_000,
            .student_visa, .exchange_visa => 35_000,
            .conditional_resident => 75_000,
            .protected, .refugee, .asylum_pending => 0,
            .visitor_visa => 37_000,
            .humanitarian_parole => 63_000,
            else => 0,
        };
    }

    /// Whether this status counts toward the years a naturalisation needs.
    pub fn countsTowardNaturalisation(s: Status) bool {
        return s == .permanent_resident or s == .conditional_resident;
    }
};

/// Where somebody was born, as the engine needs it: not a country, but the
/// length of the queue that country's people stand in. The backlog is the
/// mechanic, and for some countries it is measured in decades.
pub const Origin = enum(u8) {
    no_backlog = 0,
    short_backlog,
    long_backlog,
    decades_long_backlog,

    pub const count: usize = 4;

    pub fn label(o: Origin) []const u8 {
        return switch (o) {
            .no_backlog => "a country with no queue to speak of",
            .short_backlog => "a country with a few years' queue",
            .long_backlog => "a country with a decade's queue",
            .decades_long_backlog => "a country where the queue is longer than a working life",
        };
    }

    /// Years in the queue before a sponsored permanent residence is reachable.
    /// The longest of these is not an exaggeration.
    pub fn queueYears(o: Origin) u16 {
        return switch (o) {
            .no_backlog => 2,
            .short_backlog => 6,
            .long_backlog => 14,
            .decades_long_backlog => 60,
        };
    }
};

/// Who is asking for somebody to be allowed to stay.
pub const Sponsor = enum(u8) {
    none = 0,
    employer,
    spouse_citizen,
    spouse_resident,
    parent_citizen,
    child_citizen,
    sibling_citizen,
    self_petition,

    pub const count: usize = 8;

    pub fn label(s: Sponsor) []const u8 {
        return switch (s) {
            .none => "nobody",
            .employer => "an employer",
            .spouse_citizen => "a spouse who is a citizen",
            .spouse_resident => "a spouse who is a resident",
            .parent_citizen => "a parent who is a citizen",
            .child_citizen => "a child who is a citizen",
            .sibling_citizen => "a sibling who is a citizen",
            .self_petition => "themselves",
        };
    }

    /// How much the queue is shortened by who is asking. A citizen spouse is
    /// the shortest route there is; a sibling is the longest.
    pub fn queueFactorBps(s: Sponsor) i64 {
        return switch (s) {
            .none => 10_000,
            .spouse_citizen, .parent_citizen => 1_500,
            .child_citizen => 2_000,
            .spouse_resident => 5_000,
            .employer => 6_000,
            .self_petition => 7_000,
            .sibling_citizen => 14_000,
        };
    }

    /// What the petition itself costs the person or their sponsor.
    pub fn costCents(s: Sponsor) Cents {
        return switch (s) {
            .none => 0,
            .employer => 400_000,
            .self_petition => 170_000,
            else => 153_500,
        };
    }
};

/// Everything a person's standing is made of. Held per person by the world.
pub const Standing = struct {
    status: Status = .citizen_by_birth,
    origin: Origin = .no_backlog,
    sponsor: Sponsor = .none,
    /// When the current status runs out, in engine minutes. Zero is permanent.
    expires_minute: u64 = 0,
    /// Months of continuous presence, which several routes read.
    months_present: u32 = 0,
    /// Months a sponsored petition has been waiting.
    months_in_queue: u32 = 0,
    /// Renewals filed, each one a fee and a wait.
    renewals: u16 = 0,
    /// Set when a renewal was refused, which is often the first anybody knows.
    renewal_refused: bool = false,
    /// Whether they are working without permission, which pays cash and counts
    /// for nothing.
    working_without_permission: bool = false,
    /// Where proceedings have got to.
    proceedings: Proceedings = .none,
    /// A bar on returning, in years, which outlives everything else.
    bar_years: u8 = 0,
    /// Whether they are still in the setting at all.
    departed: bool = false,
    /// What happened after they left, for the lives the story follows out.
    after: AfterLeaving = .still_here,
    /// The age they arrive at, for a life that starts somewhere else. Until
    /// then they are growing up abroad and this country's payroll, schools and
    /// assistance are not theirs.
    arrives_at_age_years: u8 = 0,
    /// Whether they have ever been here, which is what separates somebody
    /// still on their way from somebody who has left.
    arrived: bool = false,
    /// A qualification earned abroad that nobody here will accept, which is
    /// why a surgeon drives nights.
    credential_unrecognised: bool = false,
    /// Months spent arguing a case, which is the clock the whole family lives
    /// on.
    months_in_proceedings: u16 = 0,
    /// Which relief was argued, so the timeline can say what saved them.
    relief_used: Relief = .none,
    /// Fees paid for the right to stay, which is money that buys nothing else.
    fees_paid_cents: Cents = 0,

    pub fn secure(self: Standing) bool {
        return self.status.permanent();
    }

    pub fn precarious(self: Standing) bool {
        return switch (self.status) {
            .overstayed, .entered_without_inspection, .out_of_status, .in_proceedings => true,
            .deferred_as_a_child, .temporary_protected, .asylum_pending, .humanitarian_parole => true,
            else => false,
        };
    }
};

/// Where a removal case has got to. Every stage before the last has relief
/// available, and the engine names what it is.
pub const Proceedings = enum(u8) {
    none = 0,
    notice_to_appear,
    detained,
    bond_hearing,
    master_calendar,
    merits_hearing,
    relief_granted,
    order_of_removal,
    appeal,
    stay_granted,
    executed,

    pub const count: usize = 11;

    pub fn label(p: Proceedings) []const u8 {
        return switch (p) {
            .none => "nothing",
            .notice_to_appear => "a notice to appear",
            .detained => "detained",
            .bond_hearing => "a bond hearing",
            .master_calendar => "a first hearing",
            .merits_hearing => "a full hearing",
            .relief_granted => "relief granted",
            .order_of_removal => "an order to leave",
            .appeal => "an appeal",
            .stay_granted => "a stay",
            .executed => "removed",
        };
    }

    pub fn next(p: Proceedings, detained_now: bool) Proceedings {
        return switch (p) {
            .none => .notice_to_appear,
            .notice_to_appear => if (detained_now) .detained else .master_calendar,
            .detained => .bond_hearing,
            .bond_hearing => .master_calendar,
            .master_calendar => .merits_hearing,
            .merits_hearing => .order_of_removal,
            .order_of_removal => .appeal,
            .appeal => .executed,
            .relief_granted, .stay_granted => .none,
            .executed => .executed,
        };
    }

    /// Months at this stage. The backlog is the reason a case takes years, and
    /// the years are what a life is lived inside.
    pub fn months(p: Proceedings) u16 {
        return switch (p) {
            .none => 0,
            .notice_to_appear => 3,
            .detained => 2,
            .bond_hearing => 1,
            .master_calendar => 14,
            .merits_hearing => 22,
            .order_of_removal => 2,
            .appeal => 18,
            .relief_granted, .stay_granted => 0,
            .executed => 0,
        };
    }

    pub fn finished(p: Proceedings) bool {
        return p == .executed or p == .relief_granted;
    }
};

/// What can stop a removal. Each is real, each has a test, and the engine
/// names which one applied rather than reporting a verdict.
pub const Relief = enum(u8) {
    none = 0,
    /// Ten years here, no serious record, and a citizen relative who would
    /// suffer badly without them.
    long_presence_and_hardship,
    protection_claim,
    protection_from_torture,
    /// A victim of a serious crime who helped, or of trafficking.
    victim_cooperation,
    /// A child the courts found cannot safely be returned to a parent.
    abandoned_as_a_child,
    adjustment_through_family,
    adjustment_through_work,
    /// Leaving on their own terms, which avoids the longest bar.
    voluntary_departure,
    prosecutorial_discretion,

    pub const count: usize = 10;

    pub fn label(r: Relief) []const u8 {
        return switch (r) {
            .none => "nothing available",
            .long_presence_and_hardship => "long presence and the hardship leaving would cause",
            .protection_claim => "a protection claim",
            .protection_from_torture => "protection from what waits there",
            .victim_cooperation => "having been a victim and having helped",
            .abandoned_as_a_child => "a finding about their childhood",
            .adjustment_through_family => "adjusting through family",
            .adjustment_through_work => "adjusting through work",
            .voluntary_departure => "leaving on their own terms",
            .prosecutorial_discretion => "the case being set aside",
        };
    }

    /// How often it works when it applies. None of these is a formality.
    pub fn successBps(r: Relief) i64 {
        return switch (r) {
            .none => 0,
            .long_presence_and_hardship => 2_000,
            .protection_claim => 3_000,
            .protection_from_torture => 1_500,
            .victim_cooperation => 7_000,
            .abandoned_as_a_child => 7_500,
            .adjustment_through_family => 8_000,
            .adjustment_through_work => 6_500,
            .voluntary_departure => 5_000,
            .prosecutorial_discretion => 2_500,
        };
    }

    /// What arguing it costs, which is the reason most people argue it alone
    /// and lose.
    pub fn legalCostCents(r: Relief) Cents {
        return switch (r) {
            .none => 0,
            .protection_claim, .protection_from_torture => 1_200_000,
            .long_presence_and_hardship => 1_000_000,
            .victim_cooperation, .abandoned_as_a_child => 650_000,
            .adjustment_through_family => 450_000,
            .adjustment_through_work => 800_000,
            .voluntary_departure => 150_000,
            .prosecutorial_discretion => 300_000,
        };
    }
};

/// What a person's circumstances are, for the tests the routes actually apply.
pub const Circumstances = struct {
    years_present: u16 = 0,
    has_citizen_child: bool = false,
    has_citizen_spouse: bool = false,
    has_resident_spouse: bool = false,
    arrived_as_a_child: bool = false,
    /// A conviction, which closes most of the doors below.
    has_conviction: bool = false,
    has_serious_conviction: bool = false,
    /// Whether there is a reason they cannot go back.
    fears_return: bool = false,
    was_a_victim_and_helped: bool = false,
    court_found_abandonment: bool = false,
    employer_will_sponsor: bool = false,
    liquid_cents: Cents = 0,
    /// Whether they have a lawyer, which changes the outcome more than any
    /// other single fact in this module.
    represented: bool = false,
};

/// Everything available to somebody facing removal. Never an empty list while
/// anything at all applies, and the caller is told plainly when nothing does.
pub fn reliefAvailable(standing: Standing, circumstances: Circumstances, out: []Relief) usize {
    var n: usize = 0;
    const add = struct {
        fn go(list: []Relief, count: *usize, relief: Relief) void {
            if (count.* < list.len) {
                list[count.*] = relief;
                count.* += 1;
            }
        }
    }.go;

    if (circumstances.years_present >= 10 and !circumstances.has_serious_conviction and
        (circumstances.has_citizen_child or circumstances.has_citizen_spouse))
    {
        add(out, &n, .long_presence_and_hardship);
    }
    if (circumstances.fears_return) {
        add(out, &n, .protection_claim);
        add(out, &n, .protection_from_torture);
    }
    if (circumstances.was_a_victim_and_helped) add(out, &n, .victim_cooperation);
    if (circumstances.court_found_abandonment and circumstances.arrived_as_a_child) {
        add(out, &n, .abandoned_as_a_child);
    }
    if ((circumstances.has_citizen_spouse or circumstances.has_resident_spouse) and
        standing.status != .entered_without_inspection)
    {
        add(out, &n, .adjustment_through_family);
    }
    if (circumstances.employer_will_sponsor and !circumstances.has_serious_conviction) {
        add(out, &n, .adjustment_through_work);
    }
    if (!circumstances.has_serious_conviction) add(out, &n, .voluntary_departure);
    // A serious conviction is a conviction, whatever the caller filled in.
    if (!circumstances.has_conviction and !circumstances.has_serious_conviction) {
        add(out, &n, .prosecutorial_discretion);
    }
    return n;
}

/// Whether a relief argument succeeds. Representation is the largest single
/// term, which is the honest finding and the one the engine will not soften.
pub fn reliefSucceeds(
    relief: Relief,
    circumstances: Circumstances,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    if (relief == .none) return false;
    var odds = relief.successBps();
    if (circumstances.represented) {
        odds += @divTrunc(odds * 3, 2);
    } else {
        odds = @divTrunc(odds, 3);
    }
    if (circumstances.has_conviction) odds = @divTrunc(odds * 6, 10);
    if (circumstances.has_serious_conviction) odds = @divTrunc(odds, 5);
    const h = rng.derive(seed, subject, tick, .household_event);
    return rng.chance(h, fixed.fromBps(@intCast(std.math.clamp(odds, 0, 10_000))));
}

/// The bar on returning, in years, which is the part that outlives the removal
/// itself and decides whether a family can ever be in one place again.
pub fn barYears(status: Status, years_unlawful: u16, relief_used: Relief) u8 {
    if (relief_used == .voluntary_departure) return 0;
    return switch (status) {
        .removed => if (years_unlawful >= 1) 10 else 5,
        .departed_voluntarily => 0,
        else => if (years_unlawful >= 1) 10 else if (years_unlawful > 0) 3 else 0,
    };
}

/// Losing a status. Each of these is a specific, common way it happens and
/// none of them is a choice the person made.
pub const LossReason = enum(u8) {
    none = 0,
    expired,
    renewal_refused,
    /// A work visa is tied to the job. Losing the job starts a clock measured
    /// in weeks, and the clock is the whole problem.
    lost_the_job,
    left_the_programme,
    programme_withdrawn,
    claim_denied,
    conviction,
    sponsor_withdrew,
    failed_to_file,

    pub const count: usize = 10;

    pub fn label(r: LossReason) []const u8 {
        return switch (r) {
            .none => "nothing",
            .expired => "it ran out",
            .renewal_refused => "a renewal was refused",
            .lost_the_job => "the job that it depended on ended",
            .left_the_programme => "the course ended",
            .programme_withdrawn => "the protection was withdrawn for everybody who held it",
            .claim_denied => "the claim was denied",
            .conviction => "a conviction",
            .sponsor_withdrew => "the sponsor withdrew",
            .failed_to_file => "a form that was never filed",
        };
    }
};

/// The weeks somebody has after losing the job a work visa depended on. It is
/// genuinely about sixty days, and it is the single cruellest clock in this
/// part of the law.
pub const grace_days_after_job_loss: u16 = 60;

/// What becomes of somebody after they lose a status, which is mostly not
/// removal: most people simply stay, and the engine says so.
pub fn afterLosing(status: Status, reason: LossReason) Status {
    _ = reason;
    return switch (status) {
        .work_visa_specialty, .work_visa_transfer, .work_visa_seasonal, .work_visa_investor => .out_of_status,
        .student_visa, .exchange_visa, .visitor_visa => .overstayed,
        .deferred_as_a_child, .temporary_protected, .humanitarian_parole => .out_of_status,
        .asylum_pending => .out_of_status,
        .conditional_resident => .out_of_status,
        else => status,
    };
}

/// Naturalisation: the years, the presence, the test, the fee and the oath.
pub const Naturalisation = struct {
    eligible: bool = false,
    reason: Reason = .eligible,
    cost_cents: Cents = 76_000,

    pub const Reason = enum(u8) {
        eligible = 0,
        not_a_resident,
        not_long_enough,
        presence_broken,
        a_conviction_in_the_way,
        cannot_afford_it,

        pub fn label(r: Reason) []const u8 {
            return switch (r) {
                .eligible => "eligible",
                .not_a_resident => "not a permanent resident yet",
                .not_long_enough => "not enough years as a resident",
                .presence_broken => "too long out of the country",
                .a_conviction_in_the_way => "a conviction inside the window",
                .cannot_afford_it => "the fee",
            };
        }
    };
};

pub fn naturalisationEligible(standing: Standing, circumstances: Circumstances) Naturalisation {
    if (!standing.status.countsTowardNaturalisation()) return .{ .reason = .not_a_resident };
    // Five years, or three with a citizen spouse.
    const needed: u32 = if (circumstances.has_citizen_spouse) 36 else 60;
    if (standing.months_present < needed) return .{ .reason = .not_long_enough };
    if (circumstances.has_serious_conviction) return .{ .reason = .a_conviction_in_the_way };
    if (circumstances.liquid_cents < 76_000) return .{ .reason = .cannot_afford_it };
    return .{ .eligible = true };
}

/// The civics and language test, which most people pass and which somebody
/// working two jobs has no evenings to study for.
pub fn passesTheTest(study_months: u16, verbal_aptitude: Fx, seed: u64, subject: u64, tick: u64) bool {
    const prepared = fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(study_months, 6))), fixed.fromInt(6)));
    const odds = fixed.unit(
        fixed.fromBps(4000) +
            fixed.mul(prepared, fixed.fromBps(4000)) +
            fixed.mul(verbal_aptitude, fixed.fromBps(2000)),
    );
    const h = rng.derive(seed, subject, tick, .development);
    return rng.chance(h, odds);
}

/// Where a sponsored petition stands. The queue is the mechanic: for some
/// origins it is longer than the working life of the person standing in it.
pub fn queueMonthsRemaining(standing: Standing) u32 {
    if (standing.sponsor == .none) return std.math.maxInt(u32);
    const base: u32 = @as(u32, standing.origin.queueYears()) * 12;
    const adjusted = @divTrunc(@as(i64, base) * standing.sponsor.queueFactorBps(), 10_000);
    const total: u32 = @intCast(@max(adjusted, 0));
    if (standing.months_in_queue >= total) return 0;
    return total - standing.months_in_queue;
}

/// What a life outside the setting looks like, for the people the story
/// follows out of it. Not an ending and not a punishment: another country,
/// with its own version of all of this.
pub const AfterLeaving = enum(u8) {
    still_here = 0,
    /// Went back and built something there.
    rebuilt_there,
    /// Went back to nothing and is still looking.
    struggling_there,
    /// Went somewhere else entirely.
    third_country,
    /// Came back, lawfully, after the bar ran out.
    returned_lawfully,
    /// Came back without permission, which starts the whole thing again.
    returned_without_permission,
    /// Stayed away and built a life that was better than the one here.
    better_off_there,
    /// Still apart from the family that stayed.
    family_still_divided,

    pub const count: usize = 8;

    pub fn label(a: AfterLeaving) []const u8 {
        return switch (a) {
            .still_here => "still here",
            .rebuilt_there => "rebuilt a life there",
            .struggling_there => "still looking, there",
            .third_country => "somewhere else entirely",
            .returned_lawfully => "came back, lawfully",
            .returned_without_permission => "came back without permission",
            .better_off_there => "better off than they were here",
            .family_still_divided => "a family still in two places",
        };
    }

    pub fn anEnding(a: AfterLeaving) bool {
        return a != .still_here and a != .returned_lawfully and a != .returned_without_permission;
    }
};

/// What becomes of somebody after they leave. Weighted by what they left with
/// and what they were going back to, with no thumb on the scale: leaving is
/// sometimes the better outcome and the engine will say so when it is.
pub fn afterLeaving(
    standing: Standing,
    circumstances: Circumstances,
    seed: u64,
    subject: u64,
    tick: u64,
) AfterLeaving {
    const h = rng.derive(seed, subject, tick, .region_draw);

    // What they carry: money, a skill, and whether anybody is there.
    const resources = fixed.unit(@intCast(@min(
        @divTrunc(circumstances.liquid_cents * fixed.one, 2_000_000),
        @as(i64, fixed.one),
    )));
    const years_here = fixed.unit(fixed.div(
        fixed.fromInt(@intCast(@min(circumstances.years_present, 30))),
        fixed.fromInt(30),
    ));

    var weights: [AfterLeaving.count]Fx = @splat(0);
    weights[@intFromEnum(AfterLeaving.rebuilt_there)] = fixed.unit(fixed.fromBps(2500) + fixed.mul(resources, fixed.fromBps(4000)));
    weights[@intFromEnum(AfterLeaving.better_off_there)] = fixed.mul(resources, fixed.fromBps(3500));
    weights[@intFromEnum(AfterLeaving.struggling_there)] = fixed.unit(fixed.fromBps(3000) + fixed.mul(fixed.one - resources, fixed.fromBps(3500)));
    weights[@intFromEnum(AfterLeaving.third_country)] = fixed.mul(resources, fixed.fromBps(1500));
    // The longer somebody was here, the more likely the family they left is
    // still here, which is the outcome that hurts most and is most common.
    weights[@intFromEnum(AfterLeaving.family_still_divided)] =
        if (circumstances.has_citizen_child or circumstances.has_citizen_spouse)
            fixed.unit(fixed.fromBps(3000) + fixed.mul(years_here, fixed.fromBps(4000)))
        else
            0;
    if (standing.bar_years == 0) {
        weights[@intFromEnum(AfterLeaving.returned_lawfully)] = fixed.mul(resources, fixed.fromBps(3000));
    }
    if (circumstances.has_citizen_child and standing.bar_years > 0) {
        weights[@intFromEnum(AfterLeaving.returned_without_permission)] = fixed.fromBps(1500);
    }

    var chosen: usize = @intFromEnum(AfterLeaving.struggling_there);
    var best: Fx = -1;
    var i: usize = 0;
    while (i < AfterLeaving.count) : (i += 1) {
        const weight = weights[i] + rng.nudge(rng.stream(h, @intCast(i)), fixed.fromBps(800));
        if (weight > best) {
            best = weight;
            chosen = i;
        }
    }
    return @enumFromInt(@as(u8, @intCast(chosen)));
}

/// Renouncing citizenship, which a few thousand people a year actually do and
/// which is a decision rather than a defeat.
pub const renunciation_cost_cents: Cents = 235_000;

pub fn mayRenounce(standing: Standing, liquid_cents: Cents) bool {
    if (!standing.status.permanent()) return false;
    if (standing.status == .permanent_resident) return false;
    return liquid_cents >= renunciation_cost_cents;
}

const testing = std.testing;

test "every status, origin, sponsor, stage, relief and outcome is named" {
    inline for (0..Status.count) |i| try testing.expect(Status.label(@enumFromInt(i)).len > 0);
    inline for (0..Origin.count) |i| try testing.expect(Origin.label(@enumFromInt(i)).len > 0);
    inline for (0..Sponsor.count) |i| try testing.expect(Sponsor.label(@enumFromInt(i)).len > 0);
    inline for (0..Proceedings.count) |i| try testing.expect(Proceedings.label(@enumFromInt(i)).len > 0);
    inline for (0..Relief.count) |i| try testing.expect(Relief.label(@enumFromInt(i)).len > 0);
    inline for (0..LossReason.count) |i| try testing.expect(LossReason.label(@enumFromInt(i)).len > 0);
    inline for (0..AfterLeaving.count) |i| try testing.expect(AfterLeaving.label(@enumFromInt(i)).len > 0);
}

test "only three statuses are permanent and everything else runs out" {
    var permanent_count: u32 = 0;
    inline for (0..Status.count) |i| {
        const status: Status = @enumFromInt(i);
        if (status.permanent()) {
            permanent_count += 1;
            try testing.expectEqual(@as(u16, 0), status.durationMonths());
        }
    }
    try testing.expectEqual(@as(u32, 3), permanent_count);
    try testing.expect(Status.work_visa_specialty.durationMonths() > 0);
    try testing.expect(Status.deferred_as_a_child.durationMonths() > 0);
}

test "whether somebody may work is the fact everything else reads" {
    try testing.expect(Status.permanent_resident.mayWork());
    try testing.expect(Status.deferred_as_a_child.mayWork());
    try testing.expect(Status.asylum_pending.mayWork());
    try testing.expect(!Status.visitor_visa.mayWork());
    try testing.expect(!Status.out_of_status.mayWork());
    // And a great many people work anyway, which the engine models rather than
    // pretending away.
    try testing.expect(Status.out_of_status.worksWithoutPermission());
    try testing.expect(Status.entered_without_inspection.worksWithoutPermission());
    try testing.expect(!Status.permanent_resident.worksWithoutPermission());
}

test "a work visa is tied to one employer and a student's hours are capped" {
    try testing.expect(Status.work_visa_specialty.tiedToOneEmployer());
    try testing.expect(!Status.permanent_resident.tiedToOneEmployer());
    try testing.expectEqual(@as(u8, 20), Status.student_visa.hoursCap());
    try testing.expectEqual(@as(u8, 60), Status.permanent_resident.hoursCap());
    try testing.expect(grace_days_after_job_loss <= 60);
}

test "losing a status mostly means staying without one" {
    try testing.expectEqual(Status.out_of_status, afterLosing(.work_visa_specialty, .lost_the_job));
    try testing.expectEqual(Status.overstayed, afterLosing(.student_visa, .left_the_programme));
    try testing.expectEqual(Status.out_of_status, afterLosing(.deferred_as_a_child, .programme_withdrawn));
    // A permanent status does not evaporate.
    try testing.expectEqual(Status.permanent_resident, afterLosing(.permanent_resident, .expired));
}

test "the queue is the mechanic and for some origins it is longer than a career" {
    const easy: Standing = .{ .origin = .no_backlog, .sponsor = .spouse_citizen };
    const hard: Standing = .{ .origin = .decades_long_backlog, .sponsor = .sibling_citizen };
    try testing.expect(queueMonthsRemaining(easy) < 12);
    try testing.expect(queueMonthsRemaining(hard) > 600);

    // Nobody sponsoring means no queue to stand in at all.
    const nobody: Standing = .{ .origin = .no_backlog, .sponsor = .none };
    try testing.expectEqual(std.math.maxInt(u32), queueMonthsRemaining(nobody));

    // And time served in the queue counts.
    var waiting: Standing = .{ .origin = .short_backlog, .sponsor = .employer };
    const before = queueMonthsRemaining(waiting);
    waiting.months_in_queue = 20;
    try testing.expect(queueMonthsRemaining(waiting) < before);
}

test "somebody facing removal is told what is available, and sometimes nothing is" {
    const settled: Circumstances = .{
        .years_present = 14,
        .has_citizen_child = true,
        .arrived_as_a_child = true,
        .represented = true,
    };
    var out: [Relief.count]Relief = undefined;
    const n = reliefAvailable(.{ .status = .out_of_status }, settled, &out);
    try testing.expect(n >= 2);
    var saw_presence = false;
    for (out[0..n]) |relief| {
        if (relief == .long_presence_and_hardship) saw_presence = true;
    }
    try testing.expect(saw_presence);

    // Somebody who just arrived with a serious conviction has almost nothing,
    // and the engine says so rather than inventing a route.
    const bare: Circumstances = .{ .years_present = 1, .has_serious_conviction = true };
    const m = reliefAvailable(.{ .status = .entered_without_inspection }, bare, &out);
    try testing.expect(m == 0);
}

test "a lawyer changes the outcome more than any other single fact" {
    const circumstances: Circumstances = .{ .years_present = 12, .has_citizen_child = true };
    var alone: u32 = 0;
    var with_counsel: u32 = 0;
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        var represented = circumstances;
        represented.represented = true;
        if (reliefSucceeds(.long_presence_and_hardship, circumstances, 3, trial, 1)) alone += 1;
        if (reliefSucceeds(.long_presence_and_hardship, represented, 3, trial, 1)) with_counsel += 1;
    }
    try testing.expect(with_counsel > alone * 4);
    try testing.expect(alone > 0);
}

test "proceedings take years and every stage before the last has somewhere to go" {
    var stage = Proceedings.none;
    var total: u32 = 0;
    var steps: u32 = 0;
    while (!stage.finished() and steps < 20) : (steps += 1) {
        total += stage.months();
        stage = stage.next(false);
    }
    try testing.expectEqual(Proceedings.executed, stage);
    // The backlog is the reason a case takes years, and the years are what a
    // life is lived inside.
    try testing.expect(total > 48);
}

test "leaving on their own terms avoids the longest bar" {
    try testing.expectEqual(@as(u8, 0), barYears(.departed_voluntarily, 5, .voluntary_departure));
    try testing.expectEqual(@as(u8, 10), barYears(.removed, 4, .none));
    try testing.expectEqual(@as(u8, 5), barYears(.removed, 0, .none));
}

test "naturalisation needs the years, and a citizen spouse needs fewer" {
    const resident: Standing = .{ .status = .permanent_resident, .months_present = 40 };
    try testing.expectEqual(Naturalisation.Reason.not_long_enough, naturalisationEligible(resident, .{ .liquid_cents = 100_000 }).reason);
    try testing.expect(naturalisationEligible(resident, .{ .has_citizen_spouse = true, .liquid_cents = 100_000 }).eligible);

    const long: Standing = .{ .status = .permanent_resident, .months_present = 70 };
    try testing.expect(naturalisationEligible(long, .{ .liquid_cents = 100_000 }).eligible);

    // The fee is a real obstacle for a household on one wage.
    try testing.expectEqual(Naturalisation.Reason.cannot_afford_it, naturalisationEligible(long, .{ .liquid_cents = 1_000 }).reason);

    // And nobody on a visa is eligible at all.
    const visa: Standing = .{ .status = .work_visa_specialty, .months_present = 200 };
    try testing.expectEqual(Naturalisation.Reason.not_a_resident, naturalisationEligible(visa, .{ .liquid_cents = 500_000 }).reason);
}

test "most people pass the test and somebody with no evenings is less sure of it" {
    var studied: u32 = 0;
    var rushed: u32 = 0;
    var trial: u64 = 0;
    while (trial < 1000) : (trial += 1) {
        if (passesTheTest(6, fixed.half, 5, trial, 1)) studied += 1;
        if (passesTheTest(0, fixed.half, 5, trial, 1)) rushed += 1;
    }
    try testing.expect(studied > 800);
    try testing.expect(rushed > 400);
    try testing.expect(studied > rushed);
}

test "leaving is sometimes the better outcome and the engine says so" {
    const with_means: Circumstances = .{ .years_present = 8, .liquid_cents = 4_000_000 };
    const with_nothing: Circumstances = .{ .years_present = 20, .liquid_cents = 0 };

    var better: u32 = 0;
    var struggling: u32 = 0;
    var trial: u64 = 0;
    while (trial < 600) : (trial += 1) {
        const a = afterLeaving(.{}, with_means, 7, trial, 1);
        const b = afterLeaving(.{}, with_nothing, 7, trial, 1);
        if (a == .better_off_there or a == .rebuilt_there) better += 1;
        if (b == .struggling_there) struggling += 1;
    }
    try testing.expect(better > 200);
    try testing.expect(struggling > 200);
}

test "a family left behind is the most common outcome where there is one" {
    const with_family: Circumstances = .{ .years_present = 25, .has_citizen_child = true, .liquid_cents = 50_000 };
    var divided: u32 = 0;
    var trial: u64 = 0;
    while (trial < 600) : (trial += 1) {
        if (afterLeaving(.{ .bar_years = 10 }, with_family, 11, trial, 1) == .family_still_divided) divided += 1;
    }
    try testing.expect(divided > 200);
}

test "a precarious status is named as one and a secure status is not" {
    try testing.expect((Standing{ .status = .deferred_as_a_child }).precarious());
    try testing.expect((Standing{ .status = .out_of_status }).precarious());
    try testing.expect((Standing{ .status = .asylum_pending }).precarious());
    try testing.expect(!(Standing{ .status = .permanent_resident }).precarious());
    try testing.expect((Standing{ .status = .citizen_by_birth }).secure());
    try testing.expect(!(Standing{ .status = .work_visa_specialty }).secure());
}

test "every status except the three endings has a way up" {
    inline for (0..Status.count) |i| {
        const status: Status = @enumFromInt(i);
        const ending = status == .removed or status == .departed_voluntarily or status == .renounced;
        try testing.expectEqual(!ending, status.hasAWayUp());
    }
}

test "renouncing is a decision rather than a defeat, and costs what it costs" {
    try testing.expect(mayRenounce(.{ .status = .citizen_naturalised }, 300_000));
    try testing.expect(!mayRenounce(.{ .status = .citizen_naturalised }, 1_000));
    try testing.expect(!mayRenounce(.{ .status = .permanent_resident }, 1_000_000));
    try testing.expect(renunciation_cost_cents > 200_000);
}

/// A life that does not begin in the setting. Held on a birth description so
/// the engine can start somebody abroad and bring them in, which is how most
/// of these lives actually begin.
pub const Arrival = struct {
    origin: Origin = .no_backlog,
    status: Status = .student_visa,
    /// How old they were when they got here. Nought means they were brought
    /// as an infant and have no memory of anywhere else, which is the whole
    /// point of the deferred route.
    age_years: u8 = 0,
    sponsor: Sponsor = .none,
    /// Whether they came with a reason they cannot go back.
    fears_return: bool = false,
};

/// A plausible arrival, drawn rather than configured. The weights are the
/// shape of who actually comes: most lawfully, on something temporary, from
/// somewhere with a queue.
pub fn drawArrival(seed: u64, subject: u64, tick: u64) Arrival {
    const h = rng.derive(seed, subject, tick, .region_draw);
    const origin_pick = rng.below(rng.stream(h, 0), 100);
    const origin: Origin = if (origin_pick < 22)
        .no_backlog
    else if (origin_pick < 52)
        .short_backlog
    else if (origin_pick < 80)
        .long_backlog
    else
        .decades_long_backlog;

    const status_pick = rng.below(rng.stream(h, 1), 1000);
    const status: Status = if (status_pick < 210)
        .permanent_resident
    else if (status_pick < 330)
        .work_visa_specialty
    else if (status_pick < 370)
        .work_visa_transfer
    else if (status_pick < 410)
        .work_visa_seasonal
    else if (status_pick < 420)
        .work_visa_investor
    else if (status_pick < 560)
        .student_visa
    else if (status_pick < 600)
        .exchange_visa
    else if (status_pick < 660)
        .visitor_visa
    else if (status_pick < 720)
        .asylum_pending
    else if (status_pick < 750)
        .refugee
    else if (status_pick < 775)
        .protected
    else if (status_pick < 800)
        .temporary_protected
    else if (status_pick < 820)
        .humanitarian_parole
    else if (status_pick < 930)
        .entered_without_inspection
    else
        .overstayed;

    // Age at arrival. A fifth arrive as children, which is the population the
    // deferred route exists for.
    const age_pick = rng.below(rng.stream(h, 2), 100);
    const age_years: u8 = if (age_pick < 6)
        @intCast(rng.below(rng.stream(h, 3), 4))
    else if (age_pick < 20)
        @intCast(4 + rng.below(rng.stream(h, 4), 13))
    else if (age_pick < 70)
        @intCast(18 + rng.below(rng.stream(h, 5), 14))
    else if (age_pick < 92)
        @intCast(32 + rng.below(rng.stream(h, 6), 18))
    else
        @intCast(50 + rng.below(rng.stream(h, 7), 25));

    const sponsor: Sponsor = switch (status) {
        .permanent_resident => if (rng.below(rng.stream(h, 8), 100) < 60) .spouse_citizen else .employer,
        .work_visa_specialty, .work_visa_transfer, .work_visa_seasonal => .employer,
        .work_visa_investor => .self_petition,
        else => .none,
    };

    return .{
        .origin = origin,
        .status = status,
        .age_years = age_years,
        .sponsor = sponsor,
        .fears_return = switch (status) {
            .asylum_pending, .refugee, .protected, .temporary_protected, .humanitarian_parole => true,
            else => rng.below(rng.stream(h, 9), 100) < 12,
        },
    };
}

/// Somebody brought here as a small child, on nothing, is the case the law has
/// spent two decades failing to settle. Whether the deferred route is open to
/// them at all is a matter of when they arrived, which nothing they did
/// decided.
pub fn deferredRouteOpen(arrival: Arrival) bool {
    if (arrival.age_years >= 16) return false;
    return switch (arrival.status) {
        .entered_without_inspection, .overstayed, .out_of_status => true,
        .visitor_visa, .student_visa, .exchange_visa => true,
        else => false,
    };
}

test "an arrival is drawn rather than configured and most come lawfully" {
    var unlawful: u32 = 0;
    var children: u32 = 0;
    var queues: [Origin.count]u32 = @splat(0);
    var trial: u64 = 0;
    while (trial < 2000) : (trial += 1) {
        const arrival = drawArrival(13, trial, 1);
        if (arrival.status == .entered_without_inspection or arrival.status == .overstayed) unlawful += 1;
        if (arrival.age_years < 16) children += 1;
        queues[@intFromEnum(arrival.origin)] += 1;
    }
    // Most people come with permission, and a quarter do not.
    try testing.expect(unlawful > 300 and unlawful < 700);
    try testing.expect(children > 200 and children < 600);
    // Every length of queue is drawn, including the one longer than a life.
    for (queues) |n| try testing.expect(n > 100);
}

test "the deferred route turns on when somebody arrived, which they did not decide" {
    try testing.expect(deferredRouteOpen(.{ .status = .entered_without_inspection, .age_years = 3 }));
    try testing.expect(deferredRouteOpen(.{ .status = .overstayed, .age_years = 11 }));
    try testing.expect(!deferredRouteOpen(.{ .status = .entered_without_inspection, .age_years = 22 }));
    try testing.expect(!deferredRouteOpen(.{ .status = .permanent_resident, .age_years = 2 }));
}
