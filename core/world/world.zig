//! The world: one simulation, every subsystem, one tick pump. Everything the
//! host can ask for crosses this type, and nothing in it knows what a mesh, a
//! camera or a widget is.
const std = @import("std");
const fixed = @import("../fixed.zig");
const rng = @import("../rng/split.zig");
const calendar = @import("../time/calendar.zig");
const clock_mod = @import("../time/clock.zig");
const store_mod = @import("../person/store.zig");
const traits_mod = @import("../person/traits.zig");
const needs_mod = @import("../person/needs.zig");
const genetics = @import("../person/genetics.zig");
const aging = @import("../person/aging.zig");
const mortality = @import("../person/mortality.zig");
const names = @import("../person/names.zig");
const relation = @import("../social/relation.zig");
const memory = @import("../social/memory.zig");
const family = @import("../social/family.zig");
const household_mod = @import("../household/household.zig");
const timeline_mod = @import("../timeline/timeline.zig");
const region_mod = @import("../population/region.zig");
const ledger = @import("../money/ledger.zig");
const credit_mod = @import("../money/credit.zig");
const credential_mod = @import("../school/credential.zig");
const school_mod = @import("../school/school.zig");
const academics = @import("../school/academics.zig");
const career = @import("../work/career.zig");
const shift_mod = @import("../work/shift.zig");
const workplace_mod = @import("../work/workplace.zig");
const health_mod = @import("../health/health.zig");
const care_mod = @import("../health/care.zig");
const mind_mod = @import("../health/mind.zig");
const justice_mod = @import("../civic/justice.zig");
const military_mod = @import("../civic/military.zig");
const immigration_mod = @import("../civic/immigration.zig");
const hardship_mod = @import("../event/hardship.zig");
const labour_mod = @import("../population/labour.zig");
const marriage_mod = @import("../social/marriage.zig");
const reputation_mod = @import("../social/reputation.zig");
const placement_mod = @import("../household/placement.zig");
const chores_mod = @import("../household/chores.zig");

const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;
const Stage = store_mod.Stage;

pub const Error = error{
    OutOfMemory,
    StoreFull,
    TooManyChildren,
    EdgesFull,
    RomanceRefused,
    EpisodesFull,
    HouseholdsFull,
    HouseholdFull,
    TimelineFull,
    InputLogFull,
    NoSuchPerson,
    NotPermitted,
};

/// Capacities are taken once. Growth is refused rather than allocated, because
/// an allocation inside a tick is what the zero allocation gate exists to
/// catch, and because a simulation that silently grows is a simulation whose
/// worst case nobody has measured.
pub const Config = struct {
    seed: u64 = 1,
    start_minute: u64 = calendar.minuteOfDate(.{ .year = 2026, .month = 1, .day = 1 }),
    people: u32 = 4096,
    edges: u32 = 32768,
    max_degree: u16 = 256,
    episodes: u32 = 32768,
    episodes_per_person: u16 = 64,
    households: u32 = 1024,
    timeline: u32 = 8192,
    events: u32 = 256,
    input_log: u32 = 8192,
    /// What one advance may cost before the cadence ladder thins the distance.
    step_budget_ns: u64 = 2_000_000,
};

pub const EventKind = enum(u8) {
    born = 0,
    stage_changed,
    milestone_reached,
    need_critical,
    memory_formed,
    relationship_changed,
    household_changed,
    died,
    degraded,
    recovered_cadence,
};

pub const Event = struct {
    kind: EventKind = .born,
    person: Id = store_mod.nobody,
    other: Id = store_mod.nobody,
    minute: u64 = 0,
    detail: u32 = 0,
};

/// What the host asked a person to do. The engine never invents an action; it
/// applies one and reports what it cost.
pub const ActionKind = enum(u8) {
    sleep = 0,
    eat,
    wash,
    relieve,
    play,
    study,
    exercise,
    talk,
    help,
    argue,
    reconcile,
    work_shift,
    rest,

    pub fn label(a: ActionKind) []const u8 {
        return switch (a) {
            .sleep => "sleep",
            .eat => "eat",
            .wash => "wash",
            .relieve => "use the bathroom",
            .play => "play",
            .study => "study",
            .exercise => "exercise",
            .talk => "talk",
            .help => "help",
            .argue => "argue",
            .reconcile => "make peace",
            .work_shift => "work a shift",
            .rest => "rest",
        };
    }

    /// How long it takes, in in-game minutes.
    pub fn minutes(a: ActionKind) u32 {
        return switch (a) {
            .sleep => 480,
            .eat => 30,
            .wash => 20,
            .relieve => 5,
            .play => 90,
            .study => 120,
            .exercise => 60,
            .talk => 30,
            .help => 60,
            .argue => 20,
            .reconcile => 45,
            .work_shift => 480,
            .rest => 60,
        };
    }

    /// How hard it is on the body, which scales need decay for its span.
    pub fn exertion(a: ActionKind) Fx {
        return switch (a) {
            .sleep => fixed.fromBps(2000),
            .rest => fixed.fromBps(5000),
            .eat, .wash, .relieve, .talk => fixed.fromBps(8000),
            .play, .study, .help, .reconcile => fixed.one,
            .argue => fixed.fromBps(12000),
            .exercise, .work_shift => fixed.fromBps(15000),
        };
    }
};

pub const Action = struct {
    kind: ActionKind = .rest,
    target: Id = store_mod.nobody,
    place: u32 = 0,
    detail: u32 = 0,
};

/// One recorded action, which with a snapshot is the whole of a replay.
pub const InputEntry = struct {
    tick: u64 = 0,
    person: Id = store_mod.nobody,
    action: Action = .{},
};

pub const TickReport = struct {
    minutes: u64 = 0,
    days: u32 = 0,
    months: u32 = 0,
    fine_people: u32 = 0,
    coarse_people: u32 = 0,
    deaths: u32 = 0,
    births: u32 = 0,
    events_dropped: u32 = 0,
    degrade: clock_mod.Degrade = .none,
};

/// The one page a host draws. Everything a player needs to know about
/// themselves, with no second query.
pub const Sheet = struct {
    person: Id = store_mod.nobody,
    alive: bool = false,
    stage: Stage = .birth,
    age_years: u16 = 0,
    age_months: u32 = 0,
    sex: store_mod.Sex = .female,
    region: u16 = 0,
    household: u32 = 0,
    given_name: u16 = 0,
    family_name: u16 = 0,
    traits: traits_mod.Traits = @splat(fixed.half),
    aptitudes: traits_mod.Aptitudes = @splat(fixed.half),
    needs: needs_mod.Needs = @splat(fixed.one),
    needs_pressing: u8 = 0,
    performance_penalty: Fx = 0,
    mood: Fx = fixed.half,
    stress: Fx = 0,
    chronic: Fx = 0,
    isolation: Fx = fixed.one,
    milestones: u32 = 0,
    relationships: u16 = 0,
    memories: u16 = 0,
    death_cause: mortality.Cause = .none,
};

/// What a birth decides, handed in by the host or drawn at random.
pub const BirthDesc = struct {
    region: u16 = 1,
    /// Household monthly income in cents, which places the household in a
    /// bucket without the engine naming buckets.
    household_income_cents: u32 = 300_000,
    tenure: household_mod.Tenure = .renting,
    mother: Id = store_mod.nobody,
    father: Id = store_mod.nobody,
    household: u32 = household_mod.no_household,
    /// Create the parents too, when the host has not. A life needs a house to
    /// have come from even when nobody is going to play them.
    synthesise_parents: bool = true,
    /// Set when the life does not begin in the setting. The person is born
    /// abroad and arrives at the age the arrival names, which is the point
    /// their standing here starts mattering.
    arrival: ?immigration_mod.Arrival = null,
};

/// What a person is doing for work, held per person.
pub const Employment = struct {
    occupation_id: u16 = career.no_occupation,
    employer: u32 = 0,
    monthly_wage_cents: ledger.Cents = 0,
    hours_per_week: u8 = 0,
    months_in_role: u16 = 0,
    total_experience_months: u16 = 0,
    family_experience_months: u16 = 0,
    performance: Fx = fixed.half,
    manager_opinion: Fx = fixed.half,
    discipline: shift_mod.Discipline = .none,
    separation: shift_mod.Separation = .none,
    /// Set while looking rather than working, which is what the labour market
    /// and the benefit system both read.
    searching: bool = false,
    months_searching: u16 = 0,

    pub fn employed(e: Employment) bool {
        return e.occupation_id != career.no_occupation;
    }
};

/// Where a person is in the education system.
pub const Education = struct {
    enrolment: school_mod.Enrolment = .{},
    transcript: academics.Transcript = .{},
    holdings: credential_mod.Holdings = .{},
    /// Months out of education, which admissions reads sympathetically.
    months_out: u16 = 0,
};

/// A person's standing with money beyond the book itself.
pub const Finance = struct {
    file: credit_mod.File = .{},
    care: care_mod.Account = .{},
    coverage: care_mod.Coverage = .none,
    /// Withheld through the year, settled at the filing.
    withheld_cents: ledger.Cents = 0,
    gross_year_cents: ledger.Cents = 0,
    wage_year_cents: ledger.Cents = 0,
    filing_status: u8 = 0,
    covered_quarters: u16 = 0,
    prior_wage_cents: ledger.Cents = 0,
};

/// A person's standing with the law.
pub const Record = struct {
    case: justice_mod.Case = .{},
    convictions: u8 = 0,
    worst_grade: justice_mod.Grade = .none,
    years_since_completion: u16 = 0,
    sealed: bool = false,

    pub fn shows(r: Record) bool {
        return r.convictions > 0 and !r.sealed;
    }
};

pub const World = struct {
    gpa: std.mem.Allocator,
    config: Config,
    clock: clock_mod.Clock,

    people: Store,
    edges: relation.Graph,
    memories: memory.Log,
    households: household_mod.Registry,
    records: timeline_mod.Log,

    events: []Event,
    event_head: u32 = 0,
    event_len: u32 = 0,
    events_dropped: u32 = 0,

    input: []InputEntry,
    input_len: u32 = 0,

    /// The money, the schooling, the work, the health and the law, one array
    /// per concept so a pass over one does not pull the others into cache.
    book: ledger.Book,
    employment: []Employment,
    education: []Education,
    finance: []Finance,
    record: []Record,
    health: []health_mod.State,
    mind: []mind_mod.State,
    pressures: []hardship_mod.Pressures,
    progress: []hardship_mod.Progress,
    attendance: []shift_mod.Attendance,
    service: []military_mod.Enlistment,
    /// Marriage and what outlives it, standing in every circle, and where a
    /// childhood is being spent when it is not at home.
    marriage: []marriage_mod.Marriage,
    standing: []reputation_mod.Standing,
    /// Who is permitted to be here, on what terms and for how long. Everybody
    /// has one of these; for most of the country it says citizen by birth and
    /// is never read again.
    papers: []immigration_mod.Standing,
    placement: []placement_mod.Placement,
    /// One rota per household, because chores are a household's argument
    /// rather than a person's.
    rotas: []chores_mod.Rota,
    /// One market and one workplace climate per region, which is the
    /// resolution the bulk cadence runs at.
    markets: [region_mod.defaults.len]labour_mod.Market = undefined,
    workplaces: [region_mod.defaults.len]workplace_mod.Workplace = undefined,

    /// Who is at distance zero, held as a dense list so a fine tick costs the
    /// people in the player's place and nothing for the rest of the country.
    /// Membership is O(1) in both directions through `present_at`.
    present: []u32,
    present_at: []u32,
    present_len: u32 = 0,

    /// The person a host is playing, which is the only one whose cadence never
    /// thins.
    focus: Id = store_mod.nobody,

    pub fn create(gpa: std.mem.Allocator, config: Config) Error!*World {
        const self = try gpa.create(World);
        errdefer gpa.destroy(self);

        self.* = .{
            .gpa = gpa,
            .config = config,
            .clock = clock_mod.Clock.init(config.start_minute),
            .people = undefined,
            .edges = undefined,
            .memories = undefined,
            .households = undefined,
            .records = undefined,
            .events = undefined,
            .input = undefined,
            .present = undefined,
            .present_at = undefined,
            .book = undefined,
            .employment = undefined,
            .education = undefined,
            .finance = undefined,
            .record = undefined,
            .health = undefined,
            .mind = undefined,
            .pressures = undefined,
            .progress = undefined,
            .attendance = undefined,
            .service = undefined,
            .marriage = undefined,
            .standing = undefined,
            .papers = undefined,
            .placement = undefined,
            .rotas = undefined,
        };

        self.people = try Store.init(gpa, config.people);
        errdefer self.people.deinit();
        self.edges = try relation.Graph.init(gpa, config.people, config.edges, config.max_degree);
        errdefer self.edges.deinit();
        self.memories = try memory.Log.init(gpa, config.people, config.episodes, config.episodes_per_person);
        errdefer self.memories.deinit();
        self.households = try household_mod.Registry.init(gpa, config.households);
        errdefer self.households.deinit();
        self.records = try timeline_mod.Log.init(gpa, config.timeline);
        errdefer self.records.deinit();
        self.events = try gpa.alloc(Event, config.events);
        errdefer gpa.free(self.events);
        self.input = try gpa.alloc(InputEntry, config.input_log);
        errdefer gpa.free(self.input);
        self.present = try gpa.alloc(u32, config.people);
        errdefer gpa.free(self.present);
        self.present_at = try gpa.alloc(u32, config.people);
        errdefer gpa.free(self.present_at);
        @memset(self.present_at, store_mod.no_slot);

        self.book = try ledger.Book.init(gpa, config.people);
        errdefer self.book.deinit();
        self.employment = try gpa.alloc(Employment, config.people);
        errdefer gpa.free(self.employment);
        self.education = try gpa.alloc(Education, config.people);
        errdefer gpa.free(self.education);
        self.finance = try gpa.alloc(Finance, config.people);
        errdefer gpa.free(self.finance);
        self.record = try gpa.alloc(Record, config.people);
        errdefer gpa.free(self.record);
        self.health = try gpa.alloc(health_mod.State, config.people);
        errdefer gpa.free(self.health);
        self.mind = try gpa.alloc(mind_mod.State, config.people);
        errdefer gpa.free(self.mind);
        self.pressures = try gpa.alloc(hardship_mod.Pressures, config.people);
        errdefer gpa.free(self.pressures);
        self.progress = try gpa.alloc(hardship_mod.Progress, config.people);
        errdefer gpa.free(self.progress);
        self.attendance = try gpa.alloc(shift_mod.Attendance, config.people);
        errdefer gpa.free(self.attendance);
        self.service = try gpa.alloc(military_mod.Enlistment, config.people);
        errdefer gpa.free(self.service);
        self.marriage = try gpa.alloc(marriage_mod.Marriage, config.people);
        errdefer gpa.free(self.marriage);
        self.standing = try gpa.alloc(reputation_mod.Standing, config.people);
        errdefer gpa.free(self.standing);
        self.papers = try gpa.alloc(immigration_mod.Standing, config.people);
        errdefer gpa.free(self.papers);
        self.placement = try gpa.alloc(placement_mod.Placement, config.people);
        errdefer gpa.free(self.placement);
        self.rotas = try gpa.alloc(chores_mod.Rota, config.households);

        @memset(self.marriage, .{});
        @memset(self.standing, .{});
        @memset(self.papers, .{});
        @memset(self.placement, .{});
        @memset(self.rotas, .{});
        @memset(self.employment, .{});
        @memset(self.education, .{});
        @memset(self.finance, .{});
        @memset(self.record, .{});
        @memset(self.health, .{});
        @memset(self.mind, .{});
        @memset(self.pressures, .{});
        @memset(self.progress, .{});
        @memset(self.attendance, .{});
        @memset(self.service, .{});

        var region: u16 = 0;
        while (region < region_mod.defaults.len) : (region += 1) {
            self.markets[region] = labour_mod.marketFor(region);
            self.workplaces[region] = .{};
        }
        return self;
    }

    pub fn destroy(self: *World) void {
        const gpa = self.gpa;
        gpa.free(self.rotas);
        gpa.free(self.placement);
        gpa.free(self.standing);
        gpa.free(self.papers);
        gpa.free(self.marriage);
        gpa.free(self.service);
        gpa.free(self.attendance);
        gpa.free(self.progress);
        gpa.free(self.pressures);
        gpa.free(self.mind);
        gpa.free(self.health);
        gpa.free(self.record);
        gpa.free(self.finance);
        gpa.free(self.education);
        gpa.free(self.employment);
        self.book.deinit();
        gpa.free(self.present_at);
        gpa.free(self.present);
        gpa.free(self.input);
        gpa.free(self.events);
        self.records.deinit();
        self.households.deinit();
        self.memories.deinit();
        self.edges.deinit();
        self.people.deinit();
        gpa.destroy(self);
    }

    /// Adds a person to the present list. Nothing in the fine pass reads one
    /// person against another, so the swap-removal below may reorder the list
    /// without changing a single outcome.
    pub fn enterPresent(self: *World, idx: u32) void {
        // The list holds living people in the player's own place and nobody
        // else. Enforced here rather than at every call site, because a rule
        // every caller has to remember is a rule somebody forgets.
        if (self.people.state[idx] != .alive) return;
        if (self.people.distance[idx] != 0) return;
        if (self.present_at[idx] != store_mod.no_slot) return;
        if (self.present_len >= self.present.len) return;
        self.present[self.present_len] = idx;
        self.present_at[idx] = self.present_len;
        self.present_len += 1;
    }

    pub fn leavePresent(self: *World, idx: u32) void {
        const at = self.present_at[idx];
        if (at == store_mod.no_slot) return;
        const last = self.present_len - 1;
        const moved = self.present[last];
        self.present[at] = moved;
        self.present_at[moved] = at;
        self.present_len = last;
        self.present_at[idx] = store_mod.no_slot;
    }

    /// How far a person is from the player, in the host's own terms. Zero is
    /// the player's own place and is never thinned.
    pub fn setDistance(self: *World, person: Id, distance: u8) void {
        const idx = self.people.resolve(person) orelse return;
        self.people.distance[idx] = distance;
        if (distance == 0 and self.people.state[idx] == .alive) self.enterPresent(idx) else self.leavePresent(idx);
    }

    /// Rebuilds the present list from the distances, in index order, which is
    /// what a restored save does rather than carrying the list in the file.
    pub fn rebuildPresent(self: *World) void {
        @memset(self.present_at, store_mod.no_slot);
        self.present_len = 0;
        var it = self.people.iterateAlive();
        while (it.next()) |idx| {
            if (self.people.distance[idx] == 0) self.enterPresent(idx);
        }
    }

    pub fn now(self: *const World) u64 {
        return self.clock.now;
    }

    pub fn today(self: *const World) u32 {
        return @intCast(calendar.dayOfMinute(self.clock.now));
    }

    /// A bounded ring that drops the oldest and reports how many, because a
    /// host that stops draining should lose the stale end rather than the news.
    pub fn publish(self: *World, event: Event) void {
        if (self.event_len == self.config.events) {
            self.event_head = (self.event_head + 1) % self.config.events;
            self.event_len -= 1;
            self.events_dropped +|= 1;
        }
        const at = (self.event_head + self.event_len) % self.config.events;
        self.events[at] = event;
        self.event_len += 1;
    }

    pub fn drainEvents(self: *World, out: []Event, dropped: *u32) u32 {
        dropped.* = self.events_dropped;
        self.events_dropped = 0;
        var n: u32 = 0;
        while (n < out.len and self.event_len > 0) : (n += 1) {
            out[n] = self.events[self.event_head];
            self.event_head = (self.event_head + 1) % self.config.events;
            self.event_len -= 1;
        }
        return n;
    }

    fn careAccess(self: *const World, idx: u32) Fx {
        const region = region_mod.byId(self.people.region[idx]);
        const h = self.households.get(self.people.household[idx]);
        const resources: Fx = if (h) |house| blk: {
            const per_head = house.resourcesPerHead();
            // A hundred thousand cents a month per head reads as full
            // resources; the curve below that is what being poor costs.
            const ratio = @divTrunc(@as(i64, per_head) * fixed.one, 100_000);
            break :blk fixed.unit(@intCast(@min(ratio, @as(i64, fixed.one))));
        } else fixed.fromBps(3000);
        return fixed.unit(fixed.div(region.care_index + resources, fixed.fromInt(2)));
    }

    /// Births. Everything a life starts with is resolved here and recorded, so
    /// the opening of a save is legible in the timeline like everything else.
    pub fn beginLife(self: *World, desc: BirthDesc) Error!Id {
        const minute = self.clock.now;
        const child = try self.people.spawn(minute);
        const ci = self.people.resolve(child).?;
        self.people.region[ci] = desc.region;

        // Standing. Born here is a citizen whatever the parents hold, which is
        // the fact that puts a citizen child in a household that can be taken
        // apart. Born elsewhere starts on whatever got them in.
        if (desc.arrival) |arrival| {
            const duration = arrival.status.durationMonths();
            self.papers[ci] = .{
                .status = arrival.status,
                .origin = arrival.origin,
                .sponsor = arrival.sponsor,
                .expires_minute = if (duration == 0) 0 else minute +
                    @as(u64, duration) * 30 * calendar.minutes_per_day,
                .working_without_permission = arrival.status.worksWithoutPermission(),
                .arrives_at_age_years = arrival.age_years,
                // Somebody who arrives as an adult spent those years
                // elsewhere, and the engine lives them there rather than
                // pretending the life began at the border.
                .departed = arrival.age_years > 0,
                .arrived = arrival.age_years == 0,
            };
        } else {
            self.papers[ci] = .{ .status = .citizen_by_birth };
        }

        var parents: genetics.Parents = .{ .mother = desc.mother, .father = desc.father };
        var house = desc.household;

        if (desc.synthesise_parents and parents.mother == store_mod.nobody) {
            const adult_age = 28 * 365 * calendar.minutes_per_day;
            const born = if (minute > adult_age) minute - adult_age else 0;
            const mother = try self.people.spawn(born);
            const father = try self.people.spawn(born);
            for ([_]Id{ mother, father }) |p| {
                const pi = self.people.resolve(p).?;
                self.people.region[pi] = desc.region;
                self.people.stage[pi] = .adulthood;
                genetics.resolve(self.people_ptr(), p, .{}, .{}, self.config.seed, self.clock.tick);
                self.people.given_name[pi] = names.drawGiven(
                    calendar.dateOfMinute(born).year,
                    self.people.sex[pi],
                    self.config.seed,
                    p,
                    self.clock.tick,
                );
            }
            // The parents are a couple, which is one edge each way and the
            // spouse link the kinship rules read.
            self.people.sex[self.people.resolve(mother).?] = .female;
            self.people.sex[self.people.resolve(father).?] = .male;
            self.people.spouse[self.people.resolve(mother).?] = father;
            self.people.spouse[self.people.resolve(father).?] = mother;
            self.edges.touchBoth(&self.people, mother, father, .spouse, .{
                .closeness = fixed.fromBps(7000),
                .trust = fixed.fromBps(2000),
            }, minute) catch {};
            parents = .{ .mother = mother, .father = father };
        }

        if (house == household_mod.no_household) {
            house = try self.households.create(desc.region, desc.tenure);
            const h = self.households.get(house).?;
            h.income_cents = desc.household_income_cents;
            h.housing_cost_cents = housingCostFor(desc.region, desc.household_income_cents);
            if (parents.mother != store_mod.nobody) try self.households.join(&self.people, house, parents.mother, .head);
            if (parents.father != store_mod.nobody) try self.households.join(&self.people, house, parents.father, .partner);
        }
        try self.households.join(&self.people, house, child, .child);

        const h = self.households.get(house);
        const conditions: genetics.Conditions = .{
            .resources = if (h) |x| resourceShare(x.resourcesPerHead()) else fixed.half,
            .stability = if (h) |x| x.tenure.stability() else fixed.half,
            .region_index = region_mod.byId(desc.region).school_index,
        };
        genetics.resolve(self.people_ptr(), child, parents, conditions, self.config.seed, self.clock.tick);

        const ci2 = self.people.resolve(child).?;
        self.people.mother[ci2] = parents.mother;
        self.people.father[ci2] = parents.father;
        if (parents.mother != store_mod.nobody) try self.people.addChild(parents.mother, child);
        if (parents.father != store_mod.nobody) try self.people.addChild(parents.father, child);

        const year = calendar.dateOfMinute(minute).year;
        self.people.given_name[ci2] = names.drawGiven(year, self.people.sex[ci2], self.config.seed, child, self.clock.tick);
        self.people.family_name[ci2] = if (parents.father != store_mod.nobody)
            self.people.family_name[self.people.resolve(parents.father).?]
        else
            names.drawFamily(self.config.seed, child, self.clock.tick);

        // Family edges, both ways, for every parent and sibling.
        for ([_]Id{ parents.mother, parents.father }) |parent| {
            if (parent == store_mod.nobody) continue;
            self.edges.touchBoth(&self.people, child, parent, .family, .{
                .closeness = fixed.fromBps(8500),
                .trust = fixed.fromBps(3000),
                .affection = fixed.fromBps(3000),
            }, minute) catch {};
            var siblings = self.people.children(parent);
            while (siblings.next()) |sibling| {
                if (sibling == child) continue;
                self.edges.touchBoth(&self.people, child, sibling, .family, .{
                    .closeness = fixed.fromBps(7000),
                    .affection = fixed.fromBps(1500),
                }, minute) catch {};
            }
        }

        _ = self.records.append(.{
            .tick = self.clock.tick,
            .minute = minute,
            .person = child,
            .other = parents.mother,
            .kind = .born,
            .stage = .birth,
            .region = desc.region,
            .detail = @intFromEnum(desc.tenure),
        }) catch {};
        self.memories.remember(&self.people, child, .{
            .tick = self.clock.tick,
            .minute = minute,
            .kind = .first_time,
            .valence = fixed.half,
            .detail = 0,
        }, self.config.seed) catch {};

        self.publish(.{ .kind = .born, .person = child, .other = parents.mother, .minute = minute });
        // Only people who are actually here. A parent drawn out of the
        // regional population is somewhere else, and putting them in the
        // present list breaks the one guarantee that list makes.
        if (self.people.distance[ci2] == 0) self.enterPresent(ci2);
        if (parents.mother != store_mod.nobody) {
            if (self.people.resolve(parents.mother)) |mi| {
                if (self.people.distance[mi] == 0) self.enterPresent(mi);
            }
        }
        if (parents.father != store_mod.nobody) {
            if (self.people.resolve(parents.father)) |fi| {
                if (self.people.distance[fi] == 0) self.enterPresent(fi);
            }
        }
        if (self.focus == store_mod.nobody) self.focus = child;
        return child;
    }

    fn people_ptr(self: *World) *Store {
        return &self.people;
    }

    /// Advances the simulation. One pass per cadence, in index order, with no
    /// allocation and no map iteration anywhere in it.
    pub fn advance(self: *World, minutes: u64) TickReport {
        const due = self.clock.advance(minutes);
        var report: TickReport = .{ .minutes = due.minutes, .days = due.days, .months = due.months };

        // The fine cadence: needs, for everyone at distance zero. The list is
        // dense, so this costs the people present and nothing for the rest.
        var i: u32 = 0;
        while (i < self.present_len) : (i += 1) {
            const idx = self.present[i];
            if (self.people.state[idx] != .alive) continue;
            const t = self.people.traitVec(idx);
            needs_mod.decayMinutes(self.people.needVecMut(idx), t, fixed.one, due.minutes);
            report.fine_people += 1;
            self.checkCritical(idx);
        }

        // The coarse cadence: one pass per day that actually passed.
        var day: u32 = 0;
        while (day < due.days) : (day += 1) {
            const day_index = calendar.dayOfMinute(self.clock.now) - (due.days - day - 1);
            var it = self.people.iterateAlive();
            while (it.next()) |idx| {
                const id = self.people.idOf(idx);
                if (!self.clock.rollsToday(day_index, self.people.distance[idx]) and id != self.focus) continue;
                report.coarse_people += 1;

                // Distance people do not get the fine pass, so their needs
                // move here instead, at the same rates.
                if (self.people.distance[idx] != 0 and id != self.focus) {
                    needs_mod.decayDay(self.people.needVecMut(idx), self.people.traitVec(idx), fixed.fromBps(7000));
                }

                // Everybody looks after themselves at the level their own
                // conscientiousness manages. A host's actions add to this
                // rather than replacing it: a player who does not micromanage
                // washing should not watch their character fall apart, and an
                // NPC standing in the room is not being played at all.
                {
                    const care = traits_mod.get(self.people.traitVec(idx), .conscientiousness);
                    const v = self.people.needVecMut(idx);
                    inline for (0..needs_mod.Need.count) |k| {
                        v[k] = fixed.unit(v[k] + fixed.mul(fixed.fromBps(6500), care));
                    }
                }

                const change = aging.advance(&self.people, id, self.clock.now, self.config.seed, self.clock.tick);
                if (change.stage_changed) {
                    _ = self.records.append(.{
                        .tick = self.clock.tick,
                        .minute = self.clock.now,
                        .person = id,
                        .kind = .stage_change,
                        .stage = change.stage,
                        .age_years = @intCast(@min(aging.ageYears(self.people.born_minute[idx], self.clock.now), 1000)),
                        .region = self.people.region[idx],
                        .detail = @intFromEnum(change.stage),
                    }) catch {};
                    self.publish(.{
                        .kind = .stage_changed,
                        .person = id,
                        .minute = self.clock.now,
                        .detail = @intFromEnum(change.stage),
                    });
                }
                if (change.milestones != 0) self.recordMilestones(id, idx, change);

                const ctx: mortality.Context = .{
                    .care_access = self.careAccess(idx),
                    .exposure = 0,
                    .recklessness = traits_mod.recklessness(self.people.traitVec(idx)),
                };
                const outcome = mortality.roll(&self.people, id, self.clock.now, ctx, self.config.seed, self.clock.tick +% day);
                if (outcome.died) {
                    self.endLife(id, idx, outcome.cause);
                    report.deaths += 1;
                }
            }
        }

        report.degrade = self.clock.degrade;
        report.events_dropped = self.events_dropped;
        return report;
    }

    /// How long the host's last advance actually took, in nanoseconds. The
    /// engine never reads a clock, so the measurement is handed in, and this is
    /// what drives the cadence ladder.
    pub fn reportStep(self: *World, step_ns: u64) void {
        const before = self.clock.degrade;
        self.clock.report(step_ns, self.config.step_budget_ns);
        if (self.clock.degrade != before) {
            self.publish(.{
                .kind = if (@intFromEnum(self.clock.degrade) > @intFromEnum(before)) .degraded else .recovered_cadence,
                .minute = self.clock.now,
                .detail = @intFromEnum(self.clock.degrade),
            });
        }
    }

    fn recordMilestones(self: *World, id: Id, idx: u32, change: aging.Change) void {
        inline for (0..aging.Milestone.count) |i| {
            if (change.milestones & (@as(u32, 1) << @intCast(i)) != 0) {
                const m: aging.Milestone = @enumFromInt(i);
                _ = self.records.append(.{
                    .tick = self.clock.tick,
                    .minute = self.clock.now,
                    .person = id,
                    .kind = .milestone,
                    .stage = self.people.stage[idx],
                    .age_years = @intCast(@min(aging.ageYears(self.people.born_minute[idx], self.clock.now), 1000)),
                    .region = self.people.region[idx],
                    .detail = i,
                }) catch {};
                self.memories.remember(&self.people, id, .{
                    .tick = self.clock.tick,
                    .minute = self.clock.now,
                    .kind = .milestone,
                    .valence = fixed.fromBps(7000),
                    .detail = i,
                }, self.config.seed) catch {};
                self.publish(.{ .kind = .milestone_reached, .person = id, .minute = self.clock.now, .detail = i });
                _ = m;
            }
        }
    }

    fn checkCritical(self: *World, idx: u32) void {
        const v = self.people.needVec(idx);
        inline for (0..needs_mod.Need.count) |i| {
            const n: needs_mod.Need = @enumFromInt(i);
            if (v[i] == 0) {
                self.publish(.{
                    .kind = .need_critical,
                    .person = self.people.idOf(idx),
                    .minute = self.clock.now,
                    .detail = i,
                });
                _ = n;
            }
        }
    }

    /// A death, with everything it touches: the record, the people who will
    /// remember it, and the household it leaves.
    fn endLife(self: *World, id: Id, idx: u32, cause: mortality.Cause) void {
        const minute = self.clock.now;
        const stage = self.people.stage[idx];
        const age: u16 = @intCast(@min(aging.ageYears(self.people.born_minute[idx], minute), 1000));
        const house = self.people.household[idx];

        self.people.bury(id, minute, @intFromEnum(cause));
        self.leavePresent(idx);

        _ = self.records.append(.{
            .tick = self.clock.tick,
            .minute = minute,
            .person = id,
            .kind = .died,
            .stage = stage,
            .age_years = age,
            .region = self.people.region[idx],
            .detail = @intFromEnum(cause),
        }) catch {};

        // Everyone who knew them remembers it. One pass over their own edges,
        // which is bounded by the degree cap.
        var it = self.edges.iterate(&self.people, id, self.today());
        while (it.next()) |edge| {
            if (!self.people.isAlive(edge.to)) continue;
            const weight = edge.closeness;
            self.memories.remember(&self.people, edge.to, .{
                .tick = self.clock.tick,
                .minute = minute,
                .subject = id,
                .kind = .loss,
                .valence = fixed.unit(fixed.half - fixed.mul(weight, fixed.fromBps(4000))),
                .detail = @intFromEnum(cause),
            }, self.config.seed) catch {};
            _ = self.records.append(.{
                .tick = self.clock.tick,
                .minute = minute,
                .person = edge.to,
                .other = id,
                .kind = .death_of_other,
                .stage = self.people.stage[self.people.resolve(edge.to).?],
                .detail = @intFromEnum(cause),
            }) catch {};
        }

        if (house != household_mod.no_household) {
            self.households.leave(&self.people, house, id);
            self.publish(.{ .kind = .household_changed, .person = id, .minute = minute, .detail = house });
        }
        if (self.focus == id) {
            // The focus stays on the dead person so the host can read the end
            // of life record before choosing what happens next.
        }
        self.publish(.{ .kind = .died, .person = id, .minute = minute, .detail = @intFromEnum(cause) });
    }

    /// Applies one action and records it, which is half of what a replay needs.
    pub fn act(self: *World, person: Id, action: Action) Error!void {
        const idx = self.people.resolve(person) orelse return Error.NoSuchPerson;
        if (self.people.state[idx] != .alive) return Error.NotPermitted;
        if (self.input_len >= self.config.input_log) return Error.InputLogFull;

        self.input[self.input_len] = .{ .tick = self.clock.tick, .person = person, .action = action };
        self.input_len += 1;

        const v = self.people.needVecMut(idx);
        const t = self.people.traitVec(idx);
        const span = action.kind.minutes();
        // Doing a thing costs its own span of decay before it pays out, so an
        // eight hour shift is eight hours of wear and then the wage.
        needs_mod.decayMinutes(v, t, action.kind.exertion(), span);

        switch (action.kind) {
            .sleep => needs_mod.satisfy(v, .energy, fixed.fromBps(9000)),
            .eat => {
                needs_mod.satisfy(v, .hunger, fixed.fromBps(8500));
                needs_mod.satisfy(v, .comfort, fixed.fromBps(1500));
            },
            .wash => needs_mod.satisfy(v, .hygiene, fixed.fromBps(9500)),
            .relieve => needs_mod.satisfy(v, .bladder, fixed.one),
            .play => {
                needs_mod.satisfy(v, .stimulation, fixed.fromBps(6000));
                needs_mod.satisfy(v, .comfort, fixed.fromBps(2000));
            },
            .study => needs_mod.satisfy(v, .stimulation, fixed.fromBps(2500)),
            .exercise => {
                needs_mod.satisfy(v, .esteem, fixed.fromBps(2000));
                needs_mod.satisfy(v, .comfort, fixed.fromBps(1000));
            },
            .rest => needs_mod.satisfy(v, .energy, fixed.fromBps(3000)),
            .work_shift => needs_mod.satisfy(v, .esteem, fixed.fromBps(1500)),
            .talk, .help, .argue, .reconcile => {},
        }

        if (action.target != store_mod.nobody) try self.interact(person, idx, action);
    }

    fn interact(self: *World, person: Id, idx: u32, action: Action) Error!void {
        const other = action.target;
        if (self.people.resolve(other) == null) return Error.NoSuchPerson;
        const minute = self.clock.now;
        const warmth = traits_mod.get(self.people.traitVec(idx), .warmth);

        const existing = self.edges.get(&self.people, person, other, self.today());
        const kind: relation.Kind = if (existing) |e| e.kind else .acquaintance;

        const change: relation.Touch = switch (action.kind) {
            .talk => .{
                .closeness = fixed.fromBps(400) + fixed.mul(warmth, fixed.fromBps(400)),
                .affection = fixed.fromBps(150),
            },
            .help => blk: {
                // Helping somebody is seen by whoever shares a circle with
                // them. Which circle depends on who they are to the helper.
                const circle: reputation_mod.Circle = switch (kind) {
                    .family, .partner, .spouse, .ex => .family,
                    .coworker => .workplace,
                    .classmate => .school,
                    .neighbour => .neighbourhood,
                    else => .friends,
                };
                reputation_mod.witnessed(&self.standing[idx], circle, .kindness_seen, 3);
                break :blk .{
                    .closeness = fixed.fromBps(900),
                    .trust = fixed.fromBps(700),
                    .affection = fixed.fromBps(500),
                };
            },
            .argue => .{
                .closeness = -fixed.fromBps(200),
                .trust = -fixed.fromBps(900),
                .tension = fixed.fromBps(2500),
            },
            .reconcile => .{
                .closeness = fixed.fromBps(600),
                .trust = fixed.fromBps(500),
                .tension = -fixed.fromBps(3500),
            },
            .play => .{ .closeness = fixed.fromBps(600), .affection = fixed.fromBps(400) },
            else => .{ .closeness = fixed.fromBps(100) },
        };

        self.edges.touch(&self.people, person, other, kind, change, minute) catch |err| switch (err) {
            relation.Error.RomanceRefused => return Error.NotPermitted,
            relation.Error.EdgesFull => return Error.EdgesFull,
        };

        const episode_kind: memory.Kind = switch (action.kind) {
            .argue => .conflict,
            .reconcile => .reconciliation,
            .help => .help_given,
            .play, .talk => .routine,
            else => .routine,
        };
        const valence: Fx = switch (action.kind) {
            .argue => fixed.fromBps(2000),
            .reconcile => fixed.fromBps(7500),
            .help => fixed.fromBps(7000),
            else => fixed.fromBps(5500),
        };

        self.memories.remember(&self.people, person, .{
            .tick = self.clock.tick,
            .minute = minute,
            .subject = other,
            .place = action.place,
            .kind = episode_kind,
            .valence = valence,
            .detail = action.detail,
        }, self.config.seed) catch {};

        if (episode_kind != .routine) {
            // The other side remembers it too, from their own point of view.
            self.memories.remember(&self.people, other, .{
                .tick = self.clock.tick,
                .minute = minute,
                .subject = person,
                .place = action.place,
                .kind = if (episode_kind == .help_given) .help_received else episode_kind,
                .valence = valence,
                .detail = action.detail,
            }, self.config.seed) catch {};
            self.publish(.{
                .kind = .memory_formed,
                .person = person,
                .other = other,
                .minute = minute,
                .detail = @intFromEnum(episode_kind),
            });
        }
    }

    /// Records a decision with what else was available, which is what the
    /// What If list is built from.
    pub fn recordDecision(self: *World, person: Id, taken: u8, options: []const u32, detail: u32) Error!u32 {
        const idx = self.people.resolve(person) orelse return Error.NoSuchPerson;
        var record: timeline_mod.Record = .{
            .tick = self.clock.tick,
            .minute = self.clock.now,
            .person = person,
            .kind = .decision,
            .stage = self.people.stage[idx],
            .age_years = @intCast(@min(aging.ageYears(self.people.born_minute[idx], self.clock.now), 1000)),
            .region = self.people.region[idx],
            .detail = detail,
            .taken = taken,
        };
        const n = @min(options.len, timeline_mod.max_options);
        record.option_count = @intCast(n);
        for (options[0..n], 0..) |option, i| record.options[i] = option;
        return self.records.append(record) catch return Error.TimelineFull;
    }

    pub fn sheet(self: *const World, person: Id) ?Sheet {
        const idx = self.people.resolve(person) orelse return null;
        var out: Sheet = .{
            .person = person,
            .alive = self.people.state[idx] == .alive,
            .stage = self.people.stage[idx],
            .age_years = @intCast(@min(aging.ageYears(self.people.born_minute[idx], self.clock.now), 1000)),
            .age_months = aging.ageMonths(self.people.born_minute[idx], self.clock.now),
            .sex = self.people.sex[idx],
            .region = self.people.region[idx],
            .household = self.people.household[idx],
            .given_name = self.people.given_name[idx],
            .family_name = self.people.family_name[idx],
            .mood = self.people.mood[idx],
            .stress = self.people.stress[idx],
            .chronic = self.people.chronic[idx],
            .milestones = self.people.milestones[idx],
            .death_cause = @enumFromInt(self.people.death_cause[idx]),
        };
        @memcpy(&out.traits, self.people.traitsOf(idx));
        @memcpy(&out.aptitudes, self.people.aptitudesOf(idx));
        @memcpy(&out.needs, self.people.needsOf(idx));
        out.needs_pressing = needs_mod.pressing(&out.needs);
        out.performance_penalty = needs_mod.performancePenalty(&out.needs);
        out.isolation = self.edges.isolation(&self.people, person, self.today());
        out.relationships = self.edges.degreeOf(&self.people, person);
        out.memories = self.memories.countOf(&self.people, person);
        return out;
    }

    pub fn summary(self: *const World, person: Id) timeline_mod.Summary {
        return timeline_mod.summarise(&self.records, &self.people, person, self.clock.now);
    }

    pub fn kinship(self: *const World, a: Id, b: Id) family.Kinship {
        return family.relation(&self.people, a, b);
    }
};

fn resourceShare(per_head_cents: u32) Fx {
    const ratio = @divTrunc(@as(i64, per_head_cents) * fixed.one, 100_000);
    return fixed.unit(@intCast(@min(ratio, @as(i64, fixed.one))));
}

/// Housing cost from the region's rent index and what the household earns. A
/// household never pays less than the region's floor, which is what makes a low
/// income in an expensive region the pressure it really is: the rent does not
/// care what you earn.
///
/// The national reference is a hundred and twenty thousand cents a month at a
/// rent index of one half, which stands in for a sourced figure per county.
fn housingCostFor(region_id: u16, income_cents: u32) u32 {
    const region = region_mod.byId(region_id);
    const floor: u32 = @intCast(@divTrunc(@as(i64, fixed.toBps(region.rent_index)) * 120_000, 5_000));
    const third: u32 = income_cents / 3;
    return @max(floor, third);
}

const testing = std.testing;

test "a world comes up, holds a life, and tears down clean" {
    var world = try World.create(testing.allocator, .{ .seed = 7, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();

    const child = try world.beginLife(.{});
    try testing.expect(world.people.isAlive(child));
    const card = world.sheet(child).?;
    try testing.expectEqual(Stage.birth, card.stage);
    try testing.expect(card.relationships >= 2);
    try testing.expect(card.household != household_mod.no_household);
}

test "a birth names its parents and the kinship reads both ways" {
    var world = try World.create(testing.allocator, .{ .seed = 11, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();

    const child = try world.beginLife(.{});
    const idx = world.people.resolve(child).?;
    const mother = world.people.mother[idx];
    try testing.expect(mother != store_mod.nobody);
    try testing.expectEqual(family.Kinship.parent, world.kinship(child, mother));
    try testing.expectEqual(family.Kinship.child, world.kinship(mother, child));
    try testing.expect(genetics.resemblance(&world.people, child, mother) > 0);
}

test "siblings know each other from birth" {
    var world = try World.create(testing.allocator, .{ .seed = 3, .people = 64, .edges = 256, .episodes = 512, .households = 16, .timeline = 512 });
    defer world.destroy();

    const first = try world.beginLife(.{});
    const idx = world.people.resolve(first).?;
    const second = try world.beginLife(.{
        .mother = world.people.mother[idx],
        .father = world.people.father[idx],
        .household = world.people.household[idx],
        .synthesise_parents = false,
    });

    try testing.expectEqual(family.Kinship.sibling, world.kinship(first, second));
    try testing.expect(world.edges.get(&world.people, first, second, world.today()) != null);
}

test "events ride a bounded ring that drops the oldest and says so" {
    var world = try World.create(testing.allocator, .{ .seed = 5, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256, .events = 4 });
    defer world.destroy();

    var i: u32 = 0;
    while (i < 10) : (i += 1) {
        world.publish(.{ .kind = .born, .detail = i });
    }
    var out: [8]Event = undefined;
    var dropped: u32 = 0;
    const n = world.drainEvents(&out, &dropped);
    try testing.expectEqual(@as(u32, 4), n);
    try testing.expectEqual(@as(u32, 6), dropped);
    try testing.expectEqual(@as(u32, 6), out[0].detail);
}

test "an action moves needs and records itself for replay" {
    var world = try World.create(testing.allocator, .{ .seed = 9, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const idx = world.people.resolve(person).?;

    needs_mod.set(world.people.needVecMut(idx), .hunger, fixed.fromBps(1000));
    try world.act(person, .{ .kind = .eat });
    try testing.expect(needs_mod.get(world.people.needVec(idx), .hunger) > fixed.fromBps(5000));
    try testing.expectEqual(@as(u32, 1), world.input_len);
    try testing.expectEqual(ActionKind.eat, world.input[0].action.kind);
}

test "an argument costs trust and both sides remember it" {
    var world = try World.create(testing.allocator, .{ .seed = 13, .people = 64, .edges = 256, .episodes = 512, .households = 16, .timeline = 512 });
    defer world.destroy();
    const first = try world.beginLife(.{});
    const idx = world.people.resolve(first).?;
    const second = try world.beginLife(.{
        .mother = world.people.mother[idx],
        .father = world.people.father[idx],
        .household = world.people.household[idx],
        .synthesise_parents = false,
    });

    const before = world.edges.get(&world.people, first, second, world.today()).?;
    try world.act(first, .{ .kind = .argue, .target = second, .detail = 42 });
    const after = world.edges.get(&world.people, first, second, world.today()).?;
    try testing.expect(after.trust < before.trust);
    try testing.expect(after.tension > before.tension);

    var it = world.memories.recall(&world.people, second, .{ .subject = first, .kind = .conflict }, world.clock.tick);
    try testing.expect(it.next() != null);
}

test "a decision records what else was on the table" {
    var world = try World.create(testing.allocator, .{ .seed = 17, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    _ = try world.recordDecision(person, 1, &[_]u32{ 10, 20, 30 }, 99);

    var out: [4]timeline_mod.Record = undefined;
    const n = world.records.branchPoints(person, &out);
    try testing.expectEqual(@as(usize, 1), n);
    try testing.expectEqual(@as(u8, 3), out[0].option_count);
    try testing.expectEqual(@as(u32, 20), out[0].options[1]);
    try testing.expectEqual(@as(u8, 1), out[0].taken);
}

test "advancing a year ages a child and reaches milestones" {
    var world = try World.create(testing.allocator, .{ .seed = 21, .people = 128, .edges = 512, .episodes = 1024, .households = 16, .timeline = 2048 });
    defer world.destroy();
    const child = try world.beginLife(.{});

    var day: u32 = 0;
    while (day < 800) : (day += 1) {
        _ = world.advance(calendar.minutes_per_day);
    }
    const card = world.sheet(child).?;
    try testing.expect(card.age_years >= 2);
    try testing.expect(card.milestones != 0);
    try testing.expect(aging.has(card.milestones, .first_steps));
}

test "a fine tick costs the people present and nothing for the rest" {
    var world = try World.create(testing.allocator, .{ .seed = 31, .people = 512, .edges = 2048, .episodes = 2048, .households = 128, .timeline = 2048 });
    defer world.destroy();

    const near = try world.beginLife(.{});
    var made: u32 = 0;
    while (made < 40) : (made += 1) {
        const far = try world.beginLife(.{});
        world.setDistance(far, 4);
        const idx = world.people.resolve(far).?;
        world.setDistance(world.people.mother[idx], 4);
        world.setDistance(world.people.father[idx], 4);
    }

    const report = world.advance(60);
    // Only the first family is present, so the fine pass touched three people
    // whatever else exists in the world.
    try testing.expectEqual(@as(u32, 3), report.fine_people);
    try testing.expect(world.people.live > 100);
    try testing.expect(world.people.isAlive(near));
}

test "the present list survives a death and a distance change" {
    var world = try World.create(testing.allocator, .{ .seed = 37, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();
    const person = try world.beginLife(.{});
    const before = world.present_len;

    world.setDistance(person, 7);
    try testing.expectEqual(before - 1, world.present_len);
    world.setDistance(person, 0);
    try testing.expectEqual(before, world.present_len);

    const idx = world.people.resolve(person).?;
    world.endLife(person, idx, .accident);
    try testing.expectEqual(before - 1, world.present_len);

    world.rebuildPresent();
    try testing.expectEqual(before - 1, world.present_len);
}

test "the cadence ladder moves on reported cost and publishes the change" {
    var world = try World.create(testing.allocator, .{ .seed = 29, .people = 32, .edges = 128, .episodes = 128, .households = 8, .timeline = 128, .step_budget_ns = 1000 });
    defer world.destroy();
    _ = try world.beginLife(.{});

    var i: u32 = 0;
    while (i < 4) : (i += 1) world.reportStep(5000);
    try testing.expect(world.clock.degrade != .none);

    var out: [16]Event = undefined;
    var dropped: u32 = 0;
    const n = world.drainEvents(&out, &dropped);
    var saw_degrade = false;
    for (out[0..n]) |event| {
        if (event.kind == .degraded) saw_degrade = true;
    }
    try testing.expect(saw_degrade);
}

test "a household in an expensive region carries a heavier burden" {
    var world = try World.create(testing.allocator, .{ .seed = 23, .people = 64, .edges = 256, .episodes = 256, .households = 16, .timeline = 256 });
    defer world.destroy();

    const urban = try world.beginLife(.{ .region = 0, .household_income_cents = 250_000 });
    const rural = try world.beginLife(.{ .region = 3, .household_income_cents = 250_000 });
    const urban_house = world.households.get(world.people.household[world.people.resolve(urban).?]).?;
    const rural_house = world.households.get(world.people.household[world.people.resolve(rural).?]).?;
    try testing.expect(urban_house.housingBurden() > rural_house.housingBurden());
}
