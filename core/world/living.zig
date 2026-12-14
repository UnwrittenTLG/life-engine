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
const event_mod = @import("../event/event.zig");
const labour_mod = @import("../population/labour.zig");
const household_mod = @import("../household/household.zig");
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

    const offer = hire.offerFor(occupation, candidate, result, occupation.hours_per_week);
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

    if (occupation.health_insurance and world.finance[idx].coverage == .none) {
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
        finance.covered_quarters = @min(finance.covered_quarters + 1, 160);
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
                world.pressures[idx].set(.debt_service_burden);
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
    mind_mod.step(&world.mind[idx], load, world.people.traitVec(idx), null, world.config.seed, person, world.clock.tick);
    world.people.stress[idx] = world.mind[idx].stress;
    world.people.mood[idx] = world.mind[idx].mood;
    if (world.mind[idx].stress > fixed.fromBps(6500)) {
        world.pressures[idx].set(.sustained_stress);
    } else {
        world.pressures[idx].clear(.sustained_stress);
    }

    // Health: onset, care, recovery.
    healthMonth(world, person, idx, years);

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
        var exposed: [hardship_mod.Hardship.count]hardship_mod.Hardship = undefined;
        const n = hardship_mod.exposedTo(pressures, &exposed);
        if (n > 0) {
            progress.* = .{ .hardship = exposed[0], .months_in = 0 };
            record(world, person, idx, .hardship_entered, @intFromEnum(exposed[0]), store_mod.nobody);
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
        var chosen: ?hardship_mod.Exit = null;
        for (exits[0..n]) |exit| {
            const requirement = hardship_mod.requirementFor(exit);
            if (requirement.money_cents > liquid) continue;
            if (requirement.needs_a_person and !has_a_person) continue;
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
        progress.* = .{ .exits_taken = taken };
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
                h.housing_cost_cents += @divTrunc(h.housing_cost_cents, 20);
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

    record(world, person, idx, switch (kind) {
        .layoff => .laid_off,
        .promotion => .promoted,
        .inheritance, .windfall => .purchase,
        .natural_disaster => .legal_event,
        else => .achievement,
    }, @intFromEnum(kind), store_mod.nobody);
}

/// The whole advance, lived. The world's own tick moves the clock, the needs,
/// the development and the mortality; this adds the day a person actually has.
/// Hosts call this rather than `World.advance`, which is deliberately the
/// lower layer.
pub fn advance(world: *World, minutes: u64) world_mod.TickReport {
    if (minutes < calendar.minutes_per_day) return world.advance(minutes);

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
                if (!world.employment[idx].employed()) jobSearch(world, person, idx);
            }
            if (year_now != year_before) year(world, person, idx);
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
