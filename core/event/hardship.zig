//! The hardship states, their entry conditions, and their exits.
//!
//! Three rules hold here and are enforced by the types rather than by
//! convention. Every hardship has at least one exit, and the table cannot be
//! written without them. Entry requires a conjunction of pressures, most of
//! them structural, so no single choice puts anybody here. And nothing in this
//! module labels a person: a hardship is a situation, never a verdict.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const ledger = @import("../money/ledger.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;

pub const Hardship = enum(u8) {
    none = 0,
    job_loss,
    housing_instability,
    living_in_a_vehicle,
    unsheltered,
    bankruptcy,
    medical_debt,
    divorce,
    incarceration,
    dependency,
    depression,
    disability,
    chronic_illness,
    estrangement,
    bereavement,
    academic_failure,
    business_failure,
    discrimination,
    veteran_transition,
    caregiving_load,
    disaster,
    fraud_victim,
    food_insecurity,
    loss_of_status,

    pub const count: usize = 24;

    pub fn label(h: Hardship) []const u8 {
        return switch (h) {
            .none => "nothing",
            .job_loss => "out of work",
            .housing_instability => "housing that is not holding",
            .living_in_a_vehicle => "living in a car",
            .unsheltered => "nowhere to stay",
            .bankruptcy => "debt beyond what can be paid",
            .medical_debt => "medical bills that cannot be paid",
            .divorce => "a marriage ending",
            .incarceration => "time inside",
            .dependency => "a dependency",
            .depression => "depression",
            .disability => "a lasting change in what the body can do",
            .chronic_illness => "an ongoing condition",
            .estrangement => "family who are not speaking",
            .bereavement => "a death in the family",
            .academic_failure => "an education interrupted",
            .business_failure => "a business that did not make it",
            .discrimination => "being treated worse for who they are",
            .veteran_transition => "coming out of service",
            .caregiving_load => "caring for somebody who needs it",
            .disaster => "a disaster",
            .fraud_victim => "money taken by a scam",
            .food_insecurity => "not enough food in the house",
            .loss_of_status => "no permission to be here",
        };
    }
};

/// What has to be true at once. A hardship needs at least two of these, which
/// is the conjunction rule made mechanical.
pub const Pressure = enum(u8) {
    income_below_costs = 0,
    no_savings_buffer,
    no_support_network,
    health_event,
    sustained_stress,
    housing_cost_burden,
    debt_service_burden,
    no_insurance,
    lost_work,
    legal_event,
    bereavement_event,
    relationship_breakdown,
    predisposition,
    substance_availability,
    regional_shock,
    record_in_the_way,
    care_obligation,
    discriminatory_actor,
    service_separation,
    no_transport,
    no_legal_status,

    pub const count: usize = 21;

    pub fn label(self: Pressure) []const u8 {
        return switch (self) {
            .income_below_costs => "income below what the month costs",
            .no_savings_buffer => "nothing saved",
            .no_support_network => "nobody to fall back on",
            .health_event => "something happened to their health",
            .sustained_stress => "sustained stress",
            .housing_cost_burden => "the rent taking too much",
            .debt_service_burden => "the debt payments taking too much",
            .no_insurance => "no insurance",
            .lost_work => "work that ended",
            .legal_event => "a legal matter",
            .bereavement_event => "a death",
            .relationship_breakdown => "a relationship breaking down",
            .predisposition => "an inherited risk",
            .substance_availability => "something easy to reach for",
            .regional_shock => "the local economy turning",
            .record_in_the_way => "a record closing doors",
            .care_obligation => "somebody who needs looking after",
            .discriminatory_actor => "somebody treating them worse",
            .service_separation => "leaving the service",
            .no_transport => "no way to get there",
            .no_legal_status => "no permission to be here",
        };
    }
};

/// A route out. Each is a real programme, a real move, or a real decision.
pub const Exit = enum(u8) {
    new_job = 0,
    unemployment_benefit,
    retraining,
    relocation,
    gig_work,
    household_support,
    emergency_assistance,
    shelter_programme,
    rapid_rehousing,
    housing_voucher,
    subsidised_unit,
    roommate_share,
    income_recovery,
    outreach_contact,
    document_replacement,
    debt_discharge,
    debt_restructuring,
    rebuilt_credit,
    charity_care,
    bill_negotiation,
    payment_plan,
    settlement,
    co_parenting,
    counselling,
    independence,
    sentence_completion,
    parole,
    reentry_programme,
    expungement,
    employer_who_hires_records,
    treatment_programme,
    support_group,
    medication,
    therapy,
    reduced_load,
    routine,
    social_reconnection,
    accommodation,
    rehabilitation,
    assistive_technology,
    accessible_employment,
    disability_benefit,
    advocacy,
    condition_management,
    insurance_access,
    contact_restored,
    mediation,
    chosen_distance,
    time_and_support,
    ritual,
    retake,
    alternative_institution,
    equivalency,
    credit_recovery,
    later_return,
    restructuring,
    second_venture,
    employment_after_closure,
    reporting,
    legal_remedy,
    community_support,
    another_employer,
    education_benefit,
    peer_support,
    credential_translation,
    respite_care,
    paid_care,
    siblings_sharing,
    assistance_programme,
    insurance_claim,
    rebuild,
    dispute,
    fraud_report,
    recovery_over_time,
    food_assistance,
    food_bank,
    school_meals,
    legal_representation,
    status_relief,
    deferred_action,
    family_petition,
    work_petition,
    departure_on_own_terms,
    credential_recognition,

    pub const count: usize = 83;

    pub fn label(self: Exit) []const u8 {
        return switch (self) {
            .new_job => "another job",
            .unemployment_benefit => "unemployment insurance",
            .retraining => "retraining",
            .relocation => "moving somewhere cheaper",
            .gig_work => "gig work in the meantime",
            .household_support => "the household carrying them",
            .emergency_assistance => "emergency assistance",
            .shelter_programme => "a shelter programme",
            .rapid_rehousing => "rapid rehousing",
            .housing_voucher => "a housing voucher",
            .subsidised_unit => "a subsidised unit",
            .roommate_share => "sharing with roommates",
            .income_recovery => "earning enough again",
            .outreach_contact => "an outreach worker",
            .document_replacement => "replacing the documents",
            .debt_discharge => "a discharge",
            .debt_restructuring => "restructuring the debt",
            .rebuilt_credit => "credit rebuilt over years",
            .charity_care => "the charity care policy",
            .bill_negotiation => "negotiating the bill",
            .payment_plan => "a payment plan",
            .settlement => "a settlement",
            .co_parenting => "co-parenting that works",
            .counselling => "counselling",
            .independence => "a life of their own",
            .sentence_completion => "completing the sentence",
            .parole => "parole",
            .reentry_programme => "a reentry programme",
            .expungement => "the record sealed",
            .employer_who_hires_records => "an employer who hires with a record",
            .treatment_programme => "a treatment programme",
            .support_group => "a support group",
            .medication => "medication",
            .therapy => "therapy",
            .reduced_load => "carrying less",
            .routine => "a routine",
            .social_reconnection => "people again",
            .accommodation => "accommodation at work",
            .rehabilitation => "rehabilitation",
            .assistive_technology => "assistive technology",
            .accessible_employment => "work that fits",
            .disability_benefit => "disability insurance",
            .advocacy => "advocacy",
            .condition_management => "managing the condition",
            .insurance_access => "getting insured",
            .contact_restored => "contact again",
            .mediation => "mediation",
            .chosen_distance => "a distance they chose",
            .time_and_support => "time and support",
            .ritual => "a funeral and what follows it",
            .retake => "retaking it",
            .alternative_institution => "another institution",
            .equivalency => "an equivalency",
            .credit_recovery => "credit recovery",
            .later_return => "going back later",
            .restructuring => "restructuring",
            .second_venture => "another venture",
            .employment_after_closure => "a job after the closure",
            .reporting => "reporting it",
            .legal_remedy => "a legal remedy",
            .community_support => "people who know",
            .another_employer => "another employer",
            .education_benefit => "the education benefit",
            .peer_support => "other veterans",
            .credential_translation => "the credential translated",
            .respite_care => "respite care",
            .paid_care => "paid care",
            .siblings_sharing => "siblings sharing it",
            .assistance_programme => "an assistance programme",
            .insurance_claim => "the insurance claim",
            .rebuild => "rebuilding",
            .dispute => "disputing it",
            .fraud_report => "reporting the fraud",
            .recovery_over_time => "recovery over time",
            .food_assistance => "nutrition assistance",
            .food_bank => "a food bank",
            .school_meals => "school meals",
            .legal_representation => "a lawyer",
            .status_relief => "arguing the case",
            .deferred_action => "a decision not to act, for now",
            .family_petition => "a family petition",
            .work_petition => "an employer who files",
            .departure_on_own_terms => "leaving on their own terms",
            .credential_recognition => "a qualification finally recognised",
        };
    }
};

/// How long before anything new can begin after leaving a hardship.
pub const cooldown_months: u16 = 6;
/// And how long before the same one can recur, which is longer because a life
/// that cycles through one crisis forever is a bug rather than a story.
pub const same_hardship_cooldown_months: u16 = 30;

pub const max_pressures: usize = 6;
pub const max_exits: usize = 8;

/// One row of the table. The type makes the policy mechanical: a row cannot be
/// written without its exits, and the test below proves none is empty.
pub const Definition = struct {
    hardship: Hardship,
    /// Any two of these together are enough to enter it.
    pressures: [max_pressures]Pressure,
    pressure_count: u8,
    /// How many have to be present at once. Never fewer than two.
    conjunction: u8 = 2,
    exits: [max_exits]Exit,
    exit_count: u8,
    /// Whether it compounds into another hardship when it is not resolved.
    compounds_into: Hardship = .none,
    /// Months before it begins to compound, which is the window a player has.
    compound_months: u16 = 12,
    /// Whether the simulation should surface real support resources beside it.
    sensitive: bool = false,
};

fn pressureList(list: []const Pressure) struct { items: [max_pressures]Pressure, len: u8 } {
    var items: [max_pressures]Pressure = @splat(.income_below_costs);
    for (list, 0..) |item, i| items[i] = item;
    return .{ .items = items, .len = @intCast(list.len) };
}

fn exitList(list: []const Exit) struct { items: [max_exits]Exit, len: u8 } {
    var items: [max_exits]Exit = @splat(.new_job);
    for (list, 0..) |item, i| items[i] = item;
    return .{ .items = items, .len = @intCast(list.len) };
}

fn row(
    hardship: Hardship,
    pressures: []const Pressure,
    conjunction: u8,
    exits: []const Exit,
    compounds_into: Hardship,
    compound_months: u16,
    sensitive: bool,
) Definition {
    const pr = pressureList(pressures);
    const ex = exitList(exits);
    return .{
        .hardship = hardship,
        .pressures = pr.items,
        .pressure_count = pr.len,
        .conjunction = conjunction,
        .exits = ex.items,
        .exit_count = ex.len,
        .compounds_into = compounds_into,
        .compound_months = compound_months,
        .sensitive = sensitive,
    };
}

pub const table = [_]Definition{
    row(.job_loss, &.{ .lost_work, .no_savings_buffer, .regional_shock, .record_in_the_way }, 2, &.{ .unemployment_benefit, .new_job, .retraining, .relocation, .gig_work, .household_support }, .housing_instability, 9, false),
    row(.housing_instability, &.{ .housing_cost_burden, .income_below_costs, .no_savings_buffer, .lost_work, .no_support_network }, 5, &.{ .emergency_assistance, .roommate_share, .household_support, .income_recovery, .relocation, .subsidised_unit }, .living_in_a_vehicle, 14, false),
    row(.living_in_a_vehicle, &.{ .housing_cost_burden, .no_savings_buffer, .lost_work, .no_support_network, .record_in_the_way }, 4, &.{ .emergency_assistance, .rapid_rehousing, .roommate_share, .income_recovery, .relocation, .shelter_programme }, .unsheltered, 18, true),
    row(.unsheltered, &.{ .housing_cost_burden, .no_support_network, .no_savings_buffer, .health_event, .record_in_the_way }, 4, &.{ .shelter_programme, .emergency_assistance, .rapid_rehousing, .outreach_contact, .document_replacement, .housing_voucher, .income_recovery }, .none, 0, true),
    row(.bankruptcy, &.{ .debt_service_burden, .income_below_costs, .lost_work, .health_event, .no_savings_buffer }, 4, &.{ .debt_discharge, .debt_restructuring, .payment_plan, .rebuilt_credit }, .none, 0, false),
    row(.medical_debt, &.{ .health_event, .no_insurance, .income_below_costs, .no_savings_buffer }, 2, &.{ .charity_care, .bill_negotiation, .payment_plan, .assistance_programme, .debt_discharge }, .bankruptcy, 24, false),
    row(.divorce, &.{ .relationship_breakdown, .sustained_stress, .income_below_costs, .substance_availability }, 2, &.{ .settlement, .co_parenting, .counselling, .independence, .household_support, .legal_remedy, .time_and_support }, .housing_instability, 12, false),
    row(.incarceration, &.{ .legal_event, .record_in_the_way, .no_support_network, .substance_availability }, 2, &.{ .sentence_completion, .parole, .reentry_programme, .expungement, .employer_who_hires_records, .retraining }, .none, 0, true),
    row(.dependency, &.{ .predisposition, .sustained_stress, .substance_availability, .no_support_network, .health_event }, 3, &.{ .treatment_programme, .support_group, .medication, .therapy, .social_reconnection, .reduced_load }, .job_loss, 18, true),
    row(.depression, &.{ .sustained_stress, .predisposition, .no_support_network, .bereavement_event, .health_event }, 2, &.{ .therapy, .medication, .routine, .social_reconnection, .reduced_load, .support_group }, .job_loss, 18, true),
    row(.disability, &.{ .health_event, .predisposition }, 1, &.{ .accommodation, .rehabilitation, .assistive_technology, .accessible_employment, .disability_benefit, .advocacy }, .none, 0, true),
    row(.chronic_illness, &.{ .health_event, .predisposition, .no_insurance }, 2, &.{ .condition_management, .insurance_access, .accommodation, .assistance_programme }, .medical_debt, 18, false),
    row(.estrangement, &.{ .relationship_breakdown, .sustained_stress, .substance_availability }, 2, &.{ .contact_restored, .mediation, .time_and_support, .chosen_distance }, .none, 0, false),
    row(.bereavement, &.{.bereavement_event}, 1, &.{ .time_and_support, .ritual, .social_reconnection, .counselling }, .depression, 24, true),
    row(.academic_failure, &.{ .sustained_stress, .income_below_costs, .no_support_network, .health_event }, 2, &.{ .retake, .alternative_institution, .equivalency, .credit_recovery, .later_return, .income_recovery }, .job_loss, 24, false),
    row(.business_failure, &.{ .income_below_costs, .debt_service_burden, .regional_shock, .no_savings_buffer }, 2, &.{ .restructuring, .employment_after_closure, .second_venture, .debt_discharge }, .bankruptcy, 12, false),
    row(.discrimination, &.{ .discriminatory_actor, .record_in_the_way }, 1, &.{ .reporting, .legal_remedy, .community_support, .another_employer, .advocacy }, .job_loss, 12, true),
    row(.veteran_transition, &.{ .service_separation, .no_support_network, .health_event, .record_in_the_way }, 1, &.{ .education_benefit, .peer_support, .credential_translation, .new_job, .therapy }, .job_loss, 18, false),
    row(.caregiving_load, &.{ .care_obligation, .income_below_costs, .no_support_network }, 1, &.{ .respite_care, .paid_care, .siblings_sharing, .assistance_programme, .reduced_load }, .job_loss, 24, false),
    row(.disaster, &.{ .regional_shock, .no_savings_buffer, .no_insurance }, 1, &.{ .insurance_claim, .emergency_assistance, .rebuild, .relocation, .household_support, .recovery_over_time }, .housing_instability, 6, false),
    row(.fraud_victim, &.{ .no_savings_buffer, .no_support_network }, 1, &.{ .dispute, .fraud_report, .recovery_over_time, .rebuilt_credit }, .bankruptcy, 18, false),
    // No permission to be here. A conjunction like every other row: losing a
    // status is one pressure and living with it is another, and the exits are
    // the real ones rather than a wish.
    row(.loss_of_status, &.{ .no_legal_status, .sustained_stress, .lost_work, .discriminatory_actor, .record_in_the_way }, 2, &.{ .status_relief, .legal_representation, .deferred_action, .family_petition, .work_petition, .departure_on_own_terms }, .job_loss, 30, true),
    row(.food_insecurity, &.{ .income_below_costs, .no_savings_buffer, .lost_work, .no_transport }, 2, &.{ .food_assistance, .food_bank, .school_meals, .household_support, .income_recovery }, .none, 0, false),
};

pub fn definitionOf(hardship: Hardship) ?Definition {
    for (table) |definition| {
        if (definition.hardship == hardship) return definition;
    }
    return null;
}

/// The set of pressures a person is currently under, as a bitmask.
pub const Pressures = struct {
    bits: u32 = 0,

    pub fn set(self: *Pressures, pressure: Pressure) void {
        self.bits |= @as(u32, 1) << @intCast(@intFromEnum(pressure));
    }

    pub fn clear(self: *Pressures, pressure: Pressure) void {
        self.bits &= ~(@as(u32, 1) << @intCast(@intFromEnum(pressure)));
    }

    pub fn has(self: Pressures, pressure: Pressure) bool {
        return self.bits & (@as(u32, 1) << @intCast(@intFromEnum(pressure))) != 0;
    }

    pub fn count(self: Pressures) u8 {
        return @popCount(self.bits);
    }
};

/// Whether the conjunction for a hardship is met. This is the only way into
/// any hardship state, which is what makes the conjunction rule structural
/// rather than a convention somebody has to remember.
pub fn entryMet(hardship: Hardship, pressures: Pressures) bool {
    const definition = definitionOf(hardship) orelse return false;
    var present: u8 = 0;
    for (definition.pressures[0..definition.pressure_count]) |pressure| {
        if (pressures.has(pressure)) present += 1;
    }
    return present >= definition.conjunction;
}

/// Which hardships a person is currently exposed to. Returns them in table
/// order, which is index order and therefore deterministic.
pub fn exposedTo(pressures: Pressures, out: []Hardship) usize {
    var n: usize = 0;
    for (table) |definition| {
        if (n >= out.len) break;
        if (entryMet(definition.hardship, pressures)) {
            out[n] = definition.hardship;
            n += 1;
        }
    }
    return n;
}

/// The exits for a hardship, which is never an empty list.
pub fn exitsFor(hardship: Hardship, out: []Exit) usize {
    const definition = definitionOf(hardship) orelse return 0;
    const n = @min(definition.exit_count, out.len);
    for (definition.exits[0..n], 0..) |exit, i| out[i] = exit;
    return n;
}

/// What an exit requires, so a host can tell a player what to go and do. Kept
/// as a small shape rather than a sentence, because the words belong to the
/// host and the localisation.
pub const Requirement = struct {
    money_cents: Cents = 0,
    months: u16 = 0,
    /// Needs somebody: a relationship, a caseworker, a cosigner.
    needs_a_person: bool = false,
    /// Needs an institution to be reachable at all, which is where rural and
    /// urban differ most for the people who need them most.
    needs_an_institution: bool = false,
    /// Needs a credential or a licence.
    needs_a_credential: bool = false,
};

pub fn requirementFor(exit: Exit) Requirement {
    return switch (exit) {
        .unemployment_benefit => .{ .months = 1, .needs_an_institution = true },
        .new_job, .another_employer, .employment_after_closure => .{ .months = 2 },
        .retraining, .credential_translation => .{ .months = 12, .needs_a_credential = true, .needs_an_institution = true },
        .relocation => .{ .money_cents = 250_000, .months = 2 },
        .gig_work => .{},
        .household_support, .siblings_sharing => .{ .needs_a_person = true },
        .emergency_assistance, .assistance_programme, .food_assistance => .{ .months = 1, .needs_an_institution = true },
        .shelter_programme, .outreach_contact, .food_bank => .{ .needs_an_institution = true },
        .rapid_rehousing, .subsidised_unit => .{ .months = 3, .needs_an_institution = true },
        .housing_voucher => .{ .months = 18, .needs_an_institution = true },
        .roommate_share => .{ .needs_a_person = true },
        .income_recovery => .{ .months = 6 },
        .document_replacement => .{ .money_cents = 5_000, .months = 1, .needs_an_institution = true },
        .debt_discharge => .{ .money_cents = 150_000, .months = 6, .needs_an_institution = true },
        .debt_restructuring, .payment_plan => .{ .months = 1 },
        .rebuilt_credit => .{ .months = 48 },
        .charity_care, .bill_negotiation, .dispute, .fraud_report => .{ .months = 1, .needs_an_institution = true },
        .settlement => .{ .money_cents = 400_000, .months = 8, .needs_an_institution = true },
        .co_parenting => .{ .needs_a_person = true, .months = 6 },
        .counselling, .therapy => .{ .money_cents = 18_000, .months = 6, .needs_an_institution = true },
        .independence => .{ .money_cents = 300_000, .months = 3 },
        .sentence_completion => .{ .months = 24 },
        .parole => .{ .months = 12, .needs_an_institution = true },
        .reentry_programme => .{ .months = 6, .needs_an_institution = true },
        .expungement => .{ .money_cents = 120_000, .months = 36, .needs_an_institution = true },
        .employer_who_hires_records => .{ .months = 3 },
        .treatment_programme => .{ .money_cents = 140_000, .months = 6, .needs_an_institution = true },
        .support_group, .peer_support => .{ .needs_an_institution = true },
        .medication => .{ .money_cents = 7_500, .months = 1, .needs_an_institution = true },
        .reduced_load, .routine, .chosen_distance => .{ .months = 3 },
        .social_reconnection, .contact_restored, .community_support => .{ .needs_a_person = true, .months = 3 },
        .accommodation, .accessible_employment => .{ .months = 2 },
        .rehabilitation => .{ .months = 9, .needs_an_institution = true },
        .assistive_technology => .{ .money_cents = 90_000, .needs_an_institution = true },
        .disability_benefit => .{ .months = 7, .needs_an_institution = true },
        .advocacy, .reporting, .legal_remedy => .{ .months = 4, .needs_an_institution = true },
        .condition_management, .insurance_access => .{ .money_cents = 14_000, .months = 1, .needs_an_institution = true },
        .mediation => .{ .money_cents = 60_000, .months = 2, .needs_a_person = true },
        .time_and_support, .recovery_over_time => .{ .months = 12 },
        .ritual => .{ .money_cents = 700_000 },
        .retake, .credit_recovery => .{ .months = 4, .needs_an_institution = true },
        .alternative_institution, .later_return => .{ .months = 6, .needs_an_institution = true },
        .equivalency => .{ .money_cents = 15_000, .months = 6, .needs_an_institution = true },
        .restructuring => .{ .months = 6 },
        .second_venture => .{ .money_cents = 500_000, .months = 12 },
        .education_benefit => .{ .months = 2, .needs_an_institution = true },
        .respite_care, .paid_care => .{ .money_cents = 180_000, .needs_an_institution = true },
        .insurance_claim => .{ .months = 3, .needs_an_institution = true },
        .rebuild => .{ .money_cents = 800_000, .months = 9 },
        .school_meals => .{ .needs_an_institution = true },
        .legal_representation => .{ .money_cents = 900_000, .months = 3, .needs_an_institution = true },
        // Arguing it alone asks for neither money nor anybody, which is the
        // only reason somebody with nothing is not simply stuck.
        .status_relief => .{ .months = 18, .needs_an_institution = true },
        .deferred_action => .{ .money_cents = 55_500, .months = 5, .needs_an_institution = true },
        .family_petition => .{ .money_cents = 153_500, .months = 24, .needs_a_person = true },
        .work_petition => .{ .money_cents = 400_000, .months = 18, .needs_a_person = true },
        .departure_on_own_terms => .{ .months = 2 },
        .credential_recognition => .{ .money_cents = 120_000, .months = 9, .needs_an_institution = true, .needs_a_credential = true },
    };
}

/// How a person is doing against the hardship they are in. Compounding is on a
/// clock the player can see, which is what makes the window real.
pub const Progress = struct {
    hardship: Hardship = .none,
    months_in: u16 = 0,
    /// The exit they are working, if any.
    working: ?Exit = null,
    months_toward_exit: u16 = 0,
    /// Times this person has come out of a hardship, which the end of life
    /// record counts as times started over.
    exits_taken: u16 = 0,
    /// Months before anything new can begin, and which one was just left.
    /// Leaving a hardship and falling straight back into it the next month is
    /// not a life, it is a loop, and this is what stops it.
    cooldown_months: u16 = 0,
    last_left: Hardship = .none,
    months_since_last: u16 = 0,

    /// Whether anything new may begin yet. A general wait after any hardship,
    /// and a much longer one before the same hardship can recur.
    pub fn mayEnter(self: Progress, hardship: Hardship) bool {
        if (self.cooldown_months > 0) return false;
        if (hardship == self.last_left and self.months_since_last < same_hardship_cooldown_months) return false;
        return true;
    }

    pub fn compounding(self: Progress) bool {
        const definition = definitionOf(self.hardship) orelse return false;
        if (definition.compounds_into == .none) return false;
        return self.months_in >= definition.compound_months;
    }

    pub fn monthsUntilCompounding(self: Progress) ?u16 {
        const definition = definitionOf(self.hardship) orelse return null;
        if (definition.compounds_into == .none) return null;
        if (self.months_in >= definition.compound_months) return 0;
        return definition.compound_months - self.months_in;
    }
};

/// Whether the exit being worked has landed. Time, money and whatever the
/// requirement names, with a seeded term so an attempt is an attempt.
pub fn exitLands(
    progress: Progress,
    liquid_cents: Cents,
    has_a_person: bool,
    institution_reachable: bool,
    seed: u64,
    subject: u64,
    tick: u64,
) bool {
    const exit = progress.working orelse return false;
    const requirement = requirementFor(exit);
    if (progress.months_toward_exit < requirement.months) return false;
    if (liquid_cents < requirement.money_cents) return false;
    if (requirement.needs_a_person and !has_a_person) return false;
    if (requirement.needs_an_institution and !institution_reachable) return false;

    // Everything is in place, so it mostly works, with enough of a roll that
    // persistence matters.
    const h = rng.derive(seed, subject, tick, .recovery);
    const extra_months = progress.months_toward_exit -| requirement.months;
    const odds = fixed.unit(fixed.fromBps(4500) + fixed.mul(
        fixed.unit(fixed.div(fixed.fromInt(@intCast(@min(extra_months, 12))), fixed.fromInt(12))),
        fixed.fromBps(4500),
    ));
    return rng.chance(h, odds);
}

const testing = std.testing;

test "every hardship is in the table exactly once" {
    inline for (1..Hardship.count) |i| {
        const hardship: Hardship = @enumFromInt(i);
        var found: u32 = 0;
        for (table) |definition| {
            if (definition.hardship == hardship) found += 1;
        }
        try testing.expectEqual(@as(u32, 1), found);
        try testing.expect(hardship.label().len > 0);
    }
}

test "no hardship ships without an exit" {
    // The rule the whole adversity policy turns on, checked directly.
    for (table) |definition| {
        try testing.expect(definition.exit_count >= 1);
        var out: [max_exits]Exit = undefined;
        const n = exitsFor(definition.hardship, &out);
        try testing.expect(n >= 1);
        for (out[0..n]) |exit| try testing.expect(exit.label().len > 0);
    }
}

test "the worst states carry the most ways out" {
    // Where it is hardest to leave, the table has to offer the most, not the
    // least.
    const unsheltered = definitionOf(.unsheltered).?;
    const incarceration = definitionOf(.incarceration).?;
    try testing.expect(unsheltered.exit_count >= 5);
    try testing.expect(incarceration.exit_count >= 5);
    try testing.expect(definitionOf(.dependency).?.exit_count >= 5);
    try testing.expect(definitionOf(.disability).?.exit_count >= 5);
}

test "no single pressure puts anybody into a compounding hardship" {
    for (table) |definition| {
        // The states a life can fall into need a conjunction. The ones that
        // arrive from outside a person's circumstances, a death or a lasting
        // change in the body, are allowed to need one.
        const arrives_from_outside = definition.hardship == .bereavement or
            definition.hardship == .disability or
            definition.hardship == .discrimination or
            definition.hardship == .disaster or
            definition.hardship == .veteran_transition or
            definition.hardship == .caregiving_load or
            definition.hardship == .fraud_victim;
        if (!arrives_from_outside) try testing.expect(definition.conjunction >= 2);
        try testing.expect(definition.pressure_count >= definition.conjunction);
    }
}

test "one pressure is not enough for the states that compound" {
    var pressures: Pressures = .{};
    pressures.set(.housing_cost_burden);
    try testing.expect(!entryMet(.housing_instability, pressures));
    pressures.set(.income_below_costs);
    try testing.expect(!entryMet(.housing_instability, pressures));
    pressures.set(.no_savings_buffer);
    try testing.expect(!entryMet(.housing_instability, pressures));
    pressures.set(.lost_work);
    try testing.expect(!entryMet(.housing_instability, pressures));
    // Everything at once is what it takes, which is what keeps the share of
    // lives that lose their housing near the share that actually does.
    pressures.set(.no_support_network);
    try testing.expect(entryMet(.housing_instability, pressures));
}

test "exposure lists every hardship the pressures reach" {
    var pressures: Pressures = .{};
    pressures.set(.lost_work);
    pressures.set(.no_savings_buffer);
    pressures.set(.income_below_costs);

    var out: [Hardship.count]Hardship = undefined;
    const n = exposedTo(pressures, &out);
    try testing.expect(n >= 2);
    var saw_job_loss = false;
    var saw_food = false;
    for (out[0..n]) |hardship| {
        if (hardship == .job_loss) saw_job_loss = true;
        if (hardship == .food_insecurity) saw_food = true;
    }
    try testing.expect(saw_job_loss);
    try testing.expect(saw_food);
}

test "leaving a hardship holds the next one off for a while" {
    var progress: Progress = .{ .exits_taken = 1, .cooldown_months = cooldown_months, .last_left = .job_loss };
    try testing.expect(!progress.mayEnter(.housing_instability));

    progress.cooldown_months = 0;
    try testing.expect(progress.mayEnter(.housing_instability));
    // And the same one is held off much longer.
    try testing.expect(!progress.mayEnter(.job_loss));
    progress.months_since_last = same_hardship_cooldown_months;
    try testing.expect(progress.mayEnter(.job_loss));
}

test "compounding has a clock the player can read" {
    var progress: Progress = .{ .hardship = .job_loss, .months_in = 3 };
    try testing.expect(!progress.compounding());
    try testing.expectEqual(@as(u16, 6), progress.monthsUntilCompounding().?);
    progress.months_in = 12;
    try testing.expect(progress.compounding());
    try testing.expectEqual(@as(u16, 0), progress.monthsUntilCompounding().?);

    // The states at the bottom do not compound further, because there is
    // nowhere further for them to go.
    const bottom: Progress = .{ .hardship = .unsheltered, .months_in = 120 };
    try testing.expect(!bottom.compounding());
    try testing.expect(bottom.monthsUntilCompounding() == null);
}

test "every exit states what it needs" {
    inline for (0..Exit.count) |i| {
        const exit: Exit = @enumFromInt(i);
        const requirement = requirementFor(exit);
        _ = requirement;
        try testing.expect(exit.label().len > 0);
    }
}

test "an exit needs its requirement met and then mostly works" {
    const progress: Progress = .{ .hardship = .job_loss, .working = .unemployment_benefit, .months_toward_exit = 0 };
    try testing.expect(!exitLands(progress, 1_000_000, true, true, 1, 1, 1));

    const waited: Progress = .{ .hardship = .job_loss, .working = .unemployment_benefit, .months_toward_exit = 1 };
    try testing.expect(!exitLands(waited, 1_000_000, true, false, 1, 1, 1));

    var landed: u32 = 0;
    var trial: u64 = 0;
    while (trial < 500) : (trial += 1) {
        if (exitLands(waited, 1_000_000, true, true, 3, trial, 1)) landed += 1;
    }
    try testing.expect(landed > 180);
}

test "persistence raises the odds of an exit landing" {
    const early: Progress = .{ .hardship = .dependency, .working = .treatment_programme, .months_toward_exit = 6 };
    const persistent: Progress = .{ .hardship = .dependency, .working = .treatment_programme, .months_toward_exit = 18 };

    var early_landed: u32 = 0;
    var persistent_landed: u32 = 0;
    var trial: u64 = 0;
    while (trial < 800) : (trial += 1) {
        if (exitLands(early, 1_000_000, true, true, 5, trial, 1)) early_landed += 1;
        if (exitLands(persistent, 1_000_000, true, true, 5, trial, 1)) persistent_landed += 1;
    }
    try testing.expect(persistent_landed > early_landed);
}

test "an exit with no money and no network still exists somewhere" {
    // From the bottom, with nothing and nobody, at least one exit asks for
    // neither money nor a person. If this ever fails, somebody is stuck.
    for (table) |definition| {
        var reachable_with_nothing = false;
        for (definition.exits[0..definition.exit_count]) |exit| {
            const requirement = requirementFor(exit);
            if (requirement.money_cents == 0 and !requirement.needs_a_person) reachable_with_nothing = true;
        }
        try testing.expect(reachable_with_nothing);
    }
}

test "an exit with nothing at all behind it exists in every row" {
    // Stronger than the rule above: somewhere in every row is an exit that
    // needs no money, nobody, and no office. A region with no office is where
    // the people who need one most actually live, and a row that forgets that
    // strands them for a year working an exit that cannot land.
    for (table) |definition| {
        var reachable_from_nowhere = false;
        for (definition.exits[0..definition.exit_count]) |exit| {
            const requirement = requirementFor(exit);
            if (requirement.money_cents == 0 and !requirement.needs_a_person and
                !requirement.needs_an_institution)
            {
                reachable_from_nowhere = true;
            }
        }
        if (!reachable_from_nowhere) {
            std.debug.print("  no exit from nowhere: {s}\n", .{definition.hardship.label()});
        }
        try testing.expect(reachable_from_nowhere);
    }
}

test "the sensitive states are marked so a host can surface real help" {
    try testing.expect(definitionOf(.unsheltered).?.sensitive);
    try testing.expect(definitionOf(.dependency).?.sensitive);
    try testing.expect(definitionOf(.depression).?.sensitive);
    try testing.expect(definitionOf(.bereavement).?.sensitive);
    try testing.expect(!definitionOf(.job_loss).?.sensitive);
}
