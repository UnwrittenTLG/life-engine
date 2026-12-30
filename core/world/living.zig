//! The lived day and the lived month: where every subsystem meets. Education
//! gates employment, employment sets income, income sets housing, housing sets
//! stress, stress sets health, health sets debt, and debt sets everything else.
//!
//! This module is the proof of the third pillar. If a subsystem cannot name
//! what it reads and what reads it, it is not wired in here and it is not
//! finished.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const store_mod = @import("../person/store.zig");
const traits_mod = @import("../person/traits.zig");
const needs_mod = @import("../person/needs.zig");
const aging = @import("../person/aging.zig");
const region_mod = @import("../population/region.zig");
const ledger = @import("../money/ledger.zig");
const tax = @import("../money/tax.zig");
const credit_mod = @import("../money/credit.zig");
const benefit = @import("../money/benefit.zig");
const housing = @import("../money/housing.zig");
const credential_mod = @import("../school/credential.zig");
const school_mod = @import("../school/school.zig");
const academics = @import("../school/academics.zig");
const career = @import("../work/career.zig");
const hire = @import("../work/hire.zig");
const shift_mod = @import("../work/shift.zig");
const workplace_mod = @import("../work/workplace.zig");
const health_mod = @import("../health/health.zig");
const care_mod = @import("../health/care.zig");
const mind_mod = @import("../health/mind.zig");
const hardship_mod = @import("../event/hardship.zig");
const justice_mod = @import("../civic/justice.zig");
const immigration_mod = @import("../civic/immigration.zig");
const event_mod = @import("../event/event.zig");
const labour_mod = @import("../population/labour.zig");
const household_mod = @import("../household/household.zig");
const chores_mod = @import("../household/chores.zig");
const placement_mod = @import("../household/placement.zig");
const marriage_mod = @import("../social/marriage.zig");
const parenthood = @import("../social/parenthood.zig");
const reputation_mod = @import("../social/reputation.zig");
const relation = @import("../social/relation.zig");
const genetics = @import("../person/genetics.zig");
const names = @import("../person/names.zig");
const timeline_mod = @import("../timeline/timeline.zig");
const world_mod = @import("world.zig");

const Fx = fixed.Fx;
const Cents = ledger.Cents;
const World = world_mod.World;
const Id = store_mod.Id;

/// The school a person of this age belongs in, or none.
fn schoolForAge(years: u32) ?school_mod.Kind {
    return switch (years) {
        3, 4 => .preschool,
        5...10 => .elementary,
        11...13 => .middle,
        14...17 => .high,
        else => null,
    };
}

fn record(world: *World, person: Id, idx: u32, kind: timeline_mod.Kind, detail: u32, other: Id) void {
    _ = world.records.append(.{
        .tick = world.clock.tick,
        .minute = world.clock.now,
        .person = person,
        .other = other,
        .kind = kind,
        .stage = world.people.stage[idx],
        .age_years = @intCast(@min(aging.ageYears(world.people.born_minute[idx], world.clock.now), 1000)),
        .region = world.people.region[idx],
        .detail = detail,
    }) catch {};
}

/// Household resources per head, which a dozen systems read.
fn resourcesOf(world: *const World, idx: u32) Fx {
    const h = world.households.get(world.people.household[idx]) orelse return fixed.fromBps(2000);
    const per_head = h.resourcesPerHead();
    const ratio = @divTrunc(@as(i64, per_head) * fixed.one, 100_000);
    return fixed.unit(@intCast(@min(ratio, @as(i64, fixed.one))));
}

fn candidateOf(world: *const World, idx: u32) career.Candidate {
    const employment = world.employment[idx];
    return .{
        .age_years = @intCast(@min(aging.ageYears(world.people.born_minute[idx], world.clock.now), 1000)),
        .credential = world.education[idx].holdings,
        .total_experience_months = employment.total_experience_months,
        .family_experience_months = employment.family_experience_months,
        .key_aptitude = fixed.half,
        .has_record = world.record[idx].shows(),
        .region_id = world.people.region[idx],
    };
}

/// Enrol, advance or finish an education. Called on a term boundary rather
/// than every day, which is what keeps the school system off the hot path.
pub fn schoolTerm(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    const education = &world.education[idx];

    // The years a child is simply placed in school by the system around them.
    if (schoolForAge(years)) |kind| {
        // Not again, once it is held. Re-enrolling into a programme somebody
        // already finished is how a diploma turns into six hundred credits.
        const already = kind.awards() != .none and education.holdings.hasCredential(kind.awards());
        if (!already and (!education.enrolment.active or education.enrolment.institution_kind != kind)) {
            const institution = school_mod.defaultFor(kind, world.people.region[idx]);
            // A programme that awards no credential still takes its years.
            // Sizing it from the credential alone would finish elementary
            // school on the first day.
            const awarded = kind.awards();
            const credits: u16 = if (awarded == .none)
                @as(u16, @intCast(@divTrunc(kind.durationMonths(), 4))) * 15
            else
                awarded.creditsRequired();
            education.enrolment = .{
                .institution_kind = kind,
                .region_id = world.people.region[idx],
                .toward = awarded,
                .credits_needed = credits,
                .teaching = institution.teaching,
                // A school term is three credits, not a college load.
                .credits_per_term = 3,
                .active = true,
            };
            record(world, person, idx, .enrolled, @intFromEnum(kind), store_mod.nobody);
        }
    }

    if (!education.enrolment.active) {
        education.months_out +|= 4;
        return;
    }

    // A term of coursework. The grade reads six systems at once, which is the
    // whole point of the education subsystem.
    const institution = school_mod.defaultFor(education.enrolment.institution_kind, education.enrolment.region_id);

    // What the programme asks of somebody, which is the difference between
    // school and a degree and is why a transcript is not a formality.
    const kind_now = education.enrolment.institution_kind;
    const difficulty: Fx = switch (kind_now) {
        .preschool, .elementary => fixed.fromBps(2000),
        .middle => fixed.fromBps(3200),
        .high, .ged_programme => fixed.fromBps(4200),
        .community_college, .trade_school, .online, .nursing, .apprenticeship => fixed.fromBps(5500),
        .university, .military_training, .homeschool => fixed.fromBps(6500),
        .graduate => fixed.fromBps(7500),
        .medical, .law => fixed.fromBps(8500),
    };
    const expected_hours: u8 = switch (kind_now) {
        .preschool, .elementary => 2,
        .middle => 4,
        .high, .ged_programme => 6,
        .community_college, .trade_school, .online, .nursing => 12,
        .university, .apprenticeship, .military_training, .homeschool => 15,
        .graduate => 20,
        .medical, .law => 28,
    };

    const course: academics.Course = .{
        .subject = .english,
        .difficulty = difficulty,
        .credits = education.enrolment.creditsPerTerm(),
        .study_hours_expected = expected_hours,
    };

    const needs = world.people.needVec(idx);
    const working_hours = world.employment[idx].hours_per_week;

    // Study is an allocation, not a given. What is left after work and sleep,
    // scaled by how much of it this person actually uses.
    const grit = traits_mod.get(world.people.traitVec(idx), .conscientiousness);
    const spare: u8 = if (working_hours >= 40) 6 else if (working_hours >= 30) 12 else if (working_hours > 0) 20 else 30;
    const study_hours: u8 = @intCast(fixed.toInt(fixed.mul(fixed.fromInt(spare), fixed.unit(fixed.fromBps(3500) + fixed.mul(grit, fixed.fromBps(6500))))));
    const conditions: academics.Conditions = .{
        .aptitude = world.people.aptitudesOf(idx)[@intFromEnum(academics.Subject.english.reads())],
        .study_hours = study_hours,
        .attendance = fixed.unit(fixed.one - fixed.mul(world.mind[idx].stress, fixed.fromBps(3000))),
        .rested = needs_mod.get(needs, .energy),
        .stress = world.mind[idx].stress,
        .teaching = institution.teaching,
        .conscientiousness = traits_mod.get(world.people.traitVec(idx), .conscientiousness),
        .household_support = resourcesOf(world, idx),
    };

    const grade = academics.grade(course, conditions, world.config.seed, person, world.clock.tick);

    // A transcript starts at high school. The years before it are schooling,
    // not a record anybody carries, and counting them turns a diploma into
    // six hundred credits.
    const on_the_transcript = switch (kind_now) {
        .preschool, .elementary, .middle => false,
        else => true,
    };
    if (on_the_transcript) education.transcript.record(course, grade);
    if (grade.passing()) {
        education.enrolment.credits_done += course.credits;
        // Schooling raises the aptitude it reads, which is how a good school
        // compounds and a bad one does not.
        const apt = &world.people.aptitudesOf(idx)[@intFromEnum(academics.Subject.english.reads())];
        apt.* = fixed.unit(apt.* + fixed.mul(institution.teaching, fixed.fromBps(120)));
    }

    // Leaving without finishing. The most common reason is not the coursework:
    // it is money, hours and what else is going on. The credits are kept,
    // which is what makes going back at thirty two possible.
    if (years >= 16 and education.enrolment.toward != .none) {
        const pressure = fixed.unit(
            fixed.mul(world.mind[idx].stress, fixed.fromBps(3500)) +
                (if (world.book.liquid(idx) < 50_000) fixed.fromBps(3000) else 0) +
                (if (working_hours >= 30) fixed.fromBps(2500) else 0) +
                (if (world.progress[idx].hardship != .none) fixed.fromBps(3000) else 0) +
                (if (!grade.passing()) fixed.fromBps(2500) else 0),
        );
        const resolve = traits_mod.get(world.people.traitVec(idx), .conscientiousness);
        const odds = fixed.unit(pressure - fixed.mul(resolve, fixed.fromBps(4000)));
        const h = rng.derive(world.config.seed, person, world.clock.tick, .milestone);
        if (rng.chance(h, fixed.mul(odds, fixed.fromBps(3500)))) {
            education.enrolment.active = false;
            education.enrolment.left_early = true;
            education.months_out = 0;
            record(world, person, idx, .left_education, @intFromEnum(education.enrolment.toward), store_mod.nobody);
            return;
        }
    }

    if (education.enrolment.complete()) {
        const awarded = education.enrolment.toward;
        if (awarded != .none) {
            education.holdings.award(awarded);
            reputation_mod.witnessed(&world.standing[idx], .family, .graduation, 5);
            reputation_mod.witnessed(&world.standing[idx], .school, .graduation, 6);
            record(world, person, idx, .graduated, @intFromEnum(awarded), store_mod.nobody);
            world.publish(.{ .kind = .milestone_reached, .person = person, .minute = world.clock.now, .detail = @intFromEnum(awarded) });
        }
        education.enrolment.active = false;
        education.months_out = 0;
    }
}

/// Whether to go back to school, and to what. Called every month for every
/// adult, which is what keeps education open at any age rather than only at
/// eighteen: a forty five year old warehouse worker gets this call too.
pub fn considerEducation(world: *World, person: Id, idx: u32) void {
    const education = &world.education[idx];
    if (education.enrolment.active) return;

    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 16) return;

    const held = education.holdings.credential;

    // Somebody who left school early finishes it first, through the
    // equivalency, which is open admission and nearly free.
    // Which way, which is the fork most lives actually face at eighteen. A
    // hand aptitude points at a trade; a verbal or quantitative one points at
    // a classroom; a strong record and real ambition point straight at a
    // degree. None of them is the better answer.
    const manual = world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.manual)];
    const academic = @max(
        world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.verbal)],
        world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.quantitative)],
    );
    const drive = traits_mod.get(world.people.traitVec(idx), .ambition);
    const gpa = education.transcript.gpaCentis();

    const kind: school_mod.Kind = if (!held.satisfies(.high_school))
        .ged_programme
    else if (held == .high_school or held == .ged) blk: {
        if (manual > academic + fixed.fromBps(500)) {
            // The trades. An apprenticeship pays while it teaches, which is
            // the route for somebody who cannot stop earning.
            break :blk if (drive > fixed.half) .apprenticeship else .trade_school;
        }
        if (gpa >= 300 and drive > fixed.fromBps(6000)) break :blk .university;
        break :blk .community_college;
    } else if (held == .associate)
        .university
    else if (held == .certificate or held == .apprenticeship)
        .community_college
    else if (held == .bachelor)
        .graduate
    else
        return;

    const wanted = kind.awards();
    if (wanted == .none or held.satisfies(wanted)) return;

    const institution = school_mod.defaultFor(kind, world.people.region[idx]);
    const household = world.households.get(world.people.household[idx]);
    const household_income: Cents = if (household) |h| h.income_cents else world.employment[idx].monthly_wage_cents;

    const admission = school_mod.apply(institution, .{
        .gpa_centis = education.transcript.gpaCentis(),
        .test_score = education.transcript.test_score,
        .activities = 0,
        .credential = held,
        .years_out = education.months_out / 12,
        .household_income_cents = household_income,
    }, world.config.seed, person, world.clock.tick);
    if (!admission.admitted) return;

    const employed = world.employment[idx].employed();
    const occupation = career.byId(world.employment[idx].occupation_id);
    const aid = school_mod.aidFor(.{
        .cost_cents = institution.tuition_cents + institution.fees_cents,
        .household_income_cents = household_income,
        .household_size = if (household) |h| h.member_count else 1,
        .gpa_centis = education.transcript.gpaCentis(),
        .employed = employed,
        .employer_tuition = if (occupation) |o| o.tuition_benefit else false,
        .dependent = years < 24,
    });

    // Whether they actually go. Ambition and curiosity pull; the income gap
    // and a household depending on them push back. Most people do not go, and
    // the ones who do are the story.
    const ambition = traits_mod.get(world.people.traitVec(idx), .ambition);
    const curiosity = traits_mod.get(world.people.traitVec(idx), .curiosity);
    const dependants: Fx = if (household) |h| fixed.mul(fixed.fromInt(h.childrenCount()), fixed.fromBps(1500)) else 0;
    const affordable = aid.total() >= institution.tuition_cents;

    var pull = fixed.unit(
        fixed.mul(ambition, fixed.fromBps(4000)) +
            fixed.mul(curiosity, fixed.fromBps(2500)) +
            (if (affordable) fixed.fromBps(2500) else 0) -
            dependants,
    );
    // The equivalency is the one nearly everybody who needs it will take.
    if (wanted == .ged) pull = fixed.unit(pull + fixed.fromBps(4000));

    // When, as much as whether. Most people who go, go in the few years after
    // they finish school or after something ends a job; the rest go later and
    // rarely, which is the returning adult the Second Chance system is for.
    const fresh = education.months_out <= 36;
    const after_a_shock = world.employment[idx].separation == .laid_off or
        world.progress[idx].hardship != .none or
        (world.employment[idx].searching and world.employment[idx].months_searching >= 3);
    const monthly_scale: Fx = if (fresh or after_a_shock) fixed.fromBps(90) else fixed.fromBps(5);

    const h = rng.derive(world.config.seed, person, world.clock.tick, .development);
    if (!rng.chance(h, fixed.mul(pull, monthly_scale))) return;

    // The debt is real and follows them for decades.
    if (aid.debtTaken() > 0) {
        world.book.borrow(idx, .checking, .student_loan, aid.debtTaken());
        record(world, person, idx, .debt_taken, @intCast(@min(aid.debtTaken(), std.math.maxInt(u32))), store_mod.nobody);
    }
    const out_of_pocket = @max(institution.tuition_cents + institution.fees_cents - aid.total(), 0);
    _ = world.book.spend(idx, .checking, .tuition, out_of_pocket);

    // Credit for what they already did, which is why dropping out at nineteen
    // is not starting from nothing at thirty two.
    const transferred = credential_mod.transferCredits(
        education.transcript.credits_earned,
        institution.transfer_acceptance_bps,
        wanted.creditsRequired(),
    );
    const prior = credential_mod.priorLearningCredits(
        world.employment[idx].total_experience_months,
        world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.verbal)],
    );

    education.enrolment = .{
        .institution_kind = kind,
        .region_id = world.people.region[idx],
        .toward = wanted,
        .credits_needed = wanted.creditsRequired(),
        .credits_done = @min(transferred + prior, wanted.creditsRequired()),
        .part_time = employed,
        .teaching = institution.teaching,
        .tuition_per_term_cents = @divTrunc(institution.tuition_cents, 3),
        .active = true,
    };
    record(world, person, idx, .enrolled, @intFromEnum(kind), store_mod.nobody);
}

/// Looking for work, and finding it. The whole pipeline, once a month, which
/// is the cadence a search actually moves at.
pub fn jobSearch(world: *World, person: Id, idx: u32) void {
    const employment = &world.employment[idx];
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 16) return;
    if (employment.employed()) return;

    employment.searching = true;
    employment.months_searching +|= 1;

    // Whether they are permitted to work here at all. Somebody without
    // permission still works, because people do: cash, no insurance, no
    // record of it, and about two thirds of the going rate. Somebody who is
    // not permitted to work at all and will not risk it takes nothing.
    const papers = world.papers[idx];
    if (!papers.status.mayWork()) {
        if (!papers.status.worksWithoutPermission()) return;
    }

    const candidate = candidateOf(world, idx);
    const market = world.markets[@min(world.people.region[idx], world.markets.len - 1)];

    // What is open here that this person can actually be hired for. One pass
    // over the catalogue, which is small and in index order.
    var best: ?career.Occupation = null;
    var best_wage: Cents = 0;
    for (career.catalogue) |occupation| {
        if (labour_mod.effectiveOpenings(market, occupation.family) == 0) continue;
        // Nobody is hired into self-employment or into office. Those are
        // entered by deciding to, not by applying, and the host drives them.
        if (occupation.wage == .self_employed or occupation.family == .elected_office) continue;
        if (occupation.family == .entrepreneurship) continue;
        if (career.gapFor(occupation, candidate) != .none) continue;
        const wage = career.monthlyWageCents(occupation, candidate, fixed.half, occupation.hours_per_week);
        if (wage > best_wage) {
            best_wage = wage;
            best = occupation;
        }
    }
    const occupation = best orelse return;

    // A referral, if they know somebody. The social graph paying off
    // economically is one line of code and years of play.
    var channel: hire.Channel = .job_board;
    var inside: Fx = 0;
    if (world.edges.closest(&world.people, person, world.today())) |edge| {
        if (edge.closeness > fixed.fromBps(5000)) {
            channel = .referral;
            inside = edge.closeness;
        }
    }

    if (!labour_mod.applicationAnswered(market, occupation.family, channel.strength(), world.config.seed, person, world.clock.tick)) return;

    const application: hire.Application = .{
        .occupation_id = occupation.id,
        .channel = channel,
        .availability_hours = occupation.hours_per_week,
        .availability_nights = true,
        .availability_weekends = true,
        .inside_closeness = inside,
    };
    if (!hire.screen(occupation, candidate, application)) return;

    const needs = world.people.needVec(idx);
    const interview: hire.Interview = .{
        .preparation = traits_mod.get(world.people.traitVec(idx), .conscientiousness),
        .social = world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.social)],
        .relevant_experience_months = employment.family_experience_months,
        .composure = fixed.unit(needs_mod.get(needs, .energy) - world.mind[idx].stress),
    };
    const interviewer: hire.Interviewer = .{
        .warmth = fixed.half,
        .mood = fixed.half,
        .familiarity = inside,
    };

    const result = hire.interview(occupation, application, interview, interviewer, world.config.seed, person, world.clock.tick);
    if (!result.passed) return;

    var offer = hire.offerFor(occupation, candidate, result, occupation.hours_per_week);
    if (papers.status.worksWithoutPermission()) {
        // Cash, under the rate, and none of it counts toward a pension, a
        // benefit or a mortgage later.
        offer.monthly_wage_cents = @divTrunc(offer.monthly_wage_cents * 65, 100);
    }
    const cap = papers.status.hoursCap();
    if (offer.hours_per_week > cap) {
        offer.monthly_wage_cents = @divTrunc(offer.monthly_wage_cents * @as(Cents, cap), @as(Cents, offer.hours_per_week));
        offer.hours_per_week = cap;
    }
    employment.occupation_id = occupation.id;
    employment.employer = world.people.region[idx] + 1;
    employment.monthly_wage_cents = offer.monthly_wage_cents;
    employment.hours_per_week = offer.hours_per_week;
    employment.months_in_role = 0;
    employment.performance = fixed.half;
    employment.searching = false;
    employment.months_searching = 0;
    employment.separation = .none;
    world.attendance[idx] = .{ .paid_leave_remaining = occupation.paid_leave_days };

    if (occupation.health_insurance and world.finance[idx].coverage == .none and
        !papers.status.worksWithoutPermission())
    {
        world.finance[idx].coverage = .employer;
    }
    record(world, person, idx, .hired, occupation.id, store_mod.nobody);
    world.pressures[idx].clear(.lost_work);
}

/// A day at work. Needs, performance, pay accrual and whatever happened on the
/// floor.
pub fn workDay(world: *World, person: Id, idx: u32, day_index: u64) void {
    const employment = &world.employment[idx];
    if (!employment.employed()) return;
    const occupation = career.byId(employment.occupation_id) orelse return;

    const week = shift_mod.postWeek(occupation, employment.hours_per_week, world.config.seed, person, day_index / 7);
    const weekday = calendar.weekdayOfMinute(world.clock.now);
    if (!week.worksOn(weekday)) return;
    const hours = week.hours[@intFromEnum(weekday)];
    if (hours == 0) return;

    const needs = world.people.needVecMut(idx);
    const penalty = fixed.unit(
        needs_mod.performancePenalty(needs) +
            world.health[idx].capacityPenalty() +
            world.mind[idx].performancePenalty(),
    );

    // Somebody too far gone does not make it in, which is how attendance
    // points accumulate without anybody choosing them.
    if (penalty > fixed.fromBps(7500)) {
        world.attendance[idx].missShift(false);
        if (world.attendance[idx].terminable()) separate(world, person, idx, .dismissed_for_attendance);
        return;
    }

    const conditions: shift_mod.Conditions = .{
        .capability = fixed.unit(fixed.one - penalty),
        .needs_penalty = penalty,
        .conscientiousness = traits_mod.get(world.people.traitVec(idx), .conscientiousness),
        .key_aptitude = world.people.aptitudesOf(idx)[@intFromEnum(occupation.key_aptitude)],
        .crew_morale = world.workplaces[@min(world.people.region[idx], world.workplaces.len - 1)].morale,
    };

    const hourly: Cents = switch (occupation.wage) {
        .hourly, .tipped, .piece => @max(occupation.base_wage_cents, career.hourlyFloorCents(world.people.region[idx])),
        else => 0,
    };
    const outcome = shift_mod.work(occupation, hours, hourly, conditions, world.config.seed, person, world.clock.tick);

    // Performance is a running average rather than the last shift.
    employment.performance = fixed.unit(fixed.lerp(employment.performance, outcome.performance, fixed.fromBps(1500)));

    if (outcome.gross_cents > 0) {
        world.book.earn(idx, .checking, .wages, outcome.gross_cents);
        world.finance[idx].gross_year_cents += outcome.gross_cents;
        world.finance[idx].wage_year_cents += outcome.gross_cents;
    }
    if (outcome.tips_cents > 0) {
        world.book.earn(idx, .cash, .tips, outcome.tips_cents);
        world.finance[idx].gross_year_cents += outcome.tips_cents;
    }
    if (outcome.injury) {
        world.health[idx].add(.injury_minor);
        world.pressures[idx].set(.health_event);
        record(world, person, idx, .diagnosed, @intFromEnum(health_mod.Condition.injury_minor), store_mod.nobody);
    }

    // The shift costs the body what the task asks of it.
    var exertion: Fx = 0;
    for (occupation.tasks[0..occupation.task_count]) |task| exertion += task.exertion();
    needs_mod.decayMinutes(needs, world.people.traitVec(idx), fixed.unit(@divTrunc(exertion, occupation.task_count)), @as(u64, hours) * 60);

    const incident = workplace_mod.incidentFor(occupation, world.workplaces[@min(world.people.region[idx], world.workplaces.len - 1)], world.config.seed, person, world.clock.tick);
    if (incident != .none) {
        world.memories.remember(&world.people, person, .{
            .tick = world.clock.tick,
            .minute = world.clock.now,
            .kind = if (incident.valence() < fixed.fromBps(3000)) .slight else .routine,
            .valence = incident.valence(),
            .detail = @intFromEnum(incident),
        }, world.config.seed) catch {};
        if (incident == .manager_unfair or incident == .blamed_publicly) {
            employment.manager_opinion = fixed.unit(employment.manager_opinion - fixed.fromBps(600));
        }
        if (incident == .praised_publicly or incident == .manager_fair) {
            employment.manager_opinion = fixed.unit(employment.manager_opinion + fixed.fromBps(600));
        }
    }
}

/// Leaving a job, however it happened.
pub fn separate(world: *World, person: Id, idx: u32, how: shift_mod.Separation) void {
    const employment = &world.employment[idx];
    if (!employment.employed()) return;

    // The prior wage is read before it is cleared. Taking it afterwards is how
    // every retirement benefit ends up paying the floor.
    world.finance[idx].prior_wage_cents = employment.monthly_wage_cents;
    employment.separation = how;
    employment.occupation_id = career.no_occupation;
    employment.monthly_wage_cents = 0;
    employment.hours_per_week = 0;
    employment.searching = true;
    employment.months_searching = 0;
    world.pressures[idx].set(.lost_work);

    // Employer coverage goes with the job, which is the coupling that makes a
    // layoff a health event as well as a money one.
    if (world.finance[idx].coverage == .employer) world.finance[idx].coverage = .none;

    // Losing a job is seen where the work was and where somebody lives.
    // Retiring is not losing a job, and has its own entry above.
    if (how != .retired) {
        reputation_mod.witnessed(&world.standing[idx], .workplace, .a_job_lost, 5);
        reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .a_job_lost, 2);
    }

    const kind: timeline_mod.Kind = switch (how) {
        .laid_off, .position_eliminated, .business_closed => .laid_off,
        .dismissed_for_cause, .dismissed_for_attendance => .dismissed,
        .retired => .left_job,
        else => .left_job,
    };
    record(world, person, idx, kind, @intFromEnum(how), store_mod.nobody);
}

/// The month: pay the bills, read the benefits, accrue the interest, step the
/// mind, roll the health, and see where the hardships stand.
pub fn month(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);

    // A life that is not in the setting still runs. Somebody on their way here
    // is growing up somewhere else, and somebody who has left is living there;
    // health, family and age happen either way, and this country's payroll,
    // schools and assistance do not.
    if (world.papers[idx].departed) {
        abroadMonth(world, person, idx, years);
        return;
    }
    const region = region_mod.byId(world.people.region[idx]);
    const employment = &world.employment[idx];
    const finance = &world.finance[idx];

    // A salary arrives monthly rather than shift by shift.
    if (employment.employed()) {
        const occupation = career.byId(employment.occupation_id).?;
        if (occupation.wage == .salary or occupation.wage == .commission or occupation.wage == .self_employed) {
            world.book.earn(idx, .checking, if (occupation.wage == .self_employed) .self_employment else .wages, employment.monthly_wage_cents);
            finance.gross_year_cents += employment.monthly_wage_cents;
            finance.wage_year_cents += employment.monthly_wage_cents;
        }
        employment.months_in_role +|= 1;
        employment.total_experience_months +|= 1;
        employment.family_experience_months +|= 1;
        // Work paid in cash builds no entitlement. Years of it count for
        // nothing when a pension or a benefit is finally worked out, which is
        // the part people find out about last.
        if (!world.papers[idx].working_without_permission) {
            finance.covered_quarters = @min(finance.covered_quarters + 1, 160);
        }
    }

    // Withholding, which is why a refund is the common outcome.
    const monthly_gross = @divTrunc(finance.gross_year_cents, @max(@as(Cents, 1), @as(Cents, (calendar.monthIndex(world.clock.now) % 12) + 1)));
    if (monthly_gross > 0) {
        const held = tax.withholdingFor(monthly_gross, 12, .{
            .status = @enumFromInt(finance.filing_status),
            .region_id = world.people.region[idx],
        });
        const paid = world.book.spend(idx, .checking, .taxes, held);
        finance.withheld_cents += paid;
    }

    // The household's income is what its members actually earn. Leaving it at
    // the figure it was created with is how a manager on a good wage keeps
    // drawing assistance, so it is recomputed before anything reads it.
    if (world.households.get(world.people.household[idx])) |h| {
        var pooled: Cents = 0;
        var member: u8 = 0;
        while (member < h.member_count) : (member += 1) {
            if (world.people.resolve(h.members[member])) |member_idx| {
                pooled += world.employment[member_idx].monthly_wage_cents;
            }
        }
        h.income_cents = @intCast(@max(pooled, 0));
    }

    // The household's own bills, paid by whoever is in it.
    if (world.households.get(world.people.household[idx])) |h| {
        if (h.indexOfMember(person)) |slot| {
            const is_head = h.roles[slot] == .head or h.roles[slot] == .partner;
            if (is_head and h.housing_cost_cents > 0) {
                const share = @divTrunc(h.housing_cost_cents, @max(1, @as(Cents, h.adults())));
                const paid = world.book.spend(idx, .checking, .rent_paid, share);
                if (paid < share) {
                    world.pressures[idx].set(.housing_cost_burden);
                    world.pressures[idx].set(.income_below_costs);
                } else if (h.housingBurden() < fixed.fromBps(3300)) {
                    world.pressures[idx].clear(.housing_cost_burden);
                }
            }
            if (is_head) {
                const utilities = @divTrunc(@as(Cents, 18_000) * (5_000 + @as(Cents, fixed.toBps(region.winter_severity))), 10_000);
                _ = world.book.spend(idx, .checking, .utilities, utilities);
            }
        }
    }

    // Food, every month, for everybody old enough to be feeding themselves.
    if (years >= 18) {
        const food = @divTrunc(@as(Cents, 32_000) * (5_000 + @as(Cents, fixed.toBps(region.rent_index))), 10_000);
        const paid = world.book.spend(idx, .checking, .food, food);
        if (paid < @divTrunc(food, 2)) {
            world.pressures[idx].set(.income_below_costs);
        }
    }

    // Insurance and care.
    if (finance.coverage != .none) {
        _ = world.book.spend(idx, .checking, .insurance, finance.coverage.premiumCents());
    } else if (years >= 26) {
        world.pressures[idx].set(.no_insurance);
    }

    // Interest on what is owed, which is why debt that is not serviced grows.
    inline for (.{ ledger.Account.credit_card, ledger.Account.student_loan, ledger.Account.auto_loan, ledger.Account.medical_debt }) |account| {
        const owed = -world.book.balance(idx, account);
        if (owed > 0) {
            const rate: i64 = switch (account) {
                .credit_card => 2_200,
                .student_loan => 532,
                .auto_loan => 780,
                else => 0,
            };
            world.book.accrue(idx, account, credit_mod.monthlyInterest(owed, rate));
            const payment = @max(@divTrunc(owed, 40), 2_500);
            const paid = world.book.repay(idx, .checking, account, payment);
            if (paid == 0) {
                world.finance[idx].file.missed_payments +|= 1;
                world.finance[idx].file.delinquency = world.finance[idx].file.delinquency.next();
                // One missed payment is private. A run of them is not: a
                // collector calls the people somebody gave as references.
                if (world.finance[idx].file.missed_payments == 3) {
                    reputation_mod.witnessed(&world.standing[idx], .family, .a_debt_unpaid, 3);
                    reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .a_debt_unpaid, 2);
                }
                // A missed payment is not yet a burden. The burden is the debt
                // service actually taking a share of what somebody earns, which
                // is the thing bankruptcy is about.
                const income = @max(employment.monthly_wage_cents, 1);
                if (@divTrunc(world.book.totalDebt(idx) * 100, income) > 600) {
                    world.pressures[idx].set(.debt_service_burden);
                }
            } else {
                world.finance[idx].file.on_time_payments +|= 1;
            }
        }
    }
    finance.file.history_months +|= 1;

    // Savings: whatever is left over, which for most people is nothing.
    const liquid = world.book.balance(idx, .checking);
    if (liquid > 200_000) {
        world.book.post(idx, .savings, .checking, @divTrunc(liquid - 200_000, 4));
    }
    if (world.book.liquid(idx) < 100_000) {
        world.pressures[idx].set(.no_savings_buffer);
    } else {
        world.pressures[idx].clear(.no_savings_buffer);
    }

    // Benefits, which are applied for rather than granted, and which the
    // household's own figures decide.
    const household = world.households.get(world.people.household[idx]);
    const situation: benefit.Situation = .{
        .income_cents = if (household) |h| h.income_cents else employment.monthly_wage_cents,
        .household_size = if (household) |h| h.member_count else 1,
        .children = if (household) |h| h.childrenCount() else 0,
        .region_id = world.people.region[idx],
        .age_years = @intCast(@min(years, 1000)),
        .laid_off = employment.separation == .laid_off and !employment.employed(),
        .covered_quarters = finance.covered_quarters,
        .prior_wage_cents = finance.prior_wage_cents,
        .liquid_assets_cents = world.book.liquid(idx),
        .housing_cost_cents = if (household) |h| h.housing_cost_cents else 0,
        .disabled = world.health[idx].has(.mobility_impairment) or world.health[idx].has(.cognitive_impairment),
        .veteran = world.service[idx].discharge != .none,
        .lawfully_present = !world.papers[idx].status.worksWithoutPermission(),
    };
    if (years >= 18) {
        var eligible_situation = situation;
        // Retirement is claimed rather than granted: somebody still working
        // has not claimed it.
        if (employment.employed()) eligible_situation.age_years = @min(eligible_situation.age_years, 61);
        const package = benefit.packageFor(eligible_situation);
        if (package.monthly_cents > 0) {
            world.book.earn(idx, .checking, .benefits, package.monthly_cents);
            if (package.has(.medicaid) and finance.coverage == .none) finance.coverage = .medicaid;
            if (package.has(.nutrition)) world.pressures[idx].clear(.income_below_costs);
        }
    }

    // The mind, which reads everything above.
    const load: mind_mod.Load = .{
        .financial = if (household) |h| h.housingBurden() else fixed.half,
        .work = if (employment.employed()) fixed.mul(fixed.fromInt(employment.hours_per_week), fixed.fromBps(150)) else fixed.fromBps(6000),
        .isolation = world.edges.isolation(&world.people, person, world.today()),
        .conflict = 0,
        .physical = world.health[idx].capacityPenalty(),
        .caregiving = if (household) |h| fixed.mul(fixed.fromInt(h.childrenCount()), fixed.fromBps(1200)) else 0,
        .grief = 0,
    };
    // What somebody reaches for. The fastest relief is the one that costs the
    // most, and under enough load with enough of it around, people reach for
    // it. Without this nobody in the simulation ever develops a dependency,
    // which the fuzzer's own report showed as a flat zero.
    const resilience = traits_mod.get(world.people.traitVec(idx), .resilience);
    const impulsivity = traits_mod.get(world.people.traitVec(idx), .impulsivity);
    const pressure = load.total();
    const reach_h = rng.derive(world.config.seed, person, world.clock.tick, .mood);
    const relief: ?mind_mod.Relief = blk: {
        if (years < 16) break :blk null;
        if (world.mind[idx].in_treatment) break :blk .support_group;
        // Already dependent: the pull is the dependency itself.
        if (world.mind[idx].dependency > fixed.fromBps(3000)) {
            if (rng.chance(reach_h, fixed.mul(world.mind[idx].dependency, fixed.fromBps(7000)))) break :blk .substance;
        }
        const reach = fixed.unit(
            fixed.mul(pressure, fixed.fromBps(5000)) +
                fixed.mul(impulsivity, fixed.fromBps(3000)) -
                fixed.mul(resilience, fixed.fromBps(3000)),
        );
        // Reaching for it has to happen often enough that it can build at all.
        // At a quarter of this rate the decay between uses outran the use and
        // nobody in the simulation ever developed a dependency.
        if (rng.chance(reach_h, fixed.mul(reach, fixed.fromBps(4300)))) break :blk .substance;
        // Otherwise the things that work slowly, when there is anybody or
        // anything to do them with.
        if (rng.chance(rng.stream(reach_h, 1), fixed.fromBps(3500))) {
            break :blk if (world.edges.degreeOf(&world.people, person) > 1) .time_with_people else .routine;
        }
        break :blk null;
    };

    // Treatment, once a dependency is established and somebody can reach it.
    if (world.mind[idx].dependencyEstablished() and !world.mind[idx].in_treatment) {
        if (!world.health[idx].has(.dependency)) {
            world.health[idx].add(.dependency);
            record(world, person, idx, .diagnosed, @intFromEnum(health_mod.Condition.dependency), store_mod.nobody);
            world.pressures[idx].set(.health_event);
            reputation_mod.witnessed(&world.standing[idx], .family, .a_dependency_seen, 4);
        }
        const reachable = region_mod.byId(world.people.region[idx]).care_index > fixed.fromBps(2500);
        if (reachable and rng.chance(rng.stream(reach_h, 2), fixed.fromBps(600))) {
            world.mind[idx].in_treatment = true;
            record(world, person, idx, .recovered, @intFromEnum(health_mod.Condition.dependency), store_mod.nobody);
        }
    }
    if (world.mind[idx].in_treatment and world.mind[idx].dependency < fixed.fromBps(1200)) {
        world.mind[idx].in_treatment = false;
        world.health[idx].resolve(.dependency);
        reputation_mod.witnessed(&world.standing[idx], .family, .recovery_seen, 4);
    }

    mind_mod.step(&world.mind[idx], load, world.people.traitVec(idx), relief, world.config.seed, person, world.clock.tick);
    world.people.stress[idx] = world.mind[idx].stress;
    world.people.mood[idx] = world.mind[idx].mood;
    if (world.mind[idx].stress > fixed.fromBps(6500)) {
        world.pressures[idx].set(.sustained_stress);
    } else {
        world.pressures[idx].clear(.sustained_stress);
    }

    // Health: onset, care, recovery.
    healthMonth(world, person, idx, years);

    // Who they are with, who is coming, whose childhood is where, and whether
    // a working life has ended.
    retirementMonth(world, person, idx);
    justiceMonth(world, person, idx);
    marriageMonth(world, person, idx);
    parenthoodMonth(world, person, idx);
    placementMonth(world, person, idx);

    // What people have heard, and what a month of quiet does to it.
    reputation_mod.month(&world.standing[idx]);

    // Whether they are permitted to be here, and what it takes to stay.
    immigrationMonth(world, person, idx, years);

    // Where the hardships stand.
    hardshipMonth(world, person, idx);

    // The social network, or the absence of one.
    if (world.edges.isolation(&world.people, person, world.today()) > fixed.fromBps(8000)) {
        world.pressures[idx].set(.no_support_network);
    } else {
        world.pressures[idx].clear(.no_support_network);
    }
    world.people.chronic[idx] = world.health[idx].chronic_load;
}

fn healthMonth(world: *World, person: Id, idx: u32, years: u32) void {
    const occupation = career.byId(world.employment[idx].occupation_id);
    const risk: health_mod.Risk = .{
        .age_years = @intCast(@min(years, 1000)),
        .inherited_cardiac = world.people.riskOf(idx)[@intFromEnum(store_mod.Risk.cardiac)],
        .inherited_metabolic = world.people.riskOf(idx)[@intFromEnum(store_mod.Risk.metabolic)],
        .inherited_mood = world.people.riskOf(idx)[@intFromEnum(store_mod.Risk.mood)],
        .inherited_dependency = world.people.riskOf(idx)[@intFromEnum(store_mod.Risk.dependency)],
        .occupational_exposure = if (occupation) |o| o.exposure else 0,
        .injury_rate = if (occupation) |o| o.injury_rate else 0,
        .stress = world.mind[idx].stress,
        .isolation = world.edges.isolation(&world.people, person, world.today()),
        .deprivation = fixed.unit(fixed.one - resourcesOf(world, idx)),
    };

    const onset = health_mod.rollOnset(world.health[idx], risk, world.config.seed, person, world.clock.tick);
    if (onset != .none and !world.health[idx].has(onset)) {
        world.health[idx].add(onset);
        world.pressures[idx].set(.health_event);
        record(world, person, idx, .diagnosed, @intFromEnum(onset), store_mod.nobody);
        world.publish(.{ .kind = .need_critical, .person = person, .minute = world.clock.now, .detail = @intFromEnum(onset) });
    }

    // Care, which is an economic decision before it is a medical one.
    var condition_index: usize = 1;
    while (condition_index < health_mod.Condition.count) : (condition_index += 1) {
        const condition: health_mod.Condition = @enumFromInt(condition_index);
        if (!world.health[idx].has(condition)) continue;
        if (world.health[idx].isTreated(condition)) continue;

        const setting = care_mod.settingFor(condition);
        const bill = care_mod.bill(world.finance[idx].care, setting, world.people.region[idx], world.employment[idx].monthly_wage_cents);
        const liquid = world.book.liquid(idx);
        if (care_mod.wouldSeekCare(world.finance[idx].care, condition, bill, liquid, world.config.seed, person, world.clock.tick + condition_index)) {
            care_mod.applyBill(&world.finance[idx].care, bill);
            const paid = world.book.spend(idx, .checking, .healthcare, bill.patient_owes_cents);
            if (paid < bill.patient_owes_cents) {
                world.book.borrow(idx, .checking, .medical_debt, bill.patient_owes_cents - paid);
                _ = world.book.spend(idx, .checking, .healthcare, bill.patient_owes_cents - paid);
                world.pressures[idx].set(.debt_service_burden);
            }
            world.health[idx].beginTreatment(condition);
        } else {
            world.finance[idx].care.avoided_visits +|= 1;
        }
    }

    // Recovery.
    world.health[idx].acute_days +|= 30;
    condition_index = 1;
    while (condition_index < health_mod.Condition.count) : (condition_index += 1) {
        const condition: health_mod.Condition = @enumFromInt(condition_index);
        if (!world.health[idx].has(condition)) continue;
        const rest = needs_mod.get(world.people.needVec(idx), .energy);
        const support = fixed.unit(fixed.one - world.edges.isolation(&world.people, person, world.today()));
        if (health_mod.rollRecovery(world.health[idx], condition, world.health[idx].isTreated(condition), rest, support, world.config.seed, person, world.clock.tick + condition_index)) {
            world.health[idx].resolve(condition);
            record(world, person, idx, .recovered, @intFromEnum(condition), store_mod.nobody);
        }
    }
    if (world.health[idx].activeCount() == 0) world.pressures[idx].clear(.health_event);
}

fn hardshipMonth(world: *World, person: Id, idx: u32) void {
    const progress = &world.progress[idx];
    const pressures = world.pressures[idx];

    if (progress.hardship == .none) {
        if (progress.cooldown_months > 0) progress.cooldown_months -= 1;
        progress.months_since_last +|= 1;

        var exposed: [hardship_mod.Hardship.count]hardship_mod.Hardship = undefined;
        const n = hardship_mod.exposedTo(pressures, &exposed);
        for (exposed[0..n]) |candidate| {
            if (!progress.mayEnter(candidate)) continue;
            progress.* = .{
                .hardship = candidate,
                .months_in = 0,
                .exits_taken = progress.exits_taken,
                .last_left = progress.last_left,
                .months_since_last = progress.months_since_last,
            };
            // Two of these are public events in themselves: a filing is a
            // court record and an eviction is one the neighbours watch.
            switch (candidate) {
                .bankruptcy => {
                    reputation_mod.witnessed(&world.standing[idx], .family, .a_bankruptcy, 4);
                    reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .a_bankruptcy, 3);
                },
                .housing_instability, .unsheltered, .living_in_a_vehicle => {
                    reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .an_eviction, 5);
                },
                else => {},
            }
            record(world, person, idx, .hardship_entered, @intFromEnum(candidate), store_mod.nobody);
            break;
        }
        return;
    }

    progress.months_in +|= 1;

    // Pick an exit to work, preferring one that needs neither money nor a
    // person when there is neither.
    if (progress.working == null) {
        var exits: [hardship_mod.max_exits]hardship_mod.Exit = undefined;
        const n = hardship_mod.exitsFor(progress.hardship, &exits);
        const liquid = world.book.liquid(idx);
        const has_a_person = world.edges.degreeOf(&world.people, person) > 0;
        const here = region_mod.byId(world.people.region[idx]);
        const institution_here = here.care_index > fixed.fromBps(2000) or here.kind != .rural;
        var chosen: ?hardship_mod.Exit = null;
        for (exits[0..n]) |exit| {
            const requirement = hardship_mod.requirementFor(exit);
            if (requirement.money_cents > liquid) continue;
            if (requirement.needs_a_person and !has_a_person) continue;
            // Working an exit that needs an office this region does not have
            // is a year spent on nothing. The row always carries one that
            // asks for neither, so this never leaves somebody with nothing.
            if (requirement.needs_an_institution and !institution_here) continue;
            chosen = exit;
            break;
        }
        progress.working = chosen orelse exits[0];
        progress.months_toward_exit = 0;
    }

    progress.months_toward_exit +|= 1;

    const region = region_mod.byId(world.people.region[idx]);
    // An institution is reachable where the region has one, which is where
    // rural and urban differ most for the people who need them most.
    const institution_reachable = region.care_index > fixed.fromBps(2000) or region.kind != .rural;
    const has_a_person = world.edges.degreeOf(&world.people, person) > 0;

    if (hardship_mod.exitLands(progress.*, world.book.liquid(idx), has_a_person, institution_reachable, world.config.seed, person, world.clock.tick)) {
        record(world, person, idx, .hardship_left, @intFromEnum(progress.hardship), store_mod.nobody);
        const taken = progress.exits_taken + 1;

        // Leaving a hardship clears what put somebody in it. Without this the
        // same pressures put them straight back the following month, which
        // reads as a life entering and leaving a crisis every eight weeks.
        if (hardship_mod.definitionOf(progress.hardship)) |definition| {
            for (definition.pressures[0..definition.pressure_count]) |pressure| {
                world.pressures[idx].clear(pressure);
            }
        }

        progress.* = .{
            .exits_taken = taken,
            .cooldown_months = hardship_mod.cooldown_months,
            .last_left = progress.hardship,
            .months_since_last = 0,
        };
        world.publish(.{ .kind = .recovered_cadence, .person = person, .minute = world.clock.now, .detail = taken });
        return;
    }

    // Compounding, on a clock the player can see.
    if (progress.compounding()) {
        const definition = hardship_mod.definitionOf(progress.hardship).?;
        if (definition.compounds_into != .none) {
            record(world, person, idx, .hardship_entered, @intFromEnum(definition.compounds_into), store_mod.nobody);
            progress.* = .{ .hardship = definition.compounds_into, .exits_taken = progress.exits_taken };
        }
    }
}

/// Circumstances as the immigration routes need them, read off the world
/// rather than passed in, so no caller can describe somebody wrongly.
pub fn circumstancesOf(world: *const World, person: Id, idx: u32) immigration_mod.Circumstances {
    const papers = world.papers[idx];
    const years_here: u16 = @intCast(@min(@divTrunc(papers.months_present, 12), 120));

    var citizen_spouse = false;
    var resident_spouse = false;
    const spouse = world.people.spouse[idx];
    if (world.people.resolve(spouse)) |si| {
        const spouse_status = world.papers[si].status;
        citizen_spouse = spouse_status == .citizen_by_birth or spouse_status == .citizen_naturalised;
        resident_spouse = spouse_status == .permanent_resident;
    }

    // A citizen child is the single fact that changes most about a case, and
    // every child born here is one.
    var citizen_child = false;
    var children = world.people.children(person);
    while (children.next()) |child| {
        if (world.people.resolve(child)) |cidx| {
            const child_status = world.papers[cidx].status;
            if (child_status == .citizen_by_birth or child_status == .citizen_naturalised) {
                citizen_child = true;
                break;
            }
        }
    }

    const record_here = world.record[idx];
    return .{
        .years_present = years_here,
        .has_citizen_child = citizen_child,
        .has_citizen_spouse = citizen_spouse,
        .has_resident_spouse = resident_spouse,
        .arrived_as_a_child = papers.arrives_at_age_years < 16 and papers.status != .citizen_by_birth,
        .has_conviction = record_here.convictions > 0,
        .has_serious_conviction = record_here.worst_grade == .felony,
        .fears_return = papers.after == .struggling_there or papers.origin == .decades_long_backlog,
        .was_a_victim_and_helped = false,
        .court_found_abandonment = world.placement[idx].placements > 0,
        .employer_will_sponsor = world.employment[idx].employed() and
            world.employment[idx].monthly_wage_cents > 450_000,
        .liquid_cents = world.book.liquid(idx),
        // A lawyer costs what a lawyer costs, and this is the term that
        // decides most of these cases.
        .represented = world.book.liquid(idx) > 600_000,
    };
}

/// Standing: expiry, renewal, the queue, a case, and the two ways out of all
/// of it. Runs for everybody; for a citizen by birth it is one comparison.
pub fn immigrationMonth(world: *World, person: Id, idx: u32, years: u32) void {
    const papers = &world.papers[idx];
    if (papers.status == .citizen_by_birth) return;

    papers.months_present +|= 1;
    if (papers.sponsor != .none and !papers.status.permanent()) papers.months_in_queue +|= 1;

    const h = rng.derive(world.config.seed, person, world.clock.tick, .household_event);

    // A case in progress is the only thing that matters while it runs.
    if (papers.proceedings != .none and !papers.proceedings.finished()) {
        advanceProceedings(world, person, idx);
        return;
    }

    // The queue coming good, which for a short queue is a few years and for
    // the longest is never.
    if (papers.sponsor != .none and !papers.status.permanent() and
        immigration_mod.queueMonthsRemaining(papers.*) == 0)
    {
        const cost = papers.sponsor.costCents();
        if (world.book.liquid(idx) >= cost) {
            _ = world.book.spend(idx, .checking, .fees, cost);
            papers.fees_paid_cents +|= cost;
            papers.status = .permanent_resident;
            papers.expires_minute = 0;
            papers.renewal_refused = false;
            papers.working_without_permission = false;
            papers.months_present = @min(papers.months_present, 1);
            record(world, person, idx, .status_granted, @intFromEnum(immigration_mod.Status.permanent_resident), store_mod.nobody);
            world.pressures[idx].clear(.no_legal_status);
            return;
        }
    }

    // Naturalising, which is years, a fee, a test and a decision to take it.
    if (papers.status.countsTowardNaturalisation()) {
        const circumstances = circumstancesOf(world, person, idx);
        const eligibility = immigration_mod.naturalisationEligible(papers.*, circumstances);
        // Whether they ever apply at all. About half of the people entitled to
        // naturalise never do: the fee, the paperwork, a country they still
        // mean to go back to. Drawn once per person rather than rolled every
        // month, so a long enough life does not make it certain.
        const ever_applies = rng.chance(
            rng.derive(world.config.seed, person, 7, .milestone),
            fixed.fromBps(5400),
        );
        if (ever_applies and eligibility.eligible and rng.chance(rng.stream(h, 1), fixed.fromBps(260))) {
            _ = world.book.spend(idx, .checking, .fees, eligibility.cost_cents);
            papers.fees_paid_cents +|= eligibility.cost_cents;
            const study: u16 = if (world.education[idx].holdings.credential == .none) 1 else 4;
            if (immigration_mod.passesTheTest(
                study,
                world.people.aptitudesOf(idx)[@intFromEnum(traits_mod.Aptitude.verbal)],
                world.config.seed,
                person,
                world.clock.tick,
            )) {
                papers.status = .citizen_naturalised;
                papers.expires_minute = 0;
                record(world, person, idx, .naturalised, 0, store_mod.nobody);
                reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .achievement, 3);
            }
        }
        return;
    }
    if (papers.status.permanent()) return;

    // Losing the job a visa depended on. Sixty days, and the engine counts
    // them in months because that is the cadence this runs at.
    if (papers.status.tiedToOneEmployer() and !world.employment[idx].employed()) {
        if (world.employment[idx].months_searching >= 2) {
            loseStatus(world, person, idx, .lost_the_job);
            return;
        }
    }

    // A course that ended, which ends the status that paid for being on it.
    if (papers.status == .student_visa and !world.education[idx].enrolment.active and years >= 18) {
        loseStatus(world, person, idx, .left_the_programme);
        return;
    }

    // A protection that is withdrawn for everybody holding it, by a decision
    // nobody in the simulation makes and everybody in it lives with.
    if (papers.status == .temporary_protected or papers.status == .deferred_as_a_child) {
        if (rng.chance(rng.stream(h, 2), fixed.fromBps(18))) {
            loseStatus(world, person, idx, .programme_withdrawn);
            return;
        }
    }

    // A claim that has waited years and is finally decided, one way or the
    // other.
    if (papers.status == .asylum_pending and papers.months_present > 36) {
        if (rng.chance(rng.stream(h, 3), fixed.fromBps(150))) {
            if (rng.chance(rng.stream(h, 4), fixed.fromBps(3400))) {
                papers.status = .protected;
                papers.expires_minute = world.clock.now + 12 * 30 * calendar.minutes_per_day;
                record(world, person, idx, .status_granted, @intFromEnum(immigration_mod.Status.protected), store_mod.nobody);
            } else {
                loseStatus(world, person, idx, .claim_denied);
            }
            return;
        }
    }

    // A felony ends most statuses outright.
    if (world.record[idx].worst_grade == .felony and papers.precarious()) {
        if (rng.chance(rng.stream(h, 5), fixed.fromBps(600))) {
            loseStatus(world, person, idx, .conviction);
            return;
        }
    }

    // Expiry, and the renewal that has to be filed and paid for before it.
    if (papers.expires_minute != 0 and world.clock.now + 60 * 24 * 60 >= papers.expires_minute) {
        const cost = papers.status.renewalCostCents();
        if (world.book.liquid(idx) < cost) {
            // The fee is why some people lose a status they were entitled to
            // keep. It is not a metaphor; it is the fee.
            loseStatus(world, person, idx, .failed_to_file);
            return;
        }
        _ = world.book.spend(idx, .checking, .fees, cost);
        papers.fees_paid_cents +|= cost;
        // Refusals happen, and the first anybody hears of one is the letter.
        if (rng.chance(rng.stream(h, 6), fixed.fromBps(900))) {
            papers.renewal_refused = true;
            loseStatus(world, person, idx, .renewal_refused);
            return;
        }
        papers.renewals +|= 1;
        papers.expires_minute = world.clock.now +
            @as(u64, papers.status.durationMonths()) * 30 * calendar.minutes_per_day;
        record(world, person, idx, .status_granted, @intFromEnum(papers.status), store_mod.nobody);
        return;
    }

    // Somebody with nothing, who has been here long enough and has a route, is
    // found by one. Marrying a citizen, a child who turned twenty one, an
    // employer who filed: the ways out are real and they are slow.
    if (papers.status.worksWithoutPermission()) {
        world.pressures[idx].set(.no_legal_status);
        const circumstances = circumstancesOf(world, person, idx);

        // The deferred route, for somebody brought here as a child and never
        // asked.
        if (circumstances.arrived_as_a_child and years >= 15 and years < 40 and
            papers.status != .out_of_status and
            rng.chance(rng.stream(h, 7), fixed.fromBps(90)))
        {
            papers.status = .deferred_as_a_child;
            papers.expires_minute = world.clock.now +
                @as(u64, immigration_mod.Status.deferred_as_a_child.durationMonths()) * 30 * calendar.minutes_per_day;
            papers.working_without_permission = false;
            world.pressures[idx].clear(.no_legal_status);
            record(world, person, idx, .status_granted, @intFromEnum(immigration_mod.Status.deferred_as_a_child), store_mod.nobody);
            return;
        }

        if (circumstances.has_citizen_spouse and papers.status != .entered_without_inspection and
            rng.chance(rng.stream(h, 8), fixed.fromBps(70)))
        {
            papers.sponsor = .spouse_citizen;
            papers.status = .conditional_resident;
            papers.expires_minute = world.clock.now + 24 * 30 * calendar.minutes_per_day;
            papers.working_without_permission = false;
            world.pressures[idx].clear(.no_legal_status);
            record(world, person, idx, .status_granted, @intFromEnum(immigration_mod.Status.conditional_resident), store_mod.nobody);
            return;
        }

        // And the way this ends for some people: being found, and a notice.
        const exposure = if (world.employment[idx].employed()) fixed.fromBps(30) else fixed.fromBps(18);
        const stopped = if (world.record[idx].convictions > 0) fixed.fromBps(140) else exposure;
        if (rng.chance(rng.stream(h, 9), stopped)) {
            papers.proceedings = .notice_to_appear;
            papers.months_in_proceedings = 0;
            record(world, person, idx, .status_hearing, @intFromEnum(immigration_mod.Proceedings.notice_to_appear), store_mod.nobody);
        }
    }
}

/// Losing a status, which is almost never a thing the person did.
fn loseStatus(world: *World, person: Id, idx: u32, reason: immigration_mod.LossReason) void {
    const papers = &world.papers[idx];
    const was = papers.status;
    papers.status = immigration_mod.afterLosing(was, reason);
    papers.expires_minute = 0;
    papers.working_without_permission = papers.status.worksWithoutPermission();
    record(world, person, idx, .status_lost, @intFromEnum(reason), store_mod.nobody);

    if (papers.status.worksWithoutPermission()) {
        world.pressures[idx].set(.no_legal_status);
        world.pressures[idx].set(.sustained_stress);
        // The job goes with the status for anybody who was working lawfully,
        // which is how one letter becomes no rent.
        if (world.employment[idx].employed() and was.mayWork()) {
            separate(world, person, idx, .position_eliminated);
        }
    }
}

/// A case, stage by stage, with every relief that applies argued before
/// anything else happens. Years, not months, and the family lives inside them.
fn advanceProceedings(world: *World, person: Id, idx: u32) void {
    const papers = &world.papers[idx];
    papers.months_in_proceedings +|= 1;
    if (papers.months_in_proceedings < papers.proceedings.months()) return;
    papers.months_in_proceedings = 0;

    const circumstances = circumstancesOf(world, person, idx);
    const h = rng.derive(world.config.seed, person, world.clock.tick, .legal_process);

    // Relief is argued at the hearing, once, in the order the law puts it.
    // Arguing it again at every stage is how a case nobody could win becomes
    // a case nobody loses.
    if (papers.proceedings == .merits_hearing) {
        // Every relief that applies, argued in the order the law puts them.
        // The list is never empty while anything at all is available.
        var options: [immigration_mod.Relief.count]immigration_mod.Relief = undefined;
        const n = immigration_mod.reliefAvailable(papers.*, circumstances, &options);
        for (options[0..n]) |relief| {
            if (relief == .voluntary_departure) continue;
            const cost = relief.legalCostCents();
            if (circumstances.represented and world.book.liquid(idx) >= cost) {
                _ = world.book.spend(idx, .checking, .fees, cost);
                papers.fees_paid_cents +|= cost;
            }
            if (!immigration_mod.reliefSucceeds(relief, circumstances, world.config.seed, person, world.clock.tick)) continue;
            papers.relief_used = relief;
            papers.proceedings = .relief_granted;
            papers.status = switch (relief) {
                .protection_claim, .protection_from_torture, .victim_cooperation => .protected,
                .adjustment_through_family, .adjustment_through_work => .permanent_resident,
                .long_presence_and_hardship, .abandoned_as_a_child => .permanent_resident,
                else => papers.status,
            };
            papers.expires_minute = if (papers.status.permanent()) 0 else world.clock.now + 12 * 30 * calendar.minutes_per_day;
            papers.working_without_permission = false;
            world.pressures[idx].clear(.no_legal_status);
            record(world, person, idx, .status_granted, @intFromEnum(papers.status), store_mod.nobody);
            return;
        }
    }

    const next = papers.proceedings.next(rng.chance(rng.stream(h, 1), fixed.fromBps(3000)));
    papers.proceedings = next;
    record(world, person, idx, .status_hearing, @intFromEnum(next), store_mod.nobody);

    if (next == .detained) {
        // Detention is a job lost and a household short of a wage, whatever
        // the case eventually decides.
        if (world.employment[idx].employed()) separate(world, person, idx, .position_eliminated);
        world.pressures[idx].set(.sustained_stress);
    }

    if (next == .executed) {
        // Leaving on their own terms is available to most people and avoids
        // the longest bar, so most people who can take it do.
        const take_voluntary = !circumstances.has_serious_conviction and
            rng.chance(rng.stream(h, 2), fixed.fromBps(4500));
        depart(world, person, idx, if (take_voluntary) .departed_voluntarily else .removed);
    }
}

/// Leaving, either way. Not an ending: the life carries on somewhere else and
/// the engine keeps running it.
pub fn depart(world: *World, person: Id, idx: u32, how: immigration_mod.Status) void {
    const papers = &world.papers[idx];
    const circumstances = circumstancesOf(world, person, idx);
    const years_unlawful: u16 = if (papers.working_without_permission)
        @intCast(@min(@divTrunc(papers.months_present, 12), 40))
    else
        0;
    papers.relief_used = if (how == .departed_voluntarily) .voluntary_departure else papers.relief_used;
    papers.bar_years = immigration_mod.barYears(how, years_unlawful, papers.relief_used);
    papers.status = how;
    papers.proceedings = .executed;
    papers.departed = true;
    papers.working_without_permission = false;
    papers.after = immigration_mod.afterLeaving(papers.*, circumstances, world.config.seed, person, world.clock.tick);

    // The job, the house and the place in the room all end here.
    if (world.employment[idx].employed()) separate(world, person, idx, .resigned);
    world.setDistance(person, 200);
    record(world, person, idx, .left_the_country, @intFromEnum(papers.after), store_mod.nobody);
}

/// A month lived somewhere else, either before arriving or after leaving.
/// Growing up, ageing and family all happen; this country's payroll, schools
/// and assistance do not.
fn abroadMonth(world: *World, person: Id, idx: u32, years: u32) void {
    const papers = &world.papers[idx];

    // Somebody on their way here, who arrives at the age their arrival named.
    if (!papers.arrived) {
        if (years >= papers.arrives_at_age_years) arrive(world, person, idx, years);
    } else if (papers.bar_years > 0) {
        // A bar runs in years and nothing shortens it.
        if (@mod(calendar.monthIndex(world.clock.now), 12) == 0) papers.bar_years -= 1;
    } else if (papers.after == .returned_lawfully or papers.after == .returned_without_permission) {
        arrive(world, person, idx, years);
    } else {
        // The bar has run out. Coming back is a decision, and for a family
        // split in two it is most of a decision already made.
        const h = rng.derive(world.config.seed, person, world.clock.tick, .region_draw);
        if (papers.after == .family_still_divided and rng.chance(h, fixed.fromBps(250))) {
            papers.after = .returned_lawfully;
        }
    }

    // Health and mind run wherever somebody is.
    healthMonth(world, person, idx, years);
    const hard = papers.after == .struggling_there;
    const load: mind_mod.Load = .{
        .financial = fixed.fromBps(if (hard) 7500 else 3500),
        .isolation = fixed.fromBps(if (papers.after == .family_still_divided) 8000 else 4000),
        .physical = world.health[idx].chronic_load,
    };
    mind_mod.step(&world.mind[idx], load, world.people.traitVec(idx), .rest, world.config.seed, person, world.clock.tick);
    world.people.stress[idx] = world.mind[idx].stress;
    world.people.mood[idx] = world.mind[idx].mood;
}

/// Arriving. Whatever they were abroad comes with them and most of it is not
/// accepted here, which is the first thing this country tells them.
fn arrive(world: *World, person: Id, idx: u32, years: u32) void {
    const papers = &world.papers[idx];
    papers.departed = false;
    papers.arrived = true;
    papers.months_present = 0;
    papers.after = .still_here;
    world.setDistance(person, 0);

    // An adult arrives with a working life behind them and a qualification
    // this country has no table for. A surgeon drives nights, and the engine
    // says why rather than shrugging.
    if (years >= 22 and !papers.credential_unrecognised) {
        const h = rng.derive(world.config.seed, person, world.clock.tick, .development);
        const holdings = &world.education[idx].holdings;
        if (rng.chance(h, fixed.fromBps(5500))) {
            holdings.award(.bachelor);
            papers.credential_unrecognised = true;
        } else {
            holdings.award(.high_school);
        }
    }
    if (papers.status.worksWithoutPermission()) world.pressures[idx].set(.no_legal_status);
    record(world, person, idx, .status_granted, @intFromEnum(papers.status), store_mod.nobody);
}

/// Whether somebody comes into contact with the law, and what follows. Built
/// so that crime is a poor trade rather than a route to money: the expected
/// value is negative in the justice module and the consequences here are what
/// make it so.
pub fn justiceMonth(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 12) return;

    const case = &world.record[idx].case;

    // A case already running moves through its stages.
    if (case.stage != .none and case.stage != .completed and case.stage != .expunged) {
        advanceCase(world, person, idx);
        return;
    }

    // Whether anything happens at all. Pressure, impulsivity and a dependency,
    // never one of them alone, and far less of it with age.
    const recklessness = traits_mod.recklessness(world.people.traitVec(idx));
    const deprivation = fixed.unit(fixed.one - resourcesOf(world, idx));
    const age_factor: Fx = switch (years) {
        12...17 => fixed.fromBps(7000),
        18...24 => fixed.one,
        25...34 => fixed.fromBps(6000),
        35...49 => fixed.fromBps(3000),
        else => fixed.fromBps(1200),
    };
    const pull = fixed.unit(
        fixed.mul(recklessness, fixed.fromBps(3500)) +
            fixed.mul(world.mind[idx].dependency, fixed.fromBps(3500)) +
            fixed.mul(deprivation, fixed.fromBps(2000)) +
            fixed.mul(world.mind[idx].stress, fixed.fromBps(1500)),
    );
    const h = rng.derive(world.config.seed, person, world.clock.tick, .household_event);
    // Roughly a third of Americans have been arrested by thirty and under a
    // tenth carry a felony. Nine hundred basis points a month put three in
    // four lives through a conviction, which is not a country.
    if (!rng.chance(h, fixed.mul(fixed.mul(pull, age_factor), fixed.fromBps(130)))) return;

    // What, chosen from what this person is actually under.
    const pick = rng.below(rng.stream(h, 1), 100);
    const offence: justice_mod.Offence = if (world.mind[idx].dependency > fixed.fromBps(5000))
        (if (pick < 60) .possession else if (pick < 80) .petty_theft else .driving_impaired)
    else if (deprivation > fixed.fromBps(7000))
        (if (pick < 45) .shoplifting else if (pick < 70) .petty_theft else if (pick < 85) .trespass else .theft)
    else if (pick < 40)
        .traffic
    else if (pick < 60)
        .disorderly
    else if (pick < 75)
        .driving_impaired
    else if (pick < 90)
        .petty_theft
    else
        .assault;

    // And whether they are caught, which is the whole of why it does not pay.
    if (!rng.chance(rng.stream(h, 2), offence.clearanceRate())) {
        // Not caught. Whatever it was worth is what it was worth.
        const take = offence.takeCents();
        if (take > 0) world.book.earn(idx, .cash, .gifts, take);
        return;
    }

    case.* = .{
        .offence = offence,
        .stage = .arrested,
        .representation = if (world.book.liquid(idx) > 750_000) .retained_counsel else .public_defender,
        .bail_cents = justice_mod.bailFor(offence, world.record[idx].convictions),
        .prior_convictions = world.record[idx].convictions,
    };
    record(world, person, idx, .legal_event, @intFromEnum(offence), store_mod.nobody);
    reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .an_arrest, 3);
}

fn advanceCase(world: *World, person: Id, idx: u32) void {
    const case = &world.record[idx].case;
    const h = rng.derive(world.config.seed, person, world.clock.tick, .household_event);

    switch (case.stage) {
        .arrested => {
            // Bail, which decides whether somebody waits at home or in a cell
            // and has nothing to do with guilt. Money out, booked as what it
            // is: a cost of the process rather than a debt.
            const posted = world.book.spend(idx, .checking, .debt_service, case.bail_cents);
            case.bail_posted = posted >= case.bail_cents and case.bail_cents > 0;
            case.stage = .charged;
        },
        .charged => {
            // Diversion. Most first contacts for a minor offence end here:
            // a programme, a dismissal, and no conviction. Without it every
            // arrest in the simulation became a record.
            const minor = switch (case.offence.grade()) {
                .infraction, .misdemeanour => true,
                else => false,
            };
            if (minor and world.record[idx].convictions == 0 and rng.chance(h, fixed.fromBps(6000))) {
                case.stage = .dismissed;
                record(world, person, idx, .legal_event, @intFromEnum(case.offence), store_mod.nobody);
                return;
            }
            case.stage = .awaiting_trial;
        },
        .awaiting_trial => {
            if (!case.bail_posted and case.bail_cents > 0) {
                case.days_held +|= 30;
                // Held while waiting costs the job, whatever the verdict.
                if (world.employment[idx].employed() and case.days_held > 30) {
                    separate(world, person, idx, .dismissed_for_attendance);
                }
            }
            case.stage = .plea_offered;
        },
        .plea_offered => {
            const evidence = fixed.unit(fixed.fromBps(4000) + @divTrunc(rng.unitOf(h), 2));
            const plea = justice_mod.pleaOffer(case.*, evidence, world.config.seed, person, world.clock.tick);
            // Most cases end here, and somebody being held takes whatever is
            // offered, which is the part the engine models rather than hides.
            const pressed = !case.bail_posted and case.bail_cents > 0;
            if (plea.offered and (pressed or rng.chance(rng.stream(h, 1), fixed.fromBps(8500)))) {
                case.sentence_months = plea.months;
                case.fine_cents = plea.fine_cents;
                case.stage = .sentenced;
            } else {
                case.stage = if (justice_mod.tryCase(case.*, evidence, world.config.seed, person, world.clock.tick) == .convicted)
                    .convicted
                else
                    .acquitted;
            }
        },
        .convicted => {
            case.sentence_months = case.offence.grade().typicalMonths();
            case.fine_cents = case.offence.grade().fineCents();
            case.stage = .sentenced;
        },
        .acquitted, .dismissed => {
            case.stage = .completed;
        },
        .sentenced => {
            world.record[idx].convictions +|= 1;
            if (@intFromEnum(case.offence.grade()) > @intFromEnum(world.record[idx].worst_grade)) {
                world.record[idx].worst_grade = case.offence.grade();
            }
            // A fine paid is money out; a fine that cannot be paid is a debt
            // that grows, which is how a traffic offence becomes a licence
            // suspension and then a reason somebody cannot get to work.
            const paid_fine = world.book.spend(idx, .checking, .debt_service, case.fine_cents);
            if (paid_fine < case.fine_cents) {
                world.book.accrue(idx, .fines, case.fine_cents - paid_fine);
                world.pressures[idx].set(.debt_service_burden);
            }
            reputation_mod.witnessed(&world.standing[idx], .neighbourhood, .a_conviction, 5);
            record(world, person, idx, .legal_event, @intFromEnum(case.offence), store_mod.nobody);

            if (case.sentence_months > 0) {
                case.stage = .incarcerated;
                world.pressures[idx].set(.legal_event);
                world.pressures[idx].set(.record_in_the_way);
                if (world.employment[idx].employed()) separate(world, person, idx, .dismissed_for_cause);
                record(world, person, idx, .hardship_entered, @intFromEnum(hardship_mod.Hardship.incarceration), store_mod.nobody);
            } else {
                case.stage = .on_probation;
            }
        },
        .incarcerated => {
            case.months_served +|= 1;
            // Inside: classes, a trade, treatment. What somebody does there is
            // what a parole hearing reads and what they leave with.
            const programmes: u8 = @intCast(@min(case.months_served / 12, 4));
            if (case.months_served >= case.sentence_months) {
                case.stage = .completed;
                releaseFrom(world, person, idx, programmes);
            } else if (justice_mod.paroleGranted(case.*, programmes, fixed.fromBps(7000), world.config.seed, person, world.clock.tick)) {
                case.stage = .on_parole;
                releaseFrom(world, person, idx, programmes);
            }
        },
        .on_parole, .on_probation => {
            case.months_served +|= 1;
            if (case.months_served >= case.sentence_months + 12) {
                case.stage = .completed;
                world.pressures[idx].clear(.legal_event);
                record(world, person, idx, .hardship_left, @intFromEnum(hardship_mod.Hardship.incarceration), store_mod.nobody);
            }
        },
        .completed => {
            // A record can be sealed, which is the route back almost nobody
            // knows they have.
            if (justice_mod.expungementEligible(
                world.record[idx].worst_grade,
                world.record[idx].years_since_completion,
                0,
            ) and !world.record[idx].sealed) {
                if (rng.chance(h, fixed.fromBps(220))) {
                    world.record[idx].sealed = true;
                    case.stage = .expunged;
                    world.pressures[idx].clear(.record_in_the_way);
                    record(world, person, idx, .legal_event, 0, store_mod.nobody);
                }
            }
        },
        else => {},
    }
}

fn releaseFrom(world: *World, person: Id, idx: u32, programmes: u8) void {
    // What they leave with. A trade learned inside is a real thing and is one
    // of the routes the reentry list names.
    if (programmes >= 2 and !world.education[idx].holdings.hasCredential(.certificate)) {
        world.education[idx].holdings.award(.certificate);
        record(world, person, idx, .graduated, @intFromEnum(credential_mod.Credential.certificate), store_mod.nobody);
    }
    if (programmes >= 1 and !world.education[idx].holdings.credential.satisfies(.high_school)) {
        world.education[idx].holdings.award(.ged);
        record(world, person, idx, .graduated, @intFromEnum(credential_mod.Credential.ged), store_mod.nobody);
    }
    // And what waits outside: no address, no job, and a record. Somebody who
    // somehow still holds a job is not also looking for one.
    if (!world.employment[idx].employed()) world.employment[idx].searching = true;
    world.pressures[idx].set(.record_in_the_way);
    world.pressures[idx].set(.no_savings_buffer);
    record(world, person, idx, .housing_change, 0, store_mod.nobody);
}

/// Retirement. Somebody stops, claims what they are owed, and lives on it.
/// Without this a ninety year old is still being hired and laid off, which is
/// what the record showed the first time a whole life was read.
pub fn retirementMonth(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 62) return;
    if (world.employment[idx].separation == .retired) return;

    const h = rng.derive(world.config.seed, person, world.clock.tick, .development);
    // Whether they can afford to. Claiming early is permanently smaller, which
    // the benefit module already prices, and somebody with nothing works on.
    const savings = world.book.liquid(idx);
    const health_forces_it = world.health[idx].capacityPenalty() > fixed.fromBps(5500);
    const comfortable = savings > 2_000_000;
    const full_age = years >= 67;

    const pull = fixed.unit(
        (if (full_age) fixed.fromBps(6000) else fixed.fromBps(1500)) +
            (if (comfortable) fixed.fromBps(2500) else 0) +
            (if (health_forces_it) fixed.fromBps(4000) else 0) +
            (if (years >= 75) fixed.fromBps(4000) else 0),
    );
    if (!rng.chance(h, fixed.mul(pull, fixed.fromBps(900)))) return;

    if (world.employment[idx].employed()) separate(world, person, idx, .retired);
    world.employment[idx].separation = .retired;
    world.employment[idx].searching = false;
    record(world, person, idx, .left_job, @intFromEnum(shift_mod.Separation.retired), store_mod.nobody);
    reputation_mod.witnessed(&world.standing[idx], .workplace, .years_of_quiet, 5);
}

/// Marriage: forming it, ending it, and paying for it afterwards. Called every
/// month for every adult.
pub fn marriageMonth(world: *World, person: Id, idx: u32) void {
    const record_of = &world.marriage[idx];
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 18) return;

    // Who they are with, from the relationship graph rather than from nowhere.
    const partner = world.people.spouse[idx];

    switch (record_of.status) {
        .single, .divorced, .widowed => {
            // Meeting somebody. Where it happens is carried for the life of
            // the edge, because it is the thing people tell each other.
            if (partner != store_mod.nobody) return;
            const pool = reputation_mod.datingPool(world.standing[idx]);
            const h = rng.derive(world.config.seed, person, world.clock.tick, .relation_meet);
            if (!rng.chance(h, fixed.mul(pool, fixed.fromBps(90)))) return;

            // Somebody they already know, or somebody from wherever they
            // currently spend their days, which for somebody in a programme or
            // a shelter is that programme or that shelter.
            const meeting: relation.Meeting = if (world.progress[idx].hardship == .dependency)
                .a_treatment_programme
            else if (world.progress[idx].hardship == .unsheltered or world.progress[idx].hardship == .living_in_a_vehicle)
                .a_shelter
            else if (world.record[idx].case.stage == .incarcerated)
                .inside
            else if (world.employment[idx].employed())
                .work
            else if (world.education[idx].enrolment.active)
                .school
            else
                .an_app;

            // Who they meet. A host can introduce somebody, and when none
            // does the engine pairs people itself, because an NPC who never
            // meets anybody is not living their own life and a headless
            // lifetime would never form a couple at all.
            const candidate = findSomebody(world, person, idx, seekingFor(meeting), years);
            if (candidate == store_mod.nobody) return;

            world.edges.touchBothFrom(&world.people, person, candidate, .partner, .{
                .closeness = fixed.fromBps(3000),
                .affection = fixed.fromBps(3000),
                .attraction = fixed.fromBps(5000),
                .trust = fixed.fromBps(1500),
            }, meeting, world.clock.now) catch return;

            world.people.spouse[idx] = candidate;
            if (world.people.resolve(candidate)) |other| {
                world.people.spouse[other] = person;
                world.marriage[other].status = .cohabiting;
                world.marriage[other].spouse = person;
            }
            record_of.status = .cohabiting;
            record_of.spouse = candidate;
            record(world, person, idx, .relationship_start, @intFromEnum(meeting), candidate);
            world.publish(.{
                .kind = .relationship_changed,
                .person = person,
                .other = candidate,
                .minute = world.clock.now,
                .detail = @intFromEnum(meeting),
            });
        },
        .cohabiting, .engaged => {
            if (partner == store_mod.nobody) {
                record_of.status = .single;
                return;
            }
            // Two people who live together see each other every day, which is
            // what keeps a closeness up. Without this the edge decays to
            // nothing between months and nobody ever marries anybody.
            world.edges.touchBoth(&world.people, person, partner, .partner, .{
                .closeness = fixed.fromBps(900),
                .affection = fixed.fromBps(300),
                .trust = fixed.fromBps(250),
            }, world.clock.now) catch {};
            const edge = world.edges.get(&world.people, person, partner, world.today());
            const closeness = if (edge) |e| e.closeness else 0;
            const h = rng.derive(world.config.seed, person, world.clock.tick, .relation_response);
            if (rng.chance(h, fixed.mul(closeness, fixed.fromBps(150)))) {
                record_of.status = if (record_of.ended_minute > 0) .remarried else .married;
                record_of.spouse = partner;
                record_of.began_minute = world.clock.now;
                record_of.stage = .none;
                record_of.grounds = .irreconcilable;
                world.finance[idx].filing_status = 1;
                record(world, person, idx, .married, 0, partner);
                reputation_mod.witnessed(&world.standing[idx], .family, .reliability_shown, 6);
            }
        },
        .married, .remarried => {
            if (partner == store_mod.nobody) {
                record_of.status = .widowed;
                record_of.ended_minute = world.clock.now;
                record(world, person, idx, .relationship_end, 0, store_mod.nobody);
                return;
            }
            world.edges.touchBoth(&world.people, person, partner, .spouse, .{
                .closeness = fixed.fromBps(700),
                .affection = fixed.fromBps(200),
            }, world.clock.now) catch {};
            const edge = world.edges.get(&world.people, person, partner, world.today());
            const tension = if (edge) |e| e.tension else 0;
            const trust = if (edge) |e| e.trust else fixed.half;

            // What actually ends marriages, in the order the research puts
            // them: money, a dependency, and the distance that grows out of
            // both.
            const money_pressure = if (world.households.get(world.people.household[idx])) |house| house.housingBurden() else fixed.half;
            const strain = fixed.unit(
                fixed.mul(tension, fixed.fromBps(4500)) +
                    fixed.mul(money_pressure, fixed.fromBps(2500)) +
                    fixed.mul(world.mind[idx].dependency, fixed.fromBps(2500)) +
                    fixed.mul(fixed.one - trust, fixed.fromBps(2000)),
            );
            const h = rng.derive(world.config.seed, person, world.clock.tick, .relation_response);
            // Four in ten marriages end. A hundred and ten basis points a month
            // against a typical strain produced two divorces in a hundred and
            // twenty marriages, which is not a country anybody lives in.
            if (rng.chance(h, fixed.mul(strain, fixed.fromBps(2600)))) {
                record_of.status = .separated;
                record_of.stage = .separated;
                record_of.months_at_stage = 0;
                record_of.grounds = if (world.mind[idx].dependency > fixed.fromBps(6000))
                    .addiction
                else if (money_pressure > fixed.fromBps(5000))
                    .money
                else
                    .growing_apart;
                record_of.contested = tension > fixed.fromBps(6000);
                record(world, person, idx, .separated, @intFromEnum(record_of.grounds), partner);
            }
        },
        .separated, .divorcing => {
            if (record_of.status == .separated) record_of.status = .divorcing;
            const edge = world.edges.get(&world.people, person, record_of.spouse, world.today());
            const closeness = if (edge) |e| e.closeness else 0;
            if (marriage_mod.reconciles(record_of.*, closeness, world.config.seed, person, world.clock.tick)) {
                record_of.status = .married;
                record_of.stage = .none;
                record(world, person, idx, .relationship_start, 0, record_of.spouse);
                return;
            }

            if (marriage_mod.advanceStage(record_of)) {
                finaliseDivorce(world, person, idx);
            }
        },
    }

    // What outlives it, paid every month whether or not it is affordable.
    if (record_of.child_support_cents > 0 or record_of.spousal_support_cents > 0) {
        const owed = record_of.child_support_cents + record_of.spousal_support_cents;
        const paid = world.book.spend(idx, .checking, .debt_service, owed);
        if (paid < owed) {
            record_of.arrears_cents += owed - paid;
            world.pressures[idx].set(.debt_service_burden);
            if (record_of.arrears_cents > owed * 3 and !record_of.enforced) {
                record_of.enforced = true;
                // Enforcement is the point the arrears stop being private: an
                // order is made and the family on the other side knows.
                reputation_mod.witnessed(&world.standing[idx], .family, .a_broken_promise, 5);
            }
        } else if (record_of.arrears_cents > 0) {
            // Paying on time chips at what is behind.
            const toward = world.book.spend(idx, .checking, .debt_service, @divTrunc(record_of.arrears_cents, 24));
            record_of.arrears_cents -= toward;
        }
        if (record_of.spousal_support_months_left > 0) {
            record_of.spousal_support_months_left -= 1;
            if (record_of.spousal_support_months_left == 0) record_of.spousal_support_cents = 0;
        }

        // An order that no longer matches what somebody earns can be changed,
        // which is the route out of arrears almost nobody knows about.
        if (marriage_mod.modificationWarranted(
            record_of.child_support_cents,
            world.employment[idx].monthly_wage_cents,
            childrenOf(world, idx),
            record_of.custody,
            world.people.region[idx],
        )) {
            record_of.child_support_cents = marriage_mod.childSupport(
                childrenOf(world, idx),
                world.employment[idx].monthly_wage_cents,
                world.employment[idx].monthly_wage_cents,
                record_of.custody,
                world.people.region[idx],
            );
            record(world, person, idx, .legal_event, 0, record_of.spouse);
        }
    }
}

/// Who is plausibly in the same room. Where somebody spends their days decides
/// who they could meet at all, which is most of why people pair with people
/// from their own circumstances.
fn seekingFor(meeting: relation.Meeting) relation.Meeting {
    return meeting;
}

/// Draws somebody out of the region's population. Until this moment they were
/// a statistic; from here they are a person with a history, and the same seed
/// draws the same person every time.
///
/// This is what lets a life meet anybody at all. A world holding only one
/// family has nobody in it to meet, and without the draw a headless lifetime
/// never forms a couple, never has grandchildren, and the generational story
/// the whole engine is for never starts.
pub fn drawStranger(world: *World, region_id: u16, around_age_years: u32, seed_offset: u64) Id {
    const h = rng.derive(world.config.seed, seed_offset, world.clock.tick, .region_draw);

    // An age near the person they are being drawn for, which is who somebody
    // actually meets.
    const spread: i64 = @intCast(rng.below(h, 9));
    const years: i64 = @max(@as(i64, @intCast(around_age_years)) + spread - 4, 18);
    const born = world.clock.now -| @as(u64, @intCast(years)) * 365 * calendar.minutes_per_day;

    const stranger = world.people.spawn(born) catch return store_mod.nobody;
    const idx = world.people.resolve(stranger).?;
    world.people.region[idx] = region_id;
    world.people.stage[idx] = aging.stageForAge(@intCast(years));
    world.people.distance[idx] = 2;

    genetics.resolve(&world.people, stranger, .{}, .{
        .region_index = region_mod.byId(region_id).school_index,
    }, world.config.seed, world.clock.tick +% seed_offset);
    world.people.given_name[idx] = names.drawGiven(
        calendar.dateOfMinute(born).year,
        world.people.sex[idx],
        world.config.seed,
        stranger,
        world.clock.tick,
    );
    world.people.family_name[idx] = names.drawFamily(world.config.seed, stranger, world.clock.tick);

    // A history generated backwards from their age, so somebody met at thirty
    // has thirty years behind them rather than nothing.
    const schooling = rng.below(rng.stream(h, 1), 100);
    if (schooling < 12) {
        // Left school early, which is a real share of any population.
    } else if (schooling < 55) {
        world.education[idx].holdings.award(.high_school);
    } else if (schooling < 75) {
        world.education[idx].holdings.award(.high_school);
        world.education[idx].holdings.award(.associate);
    } else if (schooling < 92) {
        world.education[idx].holdings.award(.high_school);
        world.education[idx].holdings.award(.bachelor);
    } else {
        world.education[idx].holdings.award(.high_school);
        world.education[idx].holdings.award(.bachelor);
        world.education[idx].holdings.award(.master);
    }
    world.employment[idx].total_experience_months = @intCast(@max(@min((years - 18) * 12, 480), 0));

    // A household of their own, costed from the region the way anybody's is.
    const house = world.households.create(region_id, .renting) catch return stranger;
    world.households.join(&world.people, house, stranger, .head) catch {};
    if (world.households.get(house)) |home| {
        home.housing_cost_cents = @intCast(@max(housing.marketRentCents(region_id, 1), 0));
    }
    world.book.open(idx, @intCast(rng.below(rng.stream(h, 2), 400_000)));
    jobSearch(world, stranger, idx);
    record(world, stranger, idx, .born, region_id, store_mod.nobody);
    return stranger;
}

/// Finds somebody who is also looking. Starts from a seeded offset so a whole
/// region does not pair with whoever happens to sit at index zero, and refuses
/// everything the engine's own age and kinship rules refuse.
fn findSomebody(world: *World, person: Id, idx: u32, meeting: relation.Meeting, years: u32) Id {
    _ = meeting;
    const capacity = world.people.capacity;
    if (capacity == 0) return store_mod.nobody;
    const h = rng.derive(world.config.seed, person, world.clock.tick, .relation_meet);
    const start: u32 = @intCast(rng.below(h, capacity));

    var scanned: u32 = 0;
    while (scanned < capacity) : (scanned += 1) {
        const other_index = (start + scanned) % capacity;
        if (other_index == idx) continue;
        if (world.people.state[other_index] != .alive) continue;

        const other = world.people.idOf(other_index);
        if (world.people.spouse[other_index] != store_mod.nobody) continue;
        if (world.people.region[other_index] != world.people.region[idx]) continue;

        // The age rule and the kinship rule are the engine's, in one place,
        // failing closed.
        if (!world.edges.romancePermitted(&world.people, person, other, world.clock.now)) continue;

        // People pair within a band of their own age, widening as they get
        // older, which is what the data says and what keeps a seventy year old
        // from being matched with a twenty year old.
        const other_years = aging.ageYears(world.people.born_minute[other_index], world.clock.now);
        const band: u32 = 4 + years / 8;
        const gap = if (years > other_years) years - other_years else other_years - years;
        if (gap > band) continue;

        return other;
    }

    // Nobody in the world yet. They are out there: the region has a population
    // and this is where one of them becomes a person.
    return drawStranger(world, world.people.region[idx], years, person);
}

fn childrenOf(world: *const World, idx: u32) u8 {
    var count: u8 = 0;
    var it = world.people.children(world.people.idOf(idx));
    while (it.next()) |child| {
        if (world.people.resolve(child)) |child_idx| {
            if (aging.ageYears(world.people.born_minute[child_idx], world.clock.now) < 18) count +|= 1;
        }
    }
    return count;
}

fn finaliseDivorce(world: *World, person: Id, idx: u32) void {
    const record_of = &world.marriage[idx];
    const spouse = record_of.spouse;
    const spouse_idx = world.people.resolve(spouse);

    const years_married = record_of.yearsMarried(world.clock.now);
    const children = childrenOf(world, idx);
    const my_income = world.employment[idx].monthly_wage_cents;
    const their_income = if (spouse_idx) |other| world.employment[other].monthly_wage_cents else 0;

    // The cost of the process itself, which is why some marriages do not end.
    const assets = @max(world.book.netWorth(idx), 0);
    record_of.legal_cost_cents = marriage_mod.legalCostCents(record_of.contested, children, assets);
    const paid = world.book.spend(idx, .checking, .debt_service, record_of.legal_cost_cents);
    if (paid < record_of.legal_cost_cents) {
        world.book.borrow(idx, .checking, .personal_debt, record_of.legal_cost_cents - paid);
    }

    // Who gets what.
    const rule = marriage_mod.propertyRuleFor(world.people.region[idx]);
    const primary = my_income <= their_income;
    const division = marriage_mod.divide(rule, years_married, my_income, their_income, 0, primary);
    const savings = world.book.balance(idx, .savings);
    if (savings > 0) {
        const keep = @divTrunc(savings * division.share_bps, 10_000);
        world.book.post(idx, .checking, .savings, keep);
        _ = world.book.spend(idx, .savings, .discretionary, savings - keep);
    }

    // The children, and what follows from that.
    if (children > 0) {
        record_of.custody = if (primary) .joint_primary_one else .joint_equal;
        const payer = !primary;
        if (payer) {
            record_of.child_support_cents = marriage_mod.childSupport(
                children,
                my_income,
                their_income,
                record_of.custody,
                world.people.region[idx],
            );
        }
    }

    const support = marriage_mod.spousalSupport(years_married, my_income, their_income);
    if (support.monthly_cents > 0 and my_income > their_income) {
        record_of.spousal_support_cents = support.monthly_cents;
        record_of.spousal_support_months_left = support.months;
    }

    record_of.status = .divorced;
    record_of.ended_minute = world.clock.now;
    world.people.spouse[idx] = store_mod.nobody;
    world.finance[idx].filing_status = 0;
    world.edges.end(&world.people, person, spouse, world.clock.now);
    record(world, person, idx, .relationship_end, @intFromEnum(record_of.grounds), spouse);
    world.pressures[idx].set(.relationship_breakdown);
    reputation_mod.witnessed(&world.standing[idx], .family, .a_public_row, 3);

    // The household splits, which for the lower earner is often the start of
    // the housing instability the hardship table then picks up.
    if (world.households.get(world.people.household[idx])) |house| {
        if (house.member_count > 1) {
            world.households.leave(&world.people, house.id, person);
            const fresh = world.households.create(world.people.region[idx], .renting) catch return;
            world.households.join(&world.people, fresh, person, .head) catch {};
            if (world.households.get(fresh)) |new_house| {
                new_house.housing_cost_cents = @intCast(@max(housing.marketRentCents(world.people.region[idx], 1), 0));
            }
            record(world, person, idx, .moved, 0, store_mod.nobody);
        }
    }
}

/// Whether a child arrives, and what the person decides to do about it. The
/// paths are the ones people actually take, and the engine takes no view.
pub fn parenthoodMonth(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years < 16 or years > 48) return;
    if (world.people.sex[idx] != .female) return;

    const partner = world.people.spouse[idx];
    const existing = childrenOf(world, idx);

    // Spacing. Births are at least a year and a half apart, and the chance
    // falls with each child already there, which is what keeps a family at the
    // size families actually are rather than at ten.
    var youngest_months: u32 = 10_000;
    var children_it = world.people.children(person);
    while (children_it.next()) |child| {
        if (world.people.resolve(child)) |child_idx| {
            youngest_months = @min(youngest_months, aging.ageMonths(world.people.born_minute[child_idx], world.clock.now));
        }
    }
    if (youngest_months < 18) return;

    const h = rng.derive(world.config.seed, person, world.clock.tick, .household_event);
    // A low monthly chance that rises with a committed partner, which is where
    // most births actually come from, and falls steeply with each child.
    var base: Fx = if (partner != store_mod.nobody) fixed.fromBps(190) else fixed.fromBps(45);
    base = fixed.mul(base, switch (existing) {
        0 => fixed.one,
        1 => fixed.fromBps(7000),
        2 => fixed.fromBps(3500),
        3 => fixed.fromBps(1500),
        else => fixed.fromBps(500),
    });
    // And it falls with age the way fertility does.
    if (years >= 40) base = fixed.mul(base, fixed.fromBps(2500));
    if (!rng.chance(h, base)) return;

    const household = world.households.get(world.people.household[idx]);
    const situation: parenthood.Situation = .{
        .age_years = @intCast(@min(years, 1000)),
        .has_partner = partner != store_mod.nobody,
        .partner_committed = world.marriage[idx].status.merged(),
        .income_cents = if (household) |house| house.income_cents else world.employment[idx].monthly_wage_cents,
        .liquid_cents = world.book.liquid(idx),
        .family_support = fixed.unit(fixed.one - world.edges.isolation(&world.people, person, world.today())),
        .in_education = world.education[idx].enrolment.active,
        .ambition = traits_mod.get(world.people.traitVec(idx), .ambition),
        .existing_children = existing,
        .region_id = world.people.region[idx],
        .wants_to_parent = traits_mod.get(world.people.traitVec(idx), .warmth),
    };

    const decision = parenthood.decide(situation, world.config.seed, person, world.clock.tick);
    _ = world.book.spend(idx, .checking, .healthcare, decision.cost_cents);
    record(world, person, idx, .decision, @intFromEnum(decision.path), partner);

    if (!decision.path.childExists()) return;

    // A child is born. Where they grow up is the next decision.
    const child = world.beginLife(.{
        .region = world.people.region[idx],
        .mother = person,
        .father = partner,
        .household = if (decision.path.becomesAParent()) world.people.household[idx] else household_mod.no_household,
        .synthesise_parents = false,
    }) catch return;
    record(world, person, idx, .child_born, @intFromEnum(decision.path), child);
    // A child belongs in both parents' lives. Recording it only for whoever
    // carried the pregnancy leaves a father with no children in his own record.
    if (partner != store_mod.nobody) {
        if (world.people.resolve(partner)) |partner_idx| {
            record(world, partner, partner_idx, .child_born, @intFromEnum(decision.path), child);
        }
    }

    if (years < 20) {
        // Teenage parenthood, which the design names directly: the education
        // in progress is often the thing that goes.
        const effect = parenthood.teenEffect(@intCast(years), situation.family_support, situation.partner_committed);
        const leaves = rng.chance(rng.stream(h, 3), fixed.fromBps(@intCast(effect.leaves_education_bps)));
        if (leaves and world.education[idx].enrolment.active) {
            world.education[idx].enrolment.active = false;
            world.education[idx].enrolment.left_early = true;
            world.education[idx].months_out = 0;
            record(world, person, idx, .left_education, 0, store_mod.nobody);
        }
    }

    if (!decision.path.becomesAParent()) {
        // The child exists and is not being raised by this person, which is
        // where the placement system begins.
        if (world.people.resolve(child)) |child_idx| {
            world.placement[child_idx] = .{
                .kind = switch (decision.path) {
                    .kinship_care => .kinship,
                    .relinquish_for_adoption => .pre_adoptive,
                    .safe_surrender => .shelter,
                    else => .foster_family,
                },
                .reason = switch (decision.path) {
                    .kinship_care => .relinquished,
                    .relinquish_for_adoption => .relinquished,
                    .safe_surrender => .safe_surrender,
                    else => .abandonment,
                },
                .placements = 1,
            };
            record(world, child, child_idx, .housing_change, @intFromEnum(world.placement[child_idx].kind), person);
        }
    }
}

/// A childhood spent in care, or interrupted into it. Called every month for
/// everybody under eighteen.
pub fn placementMonth(world: *World, person: Id, idx: u32) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);
    if (years >= 18) {
        // Aging out, which the engine says plainly is the hardest outcome it
        // models, and which has supports beside it rather than nothing.
        if (world.placement[idx].kind.inCare()) {
            const lasting_adult = world.edges.closest(&world.people, person, world.today()) != null;
            const outlook = placement_mod.agingOutOutlook(world.placement[idx], lasting_adult, world.config.seed, person);
            world.placement[idx].kind = .aged_out;
            record(world, person, idx, .housing_change, @intFromEnum(placement_mod.Kind.aged_out), store_mod.nobody);

            const h = rng.derive(world.config.seed, person, world.clock.tick, .household_event);
            if (rng.chance(h, fixed.fromBps(@intCast(outlook.homeless_within_a_year_bps)))) {
                world.pressures[idx].set(.housing_cost_burden);
                world.pressures[idx].set(.no_support_network);
                world.pressures[idx].set(.no_savings_buffer);
            }
        }
        return;
    }

    const in_care = world.placement[idx].kind.inCare();

    if (!in_care) {
        // Whether a childhood is interrupted at all. A conjunction, never one
        // pressure, and poverty on its own is never a reason.
        const house = world.households.get(world.people.household[idx]);
        const mother_idx = world.people.resolve(world.people.mother[idx]);
        const risk: placement_mod.Risk = .{
            .resources = resourcesOf(world, idx),
            .housing_unstable = if (house) |h| h.tenure.isHardship() else true,
            .parental_dependency = if (mother_idx) |m| world.mind[m].dependency else 0,
            .parental_incarceration = if (mother_idx) |m| world.record[m].case.stage == .incarcerated else false,
            .parental_illness = if (mother_idx) |m| world.health[m].chronic_load else 0,
            .adults = if (house) |h| h.adults() else 0,
            // A school or a clinic is who sees it, which is why a rural county
            // with neither sees less of it.
            .observed = world.education[idx].enrolment.active or region_mod.byId(world.people.region[idx]).care_index > fixed.fromBps(3500),
            .family_support = fixed.unit(fixed.one - world.edges.isolation(&world.people, person, world.today())),
        };
        const reason = placement_mod.removalReason(risk, world.config.seed, person, world.clock.tick);
        if (reason == .none) return;

        const kinship_available = world.edges.degreeOf(&world.people, person) > 2;
        world.placement[idx] = .{
            .kind = placement_mod.firstPlacement(reason, kinship_available, @intCast(years), world.config.seed, person, world.clock.tick),
            .reason = reason,
            .placements = 1,
            .siblings_together = true,
        };
        record(world, person, idx, .hardship_entered, @intFromEnum(reason), store_mod.nobody);
        return;
    }

    // In care: the months add up, the placement holds or it does not, and the
    // work to go home either gets done or it does not.
    world.placement[idx].months_here +|= 1;
    world.placement[idx].months_in_care +|= 1;

    const carer_quality = fixed.unit(fixed.one - world.edges.isolation(&world.people, person, world.today()));
    if (!placement_mod.placementHolds(world.placement[idx], carer_quality, world.config.seed, person, world.clock.tick)) {
        world.placement[idx].placements +|= 1;
        world.placement[idx].months_here = 0;
        world.placement[idx].kind = placement_mod.firstPlacement(
            world.placement[idx].reason,
            false,
            @intCast(years),
            world.config.seed,
            person,
            world.clock.tick +% 1,
        );
        record(world, person, idx, .moved, @intFromEnum(world.placement[idx].kind), store_mod.nobody);
    }

    const mother_idx = world.people.resolve(world.people.mother[idx]);
    const parent_progress: Fx = if (mother_idx) |m| blk: {
        const stable = if (world.households.get(world.people.household[m])) |h| h.tenure.stability() else 0;
        const clean = fixed.one - world.mind[m].dependency;
        const working: Fx = if (world.employment[m].employed()) fixed.fromBps(8000) else fixed.fromBps(2000);
        break :blk fixed.unit(fixed.div(stable + clean + working, fixed.fromInt(3)));
    } else 0;

    world.placement[idx].plan_months_done +|= 1;
    if (placement_mod.reunifies(world.placement[idx], parent_progress, world.config.seed, person, world.clock.tick)) {
        world.placement[idx].kind = .reunified;
        record(world, person, idx, .hardship_left, @intFromEnum(world.placement[idx].reason), store_mod.nobody);
        return;
    }

    if (placement_mod.rightsTerminated(world.placement[idx], parent_progress)) {
        world.placement[idx].rights_terminated = true;
        // Adoption from care costs the family nothing and carries a subsidy,
        // which is what makes it reachable for a household with no money.
        const h = rng.derive(world.config.seed, person, world.clock.tick, .relation_meet);
        if (rng.chance(h, fixed.fromBps(260))) {
            world.placement[idx].kind = .adopted;
            record(world, person, idx, .hardship_left, @intFromEnum(placement_mod.AdoptionRoute.from_foster_care), store_mod.nobody);
        }
    }
}

/// Chores and what an unfair split does, once a week.
pub fn choresWeek(world: *World, house_id: u32) void {
    const house = world.households.get(house_id) orelse return;
    if (house_id >= world.rotas.len) return;
    const rota = &world.rotas[house_id];
    chores_mod.assign(rota, &world.people, house, world.clock.now, world.config.seed, world.clock.tick);

    var chore_index: usize = 0;
    while (chore_index < chores_mod.Chore.count) : (chore_index += 1) {
        _ = chores_mod.doneThisWeek(rota, &world.people, @enumFromInt(chore_index), world.config.seed, world.clock.tick);
    }

    // Who resents whom. One per person per week at most, written as tension on
    // a specific edge so it survives everything and surfaces in a conversation
    // twenty years later.
    var member: u8 = 0;
    while (member < house.member_count) : (member += 1) {
        const person = house.members[member];
        const idx = world.people.resolve(person) orelse continue;
        const resentment = chores_mod.resentmentFor(rota.*, &world.people, house, person) orelse continue;
        world.edges.touch(&world.people, person, resentment.toward, .family, .{
            .tension = fixed.mul(resentment.tension, fixed.fromBps(900)),
        }, world.clock.now) catch {};
        if (resentment.tension > fixed.fromBps(6000)) {
            world.memories.remember(&world.people, person, .{
                .tick = world.clock.tick,
                .minute = world.clock.now,
                .subject = resentment.toward,
                .kind = .slight,
                .valence = fixed.fromBps(2500),
                .detail = @intFromEnum(resentment.about),
            }, world.config.seed) catch {};
        }
        _ = idx;
    }
}

/// The year: file the taxes, reset the care year, and age the record.
pub fn year(world: *World, person: Id, idx: u32) void {
    const finance = &world.finance[idx];
    if (finance.gross_year_cents > 0) {
        const household = world.households.get(world.people.household[idx]);
        const outcome = tax.compute(.{
            .status = @enumFromInt(finance.filing_status),
            .region_id = world.people.region[idx],
            .gross_cents = finance.gross_year_cents,
            .wage_cents = finance.wage_year_cents,
            .dependents = if (household) |h| h.childrenCount() else 0,
            .withheld_cents = finance.withheld_cents,
        });
        if (outcome.refund_cents > 0) {
            world.book.earn(idx, .checking, .benefits, outcome.refund_cents);
        } else if (outcome.refund_cents < 0) {
            const owed = -outcome.refund_cents;
            const paid = world.book.spend(idx, .checking, .taxes, owed);
            if (paid < owed) world.book.borrow(idx, .checking, .personal_debt, owed - paid);
        }
        record(world, person, idx, .debt_cleared, @intCast(@min(@abs(outcome.refund_cents), std.math.maxInt(u32))), store_mod.nobody);
    }
    finance.gross_year_cents = 0;
    finance.wage_year_cents = 0;
    finance.withheld_cents = 0;
    care_mod.resetYear(&finance.care);
    if (world.record[idx].convictions > 0) world.record[idx].years_since_completion +|= 1;
}

/// Everything a day does for one person, beyond what the person store already
/// handles. Called from the world's coarse pass.
pub fn day(world: *World, person: Id, idx: u32, day_index: u64) void {
    const years = aging.ageYears(world.people.born_minute[idx], world.clock.now);

    workDay(world, person, idx, day_index);

    // A child is fed, washed and put to bed by whoever is looking after them,
    // at the level the household manages.
    if (years < 14) {
        const needs = world.people.needVecMut(idx);
        const attention = if (world.households.get(world.people.household[idx])) |h| h.attention else fixed.fromBps(3000);
        inline for (0..needs_mod.Need.count) |i| {
            needs[i] = fixed.unit(needs[i] + fixed.mul(fixed.fromBps(7000), attention));
        }
    }

    // What arrives unplanned.
    const household = world.households.get(world.people.household[idx]);
    const modifiers: event_mod.Modifiers = .{
        .employed = world.employment[idx].employed(),
        .has_vehicle = world.book.balance(idx, .vehicle) > 0,
        .renting = if (household) |h| h.tenure == .renting or h.tenure == .subsidised else false,
        .in_relationship = world.people.spouse[idx] != store_mod.nobody,
        .region_shock = fixed.unit(-world.markets[@min(world.people.region[idx], world.markets.len - 1)].shock),
        .isolation = world.edges.isolation(&world.people, person, world.today()),
        .liquid_cents = world.book.liquid(idx),
        .age_years = @intCast(@min(years, 1000)),
        .tier_distance = world.people.distance[idx],
    };
    const arrived = event_mod.rollUnplanned(modifiers, world.config.seed, person, world.clock.tick);
    if (arrived != .none) applyEvent(world, person, idx, arrived);
}

fn applyEvent(world: *World, person: Id, idx: u32, kind: event_mod.Kind) void {
    if (kind.pressure()) |pressure| world.pressures[idx].set(pressure);
    if (kind.relieves()) |pressure| world.pressures[idx].clear(pressure);

    switch (kind) {
        .layoff => separate(world, person, idx, .laid_off),
        .promotion => {
            const employment = &world.employment[idx];
            if (career.byId(employment.occupation_id)) |occupation| {
                if (occupation.next_count > 0) {
                    const candidate = candidateOf(world, idx);
                    const target = occupation.next[0];
                    if (career.byId(target)) |next| {
                        if (career.gapFor(next, candidate) == .none) {
                            employment.occupation_id = target;
                            employment.months_in_role = 0;
                            employment.monthly_wage_cents = career.monthlyWageCents(next, candidate, employment.performance, next.hours_per_week);
                            employment.hours_per_week = next.hours_per_week;
                            employment.searching = false;
                            record(world, person, idx, .promoted, target, store_mod.nobody);
                        }
                    }
                }
            }
        },
        .windfall => world.book.earn(idx, .checking, .gifts, 120_000),
        .inheritance => world.book.earn(idx, .checking, .inheritance, 1_800_000),
        .car_breakdown => {
            const cost: Cents = 95_000;
            const paid = world.book.spend(idx, .checking, .transport, cost);
            if (paid < cost) world.book.borrow(idx, .checking, .credit_card, cost - paid);
        },
        .appliance_failure => {
            const paid = world.book.spend(idx, .checking, .discretionary, 42_000);
            _ = paid;
        },
        .rent_increase => {
            if (world.households.get(world.people.household[idx])) |h| {
                // A rise is bounded by what the market bears. Compounding it
                // without a ceiling is how a rent reaches a number no landlord
                // could ask for and no integer could hold.
                const ceiling: ledger.Cents = housing.marketRentCents(h.region, 3) * 2;
                const raised = @as(ledger.Cents, h.housing_cost_cents) + @divTrunc(@as(ledger.Cents, h.housing_cost_cents), 20);
                h.housing_cost_cents = @intCast(@max(@min(raised, ceiling), 0));
                // And a rise the household cannot carry is a pressure rather
                // than a bigger number: this is where people start looking.
                if (h.housingBurden() > fixed.fromBps(4000)) {
                    world.pressures[idx].set(.housing_cost_burden);
                }
            }
        },
        .scam_attempt => {
            const impulsivity = traits_mod.get(world.people.traitVec(idx), .impulsivity);
            if (rng.chance(rng.derive(world.config.seed, person, world.clock.tick, .mood), fixed.mul(impulsivity, fixed.fromBps(2500)))) {
                _ = world.book.spend(idx, .checking, .discretionary, 80_000);
                world.pressures[idx].set(.no_savings_buffer);
            }
        },
        .natural_disaster => {
            world.pressures[idx].set(.regional_shock);
            const market = &world.markets[@min(world.people.region[idx], world.markets.len - 1)];
            labour_mod.applyShock(market, -fixed.fromBps(4000), 18);
        },
        .accident => {
            world.health[idx].add(.injury_major);
            record(world, person, idx, .diagnosed, @intFromEnum(health_mod.Condition.injury_major), store_mod.nobody);
        },
        .reconnection => {},
        .opportunity_offered => {},
        else => {},
    }

    // The branches above already wrote the records that belong to them, so
    // only the events that wrote nothing are recorded here, and each under the
    // kind it actually is rather than under a catch all.
    const unrecorded: ?timeline_mod.Kind = switch (kind) {
        .layoff, .promotion => null,
        .inheritance, .windfall => .purchase,
        .car_breakdown, .appliance_failure => .purchase,
        .rent_increase => .housing_change,
        .natural_disaster => .hardship_entered,
        .scam_attempt => .debt_taken,
        .accident => null,
        .reconnection, .reunion => .relationship_start,
        .opportunity_offered => .achievement,
        else => null,
    };
    if (unrecorded) |record_kind| record(world, person, idx, record_kind, @intFromEnum(kind), store_mod.nobody);
}

/// The whole advance, lived. The world's own tick moves the clock, the needs,
/// the development and the mortality; this adds the day a person actually has.
/// Hosts call this rather than `World.advance`, which is deliberately the
/// lower layer.
pub fn advance(world: *World, minutes: u64) world_mod.TickReport {
    var report: world_mod.TickReport = .{};
    var remaining = minutes;
    while (remaining > 0) {
        const step_minutes = @min(remaining, calendar.minutes_per_day);
        remaining -= step_minutes;

        const month_before = calendar.monthIndex(world.clock.now);
        const year_before = calendar.dateOfMinute(world.clock.now).year;
        const term_before = calendar.schoolTerm(calendar.dateOfMinute(world.clock.now));

        const step = world.advance(step_minutes);
        report.minutes += step.minutes;
        report.days += step.days;
        report.months += step.months;
        report.fine_people = step.fine_people;
        report.coarse_people = step.coarse_people;
        report.deaths += step.deaths;
        report.births += step.births;
        report.degrade = step.degrade;

        if (step.days == 0) continue;

        const day_index = calendar.dayOfMinute(world.clock.now);
        const month_now = calendar.monthIndex(world.clock.now);
        const year_now = calendar.dateOfMinute(world.clock.now).year;
        const term_now = calendar.schoolTerm(calendar.dateOfMinute(world.clock.now));

        var it = world.people.iterateAlive();
        while (it.next()) |idx| {
            const person = world.people.idOf(idx);
            if (!world.clock.rollsToday(day_index, world.people.distance[idx]) and person != world.focus) continue;

            day(world, person, idx, day_index);

            if (term_now != term_before) schoolTerm(world, person, idx);
            if (month_now != month_before) {
                month(world, person, idx);
                considerEducation(world, person, idx);
                if (!world.employment[idx].employed() and world.employment[idx].separation != .retired) {
                    jobSearch(world, person, idx);
                }
            }
            if (year_now != year_before) year(world, person, idx);
        }

        // Chores are a household's argument rather than a person's, so they
        // run once a week over the households rather than per person.
        if (calendar.weekdayOfMinute(world.clock.now) == .sunday) {
            var house_id: u32 = 1;
            while (house_id < world.households.capacity) : (house_id += 1) {
                if (world.households.get(house_id) != null) choresWeek(world, house_id);
            }
        }

        // The regional markets move on the bulk cadence.
        if (month_now != month_before and world.clock.bulkRunsThisMonth(month_now)) {
            var region: usize = 0;
            while (region < world.markets.len) : (region += 1) labour_mod.decayShock(&world.markets[region]);
        }
    }
    report.events_dropped = world.events_dropped;
    return report;
}

const testing = std.testing;

test "a lived year moves money, school and health together" {
    const world = try World.create(testing.allocator, .{ .seed = 101, .people = 64, .edges = 1024, .episodes = 1024, .households = 16, .timeline = 16384 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.people.born_minute[idx] = world.clock.now - 24 * 365 * calendar.minutes_per_day;
    world.people.stage[idx] = .young_adult;
    world.education[idx].holdings.award(.high_school);
    world.book.open(idx, 400_000);

    var day_index: u32 = 0;
    while (day_index < 365 * 3) : (day_index += 1) {
        world.act(person, .{ .kind = .sleep }) catch {};
        world.act(person, .{ .kind = .eat }) catch {};
        world.input_len = 0;
        _ = advance(world, calendar.minutes_per_day);
    }

    try testing.expect(world.book.balanced(idx));
    try testing.expect(world.book.lifetime_income[idx] > 0);
    try testing.expect(world.book.lifetime_expense[idx] > 0);
    try testing.expect(world.records.len > 2);
}

test "a child enrols on a term boundary without being told to" {
    const world = try World.create(testing.allocator, .{ .seed = 103, .people = 64, .edges = 1024, .episodes = 1024, .households = 16, .timeline = 16384 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.people.born_minute[idx] = world.clock.now - 6 * 365 * calendar.minutes_per_day;

    var day_index: u32 = 0;
    while (day_index < 365) : (day_index += 1) _ = advance(world, calendar.minutes_per_day);
    try testing.expect(world.education[idx].enrolment.active);
    try testing.expect(world.education[idx].enrolment.credits_done > 0);
}

test "a child is enrolled and a term produces a grade" {
    const world = try World.create(testing.allocator, .{ .seed = 3, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const child = try world.beginLife(.{});
    const idx = world.people.resolve(child).?;

    // Push them to six years old and run a term.
    world.people.born_minute[idx] = world.clock.now - 6 * 365 * calendar.minutes_per_day;
    schoolTerm(world, child, idx);
    try testing.expect(world.education[idx].enrolment.active);
    try testing.expectEqual(school_mod.Kind.elementary, world.education[idx].enrolment.institution_kind);

    schoolTerm(world, child, idx);
    // Elementary school is schooling rather than a transcript, so progress
    // shows in the enrolment and not in a record anybody carries.
    try testing.expect(world.education[idx].enrolment.credits_done > 0);
    try testing.expectEqual(@as(u16, 0), world.education[idx].transcript.courses_taken);
}

test "an adult finds work, is paid, and the book stays balanced" {
    const world = try World.create(testing.allocator, .{ .seed = 5, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.people.born_minute[idx] = world.clock.now - 22 * 365 * calendar.minutes_per_day;
    world.people.stage[idx] = .young_adult;
    world.education[idx].holdings.award(.high_school);

    var attempt: u32 = 0;
    while (attempt < 24 and !world.employment[idx].employed()) : (attempt += 1) {
        jobSearch(world, person, idx);
        _ = world.advance(calendar.minutes_per_day * 30);
    }
    try testing.expect(world.employment[idx].employed());

    var days: u32 = 0;
    while (days < 70) : (days += 1) {
        // Somebody who does not eat or sleep misses their shifts and is
        // dismissed over attendance, which is the engine being right rather
        // than a test being unlucky. A worked month is a fed month.
        world.act(person, .{ .kind = .sleep }) catch {};
        world.act(person, .{ .kind = .eat }) catch {};
        world.input_len = 0;
        // Through the lived advance, so a salary arrives on its month and an
        // hourly wage arrives on its shifts.
        _ = advance(world, calendar.minutes_per_day);
    }
    try testing.expect(world.book.balanced(idx));
    try testing.expect(world.book.lifetime_income[idx] > 0);
    try testing.expect(world.employment[idx].employed());
}

test "a month pays the bills and the book still balances" {
    const world = try World.create(testing.allocator, .{ .seed = 7, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.people.born_minute[idx] = world.clock.now - 30 * 365 * calendar.minutes_per_day;
    world.people.stage[idx] = .adulthood;
    world.book.open(idx, 900_000);

    var months: u32 = 0;
    while (months < 24) : (months += 1) {
        month(world, person, idx);
        _ = world.advance(calendar.minutes_per_day * 30);
        try testing.expect(world.book.balanced(idx));
    }
    try testing.expect(world.book.lifetime_expense[idx] > 0);
}

test "losing a job costs the insurance with it" {
    const world = try World.create(testing.allocator, .{ .seed = 11, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.employment[idx] = .{ .occupation_id = 41, .monthly_wage_cents = 700_000, .hours_per_week = 40 };
    world.finance[idx].coverage = .employer;

    separate(world, person, idx, .laid_off);
    try testing.expect(!world.employment[idx].employed());
    try testing.expectEqual(care_mod.Coverage.none, world.finance[idx].coverage);
    try testing.expect(world.pressures[idx].has(.lost_work));
}

test "pressures accumulate into a hardship and the exit is worked" {
    const world = try World.create(testing.allocator, .{ .seed = 13, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.people.born_minute[idx] = world.clock.now - 30 * 365 * calendar.minutes_per_day;

    world.pressures[idx].set(.lost_work);
    world.pressures[idx].set(.no_savings_buffer);
    hardshipMonth(world, person, idx);
    try testing.expect(world.progress[idx].hardship != .none);

    var months: u32 = 0;
    while (months < 60 and world.progress[idx].hardship != .none) : (months += 1) {
        hardshipMonth(world, person, idx);
        _ = world.advance(calendar.minutes_per_day * 30);
    }
    // Sixty months of working an exit gets somebody out of a job loss.
    try testing.expect(world.progress[idx].exits_taken > 0);
}

test "the year files the taxes and clears the counters" {
    const world = try World.create(testing.allocator, .{ .seed = 17, .people = 64, .edges = 512, .episodes = 512, .households = 16, .timeline = 4096 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;
    world.book.open(idx, 2_000_000);
    world.finance[idx].gross_year_cents = 4_800_000;
    world.finance[idx].wage_year_cents = 4_800_000;
    world.finance[idx].withheld_cents = 900_000;

    year(world, person, idx);
    try testing.expectEqual(@as(Cents, 0), world.finance[idx].gross_year_cents);
    try testing.expect(world.book.balanced(idx));
}
