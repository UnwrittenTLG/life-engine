//! Occupations as data. One reusable system: adding a job is a table entry
//! plus, at most, one task kind. If adding a job needs engine work, the engine
//! is wrong.
//!
//! Duties, requirements and wage ranges follow the shape of the federal
//! occupational handbook and the occupational wage statistics. The figures
//! here are the engine's own defaults so a world comes up before any content
//! bundle is loaded; the loader replaces them with the sourced table and the
//! vintage travels with that bundle.
const std = @import("std");
const fixed = @import("../fixed.zig");
const traits_mod = @import("../person/traits.zig");
const credential_mod = @import("../school/credential.zig");
const ledger = @import("../money/ledger.zig");
const region_mod = @import("../population/region.zig");
const Fx = fixed.Fx;
const Cents = ledger.Cents;
const Credential = credential_mod.Credential;
const Licence = credential_mod.Licence;
const Aptitude = traits_mod.Aptitude;

/// Twenty one task kinds carry hundreds of occupations. An occupation's
/// identity comes from its task mix, its place, its people, its pay, its
/// schedule and its ladder, never from bespoke code.
pub const Task = enum(u8) {
    locate_and_retrieve = 0,
    transact,
    stock_and_face,
    clean_and_maintain,
    prepare_food,
    assist_a_person,
    inspect_and_diagnose,
    assemble_and_repair,
    operate_a_vehicle,
    document,
    advise_and_sell,
    instruct,
    treat,
    argue_a_case,
    build_software,
    create,
    supervise,
    respond,
    cultivate,
    perform,
    negotiate,

    pub const count: usize = 21;

    pub fn label(t: Task) []const u8 {
        return switch (t) {
            .locate_and_retrieve => "locate and retrieve",
            .transact => "transact",
            .stock_and_face => "stock and face",
            .clean_and_maintain => "clean and maintain",
            .prepare_food => "prepare food",
            .assist_a_person => "assist a person",
            .inspect_and_diagnose => "inspect and diagnose",
            .assemble_and_repair => "assemble and repair",
            .operate_a_vehicle => "operate a vehicle",
            .document => "document",
            .advise_and_sell => "advise and sell",
            .instruct => "instruct",
            .treat => "treat",
            .argue_a_case => "argue a case",
            .build_software => "build software",
            .create => "create",
            .supervise => "supervise",
            .respond => "respond",
            .cultivate => "cultivate",
            .perform => "perform",
            .negotiate => "negotiate",
        };
    }

    /// The aptitude the task reads, which is how a person's own make-up shows
    /// up in their performance at work.
    pub fn reads(t: Task) Aptitude {
        return switch (t) {
            .locate_and_retrieve, .stock_and_face => .spatial,
            .transact, .document => .quantitative,
            .clean_and_maintain, .prepare_food, .assemble_and_repair, .cultivate => .manual,
            .assist_a_person, .advise_and_sell, .negotiate => .social,
            .inspect_and_diagnose, .build_software, .treat => .quantitative,
            .instruct, .argue_a_case => .verbal,
            .operate_a_vehicle, .respond => .physical,
            .create, .perform => .artistic,
            .supervise => .social,
        };
    }

    /// How hard it is on the body over a shift.
    pub fn exertion(t: Task) Fx {
        return switch (t) {
            .document, .build_software, .advise_and_sell, .negotiate => fixed.fromBps(6000),
            .transact, .instruct, .argue_a_case, .create => fixed.fromBps(8000),
            .assist_a_person, .inspect_and_diagnose, .supervise, .treat, .operate_a_vehicle => fixed.fromBps(10000),
            .locate_and_retrieve, .prepare_food, .assemble_and_repair, .perform => fixed.fromBps(12500),
            .stock_and_face, .clean_and_maintain, .cultivate, .respond => fixed.fromBps(15000),
        };
    }
};

pub const Family = enum(u8) {
    retail = 0,
    hospitality,
    food,
    technology,
    medicine,
    allied_health,
    construction,
    trades,
    transportation,
    logistics,
    manufacturing,
    automotive,
    military,
    emergency,
    law_enforcement,
    corrections,
    legal,
    education,
    finance,
    insurance_real_estate,
    agriculture,
    entertainment,
    sport,
    digital,
    journalism,
    government,
    elected_office,
    entrepreneurship,
    science,
    nonprofit,
    informal,

    pub const count: usize = 31;

    pub fn label(f: Family) []const u8 {
        return switch (f) {
            .retail => "retail",
            .hospitality => "hospitality",
            .food => "food",
            .technology => "technology",
            .medicine => "medicine",
            .allied_health => "allied health",
            .construction => "construction",
            .trades => "trades",
            .transportation => "transportation",
            .logistics => "warehouse and logistics",
            .manufacturing => "manufacturing",
            .automotive => "automotive",
            .military => "military",
            .emergency => "emergency services",
            .law_enforcement => "law enforcement",
            .corrections => "corrections",
            .legal => "legal",
            .education => "education",
            .finance => "finance",
            .insurance_real_estate => "insurance and real estate",
            .agriculture => "agriculture",
            .entertainment => "entertainment",
            .sport => "sport",
            .digital => "digital",
            .journalism => "journalism",
            .government => "government",
            .elected_office => "elected office",
            .entrepreneurship => "entrepreneurship",
            .science => "science",
            .nonprofit => "clergy and nonprofit",
            .informal => "informal work",
        };
    }
};

/// How a wage is structured, which changes what a pay period actually brings.
pub const WageStructure = enum(u8) {
    hourly = 0,
    salary,
    tipped,
    commission,
    piece,
    self_employed,

    pub fn label(w: WageStructure) []const u8 {
        return switch (w) {
            .hourly => "hourly",
            .salary => "salary",
            .tipped => "tipped",
            .commission => "commission",
            .piece => "piece rate",
            .self_employed => "self employed",
        };
    }
};

pub const Shift = enum(u8) {
    day = 0,
    evening,
    overnight,
    rotating,
    on_call,
    split,

    pub fn label(s: Shift) []const u8 {
        return switch (s) {
            .day => "day",
            .evening => "evening",
            .overnight => "overnight",
            .rotating => "rotating",
            .on_call => "on call",
            .split => "split",
        };
    }

    /// The differential a shift pays, in basis points above base.
    pub fn differentialBps(s: Shift) i64 {
        return switch (s) {
            .day => 0,
            .evening => 700,
            .overnight => 1500,
            .rotating => 500,
            .on_call => 300,
            .split => 400,
        };
    }

    /// What it costs a person to live on it, which is why the overnight shift
    /// feels the way it does: the world is closed.
    pub fn socialCost(s: Shift) Fx {
        return switch (s) {
            .day => 0,
            .evening => fixed.fromBps(2500),
            .overnight => fixed.fromBps(6500),
            .rotating => fixed.fromBps(4500),
            .on_call => fixed.fromBps(3000),
            .split => fixed.fromBps(3500),
        };
    }
};

pub const no_occupation: u16 = 0;

pub const Occupation = struct {
    id: u16 = 0,
    title: []const u8 = "",
    family: Family = .retail,
    /// The federal classification, so a figure can be traced to its source.
    soc: []const u8 = "",
    credential: Credential = .none,
    licence: Licence = .none,
    /// Months of relevant experience before anybody will hire for it.
    experience_months: u16 = 0,
    /// The aptitude the role leans on hardest, beyond the task mix.
    key_aptitude: Aptitude = .social,
    minimum_age: u8 = 16,
    /// Whether a conviction closes this door, which is what makes reentry hard
    /// and why the routes around it are modelled.
    record_sensitive: bool = false,
    wage: WageStructure = .hourly,
    /// Cents per hour for an hourly role, or cents per year for a salary.
    base_wage_cents: Cents = 0,
    shift: Shift = .day,
    hours_per_week: u8 = 40,
    /// Up to four task kinds, which is enough to describe any real job.
    tasks: [4]Task = @splat(.assist_a_person),
    task_count: u8 = 1,
    /// Physical risk, which feeds the mortality hazard's exposure term.
    exposure: Fx = 0,
    injury_rate: Fx = 0,
    /// What the job offers beyond the wage.
    health_insurance: bool = false,
    retirement_match_bps: i64 = 0,
    paid_leave_days: u8 = 0,
    tuition_benefit: bool = false,
    discount_bps: i64 = 0,
    /// Where it leads and what it sits beside.
    next: [3]u16 = @splat(no_occupation),
    next_count: u8 = 0,
    lateral: [3]u16 = @splat(no_occupation),
    lateral_count: u8 = 0,
    /// How many people a holder of this role supervises, which is what makes a
    /// ladder a ladder rather than a wage increase.
    reports: u16 = 0,
    turnover_bps: i64 = 2000,
    customer_facing: bool = true,
    /// The top of its ladder. Stated rather than inferred, so a role with no
    /// onward move is a deliberate summit and not an oversight.
    terminal: bool = false,
};

fn t1(a: Task) [4]Task {
    return .{ a, a, a, a };
}

fn t2(a: Task, b: Task) [4]Task {
    return .{ a, b, a, a };
}

fn t3(a: Task, b: Task, c: Task) [4]Task {
    return .{ a, b, c, a };
}

/// The catalogue. One ladder per industry family plus the retail employer in
/// full, which is the vertical slice the whole career system was proved on.
/// Ids are stable: a saved game holds them.
pub const catalogue = [_]Occupation{
    // --- The fictional nationwide retailer, department by department.
    .{ .id = 1, .title = "digital shopper", .family = .retail, .soc = "41-2031", .base_wage_cents = 1_700, .tasks = t3(.locate_and_retrieve, .transact, .assist_a_person), .task_count = 3, .key_aptitude = .spatial, .discount_bps = 1000, .next = .{ 2, 15, 0 }, .next_count = 2, .lateral = .{ 3, 5, 0 }, .lateral_count = 2, .turnover_bps = 5500 },
    .{ .id = 2, .title = "digital coach", .family = .retail, .soc = "41-1011", .base_wage_cents = 2_300, .experience_months = 12, .tasks = t3(.supervise, .locate_and_retrieve, .document), .task_count = 3, .reports = 12, .health_insurance = true, .discount_bps = 1000, .next = .{ 16, 0, 0 }, .next_count = 1 },
    .{ .id = 3, .title = "cashier", .family = .retail, .soc = "41-2011", .base_wage_cents = 1_600, .tasks = t2(.transact, .assist_a_person), .task_count = 2, .key_aptitude = .social, .discount_bps = 1000, .next = .{ 4, 15, 0 }, .next_count = 2, .lateral = .{ 1, 5, 7 }, .lateral_count = 3, .turnover_bps = 6000 },
    .{ .id = 4, .title = "customer service desk", .family = .retail, .soc = "43-4051", .base_wage_cents = 1_850, .experience_months = 6, .tasks = t3(.assist_a_person, .transact, .document), .task_count = 3, .discount_bps = 1000, .next = .{ 15, 0, 0 }, .next_count = 1 },
    .{ .id = 5, .title = "cart attendant", .family = .retail, .soc = "53-7062", .base_wage_cents = 1_550, .tasks = t3(.clean_and_maintain, .locate_and_retrieve, .assist_a_person), .task_count = 3, .key_aptitude = .physical, .exposure = fixed.fromBps(2500), .injury_rate = fixed.fromBps(1200), .discount_bps = 1000, .lateral = .{ 6, 1, 0 }, .lateral_count = 2, .turnover_bps = 7000, .customer_facing = false },
    .{ .id = 6, .title = "overnight stocker", .family = .retail, .soc = "53-7065", .base_wage_cents = 1_900, .shift = .overnight, .tasks = t2(.stock_and_face, .locate_and_retrieve), .task_count = 2, .key_aptitude = .physical, .exposure = fixed.fromBps(2000), .injury_rate = fixed.fromBps(1500), .discount_bps = 1000, .next = .{ 7, 0, 0 }, .next_count = 1, .customer_facing = false, .turnover_bps = 5000 },
    .{ .id = 7, .title = "stocking coach", .family = .retail, .soc = "41-1011", .base_wage_cents = 2_400, .experience_months = 18, .shift = .overnight, .tasks = t3(.supervise, .stock_and_face, .document), .task_count = 3, .reports = 18, .health_insurance = true, .next = .{ 16, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 8, .title = "produce associate", .family = .retail, .soc = "41-2031", .base_wage_cents = 1_700, .tasks = t3(.stock_and_face, .inspect_and_diagnose, .prepare_food), .task_count = 3, .discount_bps = 1000, .lateral = .{ 9, 6, 0 }, .lateral_count = 2 },
    .{ .id = 9, .title = "bakery associate", .family = .retail, .soc = "51-3011", .base_wage_cents = 1_750, .shift = .evening, .tasks = t3(.prepare_food, .transact, .clean_and_maintain), .task_count = 3, .key_aptitude = .manual, .discount_bps = 1000, .next = .{ 15, 0, 0 }, .next_count = 1, .lateral = .{ 25, 0, 0 }, .lateral_count = 1 },
    .{ .id = 10, .title = "tire technician", .family = .retail, .soc = "49-3093", .base_wage_cents = 1_950, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .assist_a_person), .task_count = 3, .key_aptitude = .manual, .exposure = fixed.fromBps(4000), .injury_rate = fixed.fromBps(2500), .next = .{ 11, 0, 0 }, .next_count = 1, .lateral = .{ 40, 0, 0 }, .lateral_count = 1, .customer_facing = false },
    .{ .id = 11, .title = "service writer", .family = .retail, .soc = "43-4051", .base_wage_cents = 2_200, .experience_months = 12, .tasks = t3(.advise_and_sell, .document, .assist_a_person), .task_count = 3, .health_insurance = true, .next = .{ 75, 0, 0 }, .next_count = 1 },
    .{ .id = 12, .title = "electronics associate", .family = .retail, .soc = "41-2031", .base_wage_cents = 1_750, .tasks = t2(.advise_and_sell, .locate_and_retrieve), .task_count = 2, .discount_bps = 1000, .next = .{ 15, 0, 0 }, .next_count = 1, .lateral = .{ 3, 0, 0 }, .lateral_count = 1 },
    .{ .id = 13, .title = "pharmacy technician", .family = .retail, .soc = "29-2052", .credential = .certificate, .base_wage_cents = 2_100, .tasks = t3(.transact, .document, .assist_a_person), .task_count = 3, .health_insurance = true, .next = .{ 14, 0, 0 }, .next_count = 1 },
    .{ .id = 14, .title = "pharmacist", .family = .retail, .soc = "29-1051", .credential = .professional, .licence = .pharmacy, .experience_months = 0, .wage = .salary, .base_wage_cents = 13_600_000, .tasks = t3(.treat, .document, .supervise), .task_count = 3, .health_insurance = true, .retirement_match_bps = 400, .paid_leave_days = 20, .reports = 4, .terminal = true },
    .{ .id = 15, .title = "team lead", .family = .retail, .soc = "41-1011", .base_wage_cents = 2_200, .experience_months = 12, .tasks = t3(.supervise, .assist_a_person, .document), .task_count = 3, .reports = 8, .health_insurance = true, .tuition_benefit = true, .next = .{ 16, 0, 0 }, .next_count = 1 },
    .{ .id = 16, .title = "store lead", .family = .retail, .soc = "41-1011", .wage = .salary, .base_wage_cents = 6_500_000, .experience_months = 36, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 60, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 15, .tuition_benefit = true, .next = .{ 17, 0, 0 }, .next_count = 1 },
    .{ .id = 17, .title = "store manager", .family = .retail, .soc = "11-1021", .wage = .salary, .base_wage_cents = 12_800_000, .experience_months = 72, .tasks = t3(.supervise, .negotiate, .document), .task_count = 3, .reports = 300, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 20, .tuition_benefit = true, .next = .{ 18, 0, 0 }, .next_count = 1 },
    .{ .id = 18, .title = "market manager", .family = .retail, .soc = "11-1021", .wage = .salary, .base_wage_cents = 21_000_000, .experience_months = 120, .tasks = t3(.supervise, .negotiate, .document), .task_count = 3, .reports = 2400, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 25, .customer_facing = false, .terminal = true },

    // --- Hospitality and food.
    .{ .id = 20, .title = "busser", .family = .hospitality, .soc = "35-9011", .base_wage_cents = 1_400, .shift = .evening, .tasks = t2(.clean_and_maintain, .assist_a_person), .task_count = 2, .next = .{ 21, 0, 0 }, .next_count = 1, .turnover_bps = 7500 },
    .{ .id = 21, .title = "server", .family = .hospitality, .soc = "35-3031", .wage = .tipped, .base_wage_cents = 1_100, .shift = .evening, .tasks = t3(.assist_a_person, .transact, .advise_and_sell), .task_count = 3, .next = .{ 22, 23, 0 }, .next_count = 2 },
    .{ .id = 22, .title = "bartender", .family = .hospitality, .soc = "35-3011", .wage = .tipped, .base_wage_cents = 1_200, .shift = .evening, .tasks = t3(.prepare_food, .assist_a_person, .transact), .task_count = 3, .next = .{ 23, 0, 0 }, .next_count = 1, .lateral = .{ 21, 0, 0 }, .lateral_count = 1 },
    .{ .id = 23, .title = "shift lead", .family = .hospitality, .soc = "35-1012", .base_wage_cents = 2_000, .experience_months = 18, .tasks = t2(.supervise, .assist_a_person), .task_count = 2, .reports = 10, .next = .{ 24, 0, 0 }, .next_count = 1 },
    .{ .id = 24, .title = "general manager", .family = .hospitality, .soc = "11-9051", .wage = .salary, .base_wage_cents = 6_200_000, .experience_months = 60, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 45, .health_insurance = true, .paid_leave_days = 12, .terminal = true },
    .{ .id = 25, .title = "line cook", .family = .food, .soc = "35-2014", .base_wage_cents = 1_750, .shift = .evening, .tasks = t2(.prepare_food, .clean_and_maintain), .task_count = 2, .key_aptitude = .manual, .injury_rate = fixed.fromBps(2000), .next = .{ 26, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 26, .title = "sous chef", .family = .food, .soc = "35-1011", .base_wage_cents = 2_600, .experience_months = 36, .tasks = t3(.prepare_food, .supervise, .document), .task_count = 3, .reports = 8, .next = .{ 27, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 27, .title = "chef", .family = .food, .soc = "35-1011", .wage = .salary, .base_wage_cents = 6_000_000, .experience_months = 84, .tasks = t3(.prepare_food, .supervise, .create), .task_count = 3, .reports = 18, .health_insurance = true, .next = .{ 150, 0, 0 }, .next_count = 1, .customer_facing = false },

    // --- Technology.
    .{ .id = 30, .title = "support technician", .family = .technology, .soc = "15-1232", .credential = .certificate, .base_wage_cents = 2_400, .tasks = t3(.assist_a_person, .inspect_and_diagnose, .document), .task_count = 3, .key_aptitude = .quantitative, .health_insurance = true, .next = .{ 31, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 31, .title = "software engineer", .family = .technology, .soc = "15-1252", .credential = .bachelor, .wage = .salary, .base_wage_cents = 10_400_000, .tasks = t2(.build_software, .document), .task_count = 2, .key_aptitude = .quantitative, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 20, .next = .{ 32, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 32, .title = "senior engineer", .family = .technology, .soc = "15-1252", .credential = .bachelor, .experience_months = 48, .wage = .salary, .base_wage_cents = 15_600_000, .tasks = t3(.build_software, .instruct, .document), .task_count = 3, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 20, .next = .{ 33, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 33, .title = "engineering manager", .family = .technology, .soc = "11-3021", .credential = .bachelor, .experience_months = 96, .wage = .salary, .base_wage_cents = 19_800_000, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 9, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 25, .customer_facing = false, .terminal = true },

    // --- Medicine and allied health.
    .{ .id = 40, .title = "nursing aide", .family = .allied_health, .soc = "31-1131", .credential = .certificate, .base_wage_cents = 1_800, .shift = .rotating, .tasks = t3(.treat, .assist_a_person, .clean_and_maintain), .task_count = 3, .exposure = fixed.fromBps(3500), .injury_rate = fixed.fromBps(2800), .health_insurance = true, .next = .{ 41, 0, 0 }, .next_count = 1, .tuition_benefit = true },
    .{ .id = 41, .title = "registered nurse", .family = .medicine, .soc = "29-1141", .credential = .associate, .licence = .nursing, .wage = .salary, .base_wage_cents = 8_600_000, .shift = .rotating, .tasks = t3(.treat, .document, .assist_a_person), .task_count = 3, .exposure = fixed.fromBps(3000), .health_insurance = true, .retirement_match_bps = 500, .paid_leave_days = 20, .tuition_benefit = true, .next = .{ 42, 0, 0 }, .next_count = 1 },
    .{ .id = 42, .title = "nurse practitioner", .family = .medicine, .soc = "29-1171", .credential = .master, .licence = .nursing, .experience_months = 36, .wage = .salary, .base_wage_cents = 12_900_000, .tasks = t3(.treat, .document, .instruct), .task_count = 3, .health_insurance = true, .retirement_match_bps = 500, .paid_leave_days = 25, .next = .{ 43, 0, 0 }, .next_count = 1, .lateral = .{ 41, 0, 0 }, .lateral_count = 1 },
    .{ .id = 43, .title = "physician", .family = .medicine, .soc = "29-1210", .credential = .professional, .licence = .medical, .wage = .salary, .base_wage_cents = 23_900_000, .shift = .on_call, .tasks = t3(.treat, .inspect_and_diagnose, .document), .task_count = 3, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 25, .next = .{ 44, 0, 0 }, .next_count = 1 },
    .{ .id = 44, .title = "surgeon", .family = .medicine, .soc = "29-1248", .credential = .professional, .licence = .medical, .experience_months = 84, .wage = .salary, .base_wage_cents = 35_000_000, .shift = .on_call, .tasks = t3(.treat, .inspect_and_diagnose, .supervise), .task_count = 3, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 25, .terminal = true },
    .{ .id = 45, .title = "paramedic", .family = .emergency, .soc = "29-2043", .credential = .certificate, .base_wage_cents = 2_200, .shift = .rotating, .tasks = t3(.respond, .treat, .operate_a_vehicle), .task_count = 3, .exposure = fixed.fromBps(6000), .injury_rate = fixed.fromBps(4000), .health_insurance = true, .next = .{ 41, 0, 0 }, .next_count = 1 },

    // --- Construction and the trades.
    .{ .id = 50, .title = "construction labourer", .family = .construction, .soc = "47-2061", .base_wage_cents = 1_900, .tasks = t3(.assemble_and_repair, .clean_and_maintain, .operate_a_vehicle), .task_count = 3, .key_aptitude = .physical, .exposure = fixed.fromBps(7000), .injury_rate = fixed.fromBps(5000), .next = .{ 51, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 51, .title = "apprentice electrician", .family = .trades, .soc = "47-2111", .base_wage_cents = 2_100, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .document), .task_count = 3, .key_aptitude = .manual, .exposure = fixed.fromBps(6000), .injury_rate = fixed.fromBps(4000), .next = .{ 52, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 52, .title = "journeyman electrician", .family = .trades, .soc = "47-2111", .credential = .apprenticeship, .licence = .electrical, .experience_months = 48, .base_wage_cents = 3_400, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .advise_and_sell), .task_count = 3, .health_insurance = true, .next = .{ 53, 0, 0 }, .next_count = 1 },
    .{ .id = 53, .title = "electrical contractor", .family = .entrepreneurship, .soc = "47-1011", .credential = .apprenticeship, .licence = .electrical, .experience_months = 96, .wage = .self_employed, .base_wage_cents = 9_800_000, .tasks = t3(.supervise, .negotiate, .inspect_and_diagnose), .task_count = 3, .reports = 6, .terminal = true },
    .{ .id = 54, .title = "plumber", .family = .trades, .soc = "47-2152", .credential = .apprenticeship, .licence = .plumbing, .experience_months = 48, .base_wage_cents = 3_200, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .assist_a_person), .task_count = 3, .exposure = fixed.fromBps(5000), .health_insurance = true, .lateral = .{ 52, 55, 0 }, .lateral_count = 2 },
    .{ .id = 55, .title = "HVAC technician", .family = .trades, .soc = "49-9021", .credential = .certificate, .licence = .hvac, .base_wage_cents = 2_800, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .assist_a_person), .task_count = 3, .exposure = fixed.fromBps(5000), .health_insurance = true, .next = .{ 53, 0, 0 }, .next_count = 1, .lateral = .{ 54, 0, 0 }, .lateral_count = 1 },

    // --- Transportation and logistics.
    .{ .id = 60, .title = "delivery driver", .family = .transportation, .soc = "53-3033", .licence = .driving, .base_wage_cents = 2_000, .tasks = t3(.operate_a_vehicle, .locate_and_retrieve, .assist_a_person), .task_count = 3, .exposure = fixed.fromBps(4500), .injury_rate = fixed.fromBps(2500), .next = .{ 61, 0, 0 }, .next_count = 1 },
    .{ .id = 61, .title = "long haul driver", .family = .transportation, .soc = "53-3032", .licence = .commercial_driving, .experience_months = 12, .base_wage_cents = 2_900, .shift = .rotating, .tasks = t2(.operate_a_vehicle, .document), .task_count = 2, .exposure = fixed.fromBps(6000), .health_insurance = true, .next = .{ 62, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 62, .title = "owner operator", .family = .entrepreneurship, .soc = "53-3032", .licence = .commercial_driving, .experience_months = 36, .wage = .self_employed, .base_wage_cents = 8_200_000, .tasks = t3(.operate_a_vehicle, .negotiate, .document), .task_count = 3, .exposure = fixed.fromBps(6000), .customer_facing = false, .terminal = true },
    .{ .id = 63, .title = "warehouse associate", .family = .logistics, .soc = "53-7065", .base_wage_cents = 1_850, .shift = .rotating, .tasks = t3(.locate_and_retrieve, .stock_and_face, .operate_a_vehicle), .task_count = 3, .key_aptitude = .physical, .exposure = fixed.fromBps(4000), .injury_rate = fixed.fromBps(3500), .next = .{ 64, 0, 0 }, .next_count = 1, .customer_facing = false, .turnover_bps = 6500 },
    .{ .id = 64, .title = "warehouse supervisor", .family = .logistics, .soc = "53-1047", .experience_months = 24, .base_wage_cents = 2_700, .tasks = t3(.supervise, .document, .locate_and_retrieve), .task_count = 3, .reports = 25, .health_insurance = true, .next = .{ 65, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 65, .title = "operations manager", .family = .logistics, .soc = "11-3071", .credential = .bachelor, .experience_months = 60, .wage = .salary, .base_wage_cents = 9_900_000, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 120, .health_insurance = true, .retirement_match_bps = 500, .paid_leave_days = 18, .customer_facing = false, .terminal = true },

    // --- Manufacturing and automotive.
    .{ .id = 70, .title = "machine operator", .family = .manufacturing, .soc = "51-4081", .base_wage_cents = 2_000, .shift = .rotating, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .document), .task_count = 3, .key_aptitude = .manual, .exposure = fixed.fromBps(5500), .injury_rate = fixed.fromBps(3800), .health_insurance = true, .next = .{ 71, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 71, .title = "machinist", .family = .manufacturing, .soc = "51-4041", .credential = .certificate, .experience_months = 24, .base_wage_cents = 2_600, .tasks = t3(.assemble_and_repair, .inspect_and_diagnose, .document), .task_count = 3, .health_insurance = true, .next = .{ 72, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 72, .title = "plant supervisor", .family = .manufacturing, .soc = "51-1011", .experience_months = 60, .wage = .salary, .base_wage_cents = 7_600_000, .tasks = t2(.supervise, .document), .task_count = 2, .reports = 40, .health_insurance = true, .customer_facing = false, .next = .{ 65, 0, 0 }, .next_count = 1 },
    .{ .id = 73, .title = "automotive technician", .family = .automotive, .soc = "49-3023", .credential = .certificate, .base_wage_cents = 2_400, .tasks = t3(.inspect_and_diagnose, .assemble_and_repair, .advise_and_sell), .task_count = 3, .key_aptitude = .manual, .exposure = fixed.fromBps(4500), .injury_rate = fixed.fromBps(3000), .health_insurance = true, .next = .{ 74, 0, 0 }, .next_count = 1 },
    .{ .id = 74, .title = "master technician", .family = .automotive, .soc = "49-3023", .credential = .certificate, .experience_months = 60, .base_wage_cents = 3_600, .tasks = t3(.inspect_and_diagnose, .assemble_and_repair, .instruct), .task_count = 3, .health_insurance = true, .next = .{ 75, 0, 0 }, .next_count = 1 },
    .{ .id = 75, .title = "service manager", .family = .automotive, .soc = "11-9199", .experience_months = 84, .wage = .salary, .base_wage_cents = 7_200_000, .tasks = t3(.supervise, .advise_and_sell, .document), .task_count = 3, .reports = 12, .health_insurance = true, .next = .{ 150, 0, 0 }, .next_count = 1 },

    // --- Public service.
    .{ .id = 80, .title = "enlisted service member", .family = .military, .soc = "55-3010", .minimum_age = 17, .base_wage_cents = 1_600, .shift = .rotating, .tasks = t3(.respond, .operate_a_vehicle, .document), .task_count = 3, .exposure = fixed.fromBps(7500), .injury_rate = fixed.fromBps(4500), .health_insurance = true, .paid_leave_days = 30, .tuition_benefit = true, .next = .{ 81, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 81, .title = "non commissioned officer", .family = .military, .soc = "55-2010", .experience_months = 48, .base_wage_cents = 2_400, .shift = .rotating, .tasks = t3(.supervise, .instruct, .respond), .task_count = 3, .reports = 10, .exposure = fixed.fromBps(6500), .health_insurance = true, .paid_leave_days = 30, .tuition_benefit = true, .customer_facing = false, .terminal = true },
    .{ .id = 82, .title = "police officer", .family = .law_enforcement, .soc = "33-3051", .credential = .high_school, .experience_months = 0, .base_wage_cents = 2_900, .shift = .rotating, .record_sensitive = true, .tasks = t3(.respond, .document, .assist_a_person), .task_count = 3, .exposure = fixed.fromBps(7000), .injury_rate = fixed.fromBps(4000), .health_insurance = true, .retirement_match_bps = 800, .paid_leave_days = 15, .next = .{ 83, 0, 0 }, .next_count = 1 },
    .{ .id = 83, .title = "detective", .family = .law_enforcement, .soc = "33-3021", .experience_months = 60, .base_wage_cents = 3_700, .record_sensitive = true, .tasks = t3(.inspect_and_diagnose, .document, .argue_a_case), .task_count = 3, .health_insurance = true, .retirement_match_bps = 800, .next = .{ 86, 0, 0 }, .next_count = 1 },
    .{ .id = 84, .title = "firefighter", .family = .emergency, .soc = "33-2011", .credential = .certificate, .base_wage_cents = 2_600, .shift = .rotating, .tasks = t3(.respond, .treat, .clean_and_maintain), .task_count = 3, .exposure = fixed.fromBps(8000), .injury_rate = fixed.fromBps(5500), .health_insurance = true, .retirement_match_bps = 800, .paid_leave_days = 15, .lateral = .{ 45, 0, 0 }, .lateral_count = 1 },
    .{ .id = 86, .title = "police chief", .family = .law_enforcement, .soc = "11-9199", .credential = .bachelor, .experience_months = 144, .wage = .salary, .base_wage_cents = 11_900_000, .record_sensitive = true, .tasks = t3(.supervise, .negotiate, .document), .task_count = 3, .reports = 120, .health_insurance = true, .retirement_match_bps = 800, .paid_leave_days = 25, .terminal = true },
    .{ .id = 85, .title = "corrections officer", .family = .corrections, .soc = "33-3012", .credential = .high_school, .base_wage_cents = 2_400, .shift = .rotating, .record_sensitive = true, .tasks = t3(.supervise, .respond, .document), .task_count = 3, .exposure = fixed.fromBps(6500), .injury_rate = fixed.fromBps(4200), .health_insurance = true, .customer_facing = false, .lateral = .{ 82, 0, 0 }, .lateral_count = 1 },

    // --- Legal, education, finance.
    .{ .id = 90, .title = "paralegal", .family = .legal, .soc = "23-2011", .credential = .associate, .base_wage_cents = 2_700, .tasks = t3(.document, .argue_a_case, .assist_a_person), .task_count = 3, .key_aptitude = .verbal, .health_insurance = true, .next = .{ 91, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 91, .title = "attorney", .family = .legal, .soc = "23-1011", .credential = .professional, .licence = .legal, .wage = .salary, .base_wage_cents = 14_500_000, .tasks = t3(.argue_a_case, .document, .negotiate), .task_count = 3, .health_insurance = true, .retirement_match_bps = 500, .paid_leave_days = 20, .next = .{ 92, 93, 0 }, .next_count = 2 },
    .{ .id = 92, .title = "prosecutor", .family = .legal, .soc = "23-1011", .credential = .professional, .licence = .legal, .experience_months = 36, .wage = .salary, .base_wage_cents = 9_800_000, .tasks = t3(.argue_a_case, .document, .negotiate), .task_count = 3, .health_insurance = true, .next = .{ 94, 0, 0 }, .next_count = 1 },
    .{ .id = 93, .title = "public defender", .family = .legal, .soc = "23-1011", .credential = .professional, .licence = .legal, .experience_months = 24, .wage = .salary, .base_wage_cents = 8_400_000, .tasks = t3(.argue_a_case, .document, .assist_a_person), .task_count = 3, .health_insurance = true, .next = .{ 94, 0, 0 }, .next_count = 1 },
    .{ .id = 94, .title = "judge", .family = .legal, .soc = "23-1023", .credential = .professional, .licence = .legal, .experience_months = 144, .wage = .salary, .base_wage_cents = 17_500_000, .tasks = t3(.argue_a_case, .document, .supervise), .task_count = 3, .health_insurance = true, .retirement_match_bps = 800, .paid_leave_days = 25, .terminal = true },
    .{ .id = 95, .title = "teaching aide", .family = .education, .soc = "25-9045", .credential = .high_school, .base_wage_cents = 1_700, .tasks = t3(.assist_a_person, .instruct, .clean_and_maintain), .task_count = 3, .paid_leave_days = 10, .tuition_benefit = true, .next = .{ 96, 0, 0 }, .next_count = 1 },
    .{ .id = 96, .title = "teacher", .family = .education, .soc = "25-2021", .credential = .bachelor, .licence = .teaching, .wage = .salary, .base_wage_cents = 6_400_000, .tasks = t3(.instruct, .document, .assist_a_person), .task_count = 3, .key_aptitude = .verbal, .health_insurance = true, .retirement_match_bps = 700, .paid_leave_days = 12, .tuition_benefit = true, .next = .{ 97, 0, 0 }, .next_count = 1 },
    .{ .id = 97, .title = "principal", .family = .education, .soc = "11-9032", .credential = .master, .licence = .teaching, .experience_months = 84, .wage = .salary, .base_wage_cents = 10_300_000, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 60, .health_insurance = true, .retirement_match_bps = 700, .paid_leave_days = 20, .terminal = true },
    .{ .id = 98, .title = "bank teller", .family = .finance, .soc = "43-3071", .credential = .high_school, .base_wage_cents = 1_800, .record_sensitive = true, .tasks = t3(.transact, .assist_a_person, .document), .task_count = 3, .health_insurance = true, .next = .{ 99, 0, 0 }, .next_count = 1 },
    .{ .id = 99, .title = "personal banker", .family = .finance, .soc = "13-2072", .credential = .bachelor, .experience_months = 24, .base_wage_cents = 2_600, .record_sensitive = true, .tasks = t3(.advise_and_sell, .document, .assist_a_person), .task_count = 3, .health_insurance = true, .next = .{ 100, 0, 0 }, .next_count = 1 },
    .{ .id = 100, .title = "accountant", .family = .finance, .soc = "13-2011", .credential = .bachelor, .licence = .accounting, .wage = .salary, .base_wage_cents = 7_900_000, .tasks = t2(.document, .inspect_and_diagnose), .task_count = 2, .key_aptitude = .quantitative, .health_insurance = true, .retirement_match_bps = 500, .paid_leave_days = 18, .next = .{ 101, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 101, .title = "controller", .family = .finance, .soc = "11-3031", .credential = .bachelor, .licence = .accounting, .experience_months = 96, .wage = .salary, .base_wage_cents = 14_800_000, .tasks = t3(.document, .supervise, .negotiate), .task_count = 3, .reports = 8, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 22, .customer_facing = false, .terminal = true },

    // --- The rest of the families, one representative ladder each.
    .{ .id = 110, .title = "insurance agent", .family = .insurance_real_estate, .soc = "41-3021", .credential = .high_school, .licence = .insurance, .wage = .commission, .base_wage_cents = 5_600_000, .tasks = t3(.advise_and_sell, .document, .negotiate), .task_count = 3, .next = .{ 150, 0, 0 }, .next_count = 1, .lateral = .{ 111, 0, 0 }, .lateral_count = 1 },
    .{ .id = 111, .title = "real estate agent", .family = .insurance_real_estate, .soc = "41-9022", .credential = .high_school, .licence = .real_estate, .wage = .commission, .base_wage_cents = 5_900_000, .tasks = t3(.advise_and_sell, .negotiate, .document), .task_count = 3, .next = .{ 150, 0, 0 }, .next_count = 1, .lateral = .{ 110, 0, 0 }, .lateral_count = 1 },
    .{ .id = 112, .title = "farm hand", .family = .agriculture, .soc = "45-2092", .base_wage_cents = 1_600, .tasks = t3(.cultivate, .operate_a_vehicle, .clean_and_maintain), .task_count = 3, .key_aptitude = .physical, .exposure = fixed.fromBps(7000), .injury_rate = fixed.fromBps(5000), .next = .{ 113, 0, 0 }, .next_count = 1, .customer_facing = false },
    .{ .id = 113, .title = "farm manager", .family = .agriculture, .soc = "11-9013", .experience_months = 60, .wage = .self_employed, .base_wage_cents = 7_500_000, .tasks = t3(.cultivate, .supervise, .negotiate), .task_count = 3, .reports = 8, .exposure = fixed.fromBps(5000), .customer_facing = false, .terminal = true },
    .{ .id = 114, .title = "musician", .family = .entertainment, .soc = "27-2042", .wage = .self_employed, .base_wage_cents = 3_200_000, .shift = .evening, .tasks = t3(.perform, .create, .negotiate), .task_count = 3, .key_aptitude = .artistic, .turnover_bps = 4000, .lateral = .{ 115, 118, 0 }, .lateral_count = 2 },
    .{ .id = 115, .title = "actor", .family = .entertainment, .soc = "27-2011", .wage = .self_employed, .base_wage_cents = 3_000_000, .tasks = t3(.perform, .create, .negotiate), .task_count = 3, .key_aptitude = .artistic, .turnover_bps = 4500, .lateral = .{ 114, 118, 0 }, .lateral_count = 2 },
    .{ .id = 116, .title = "athlete", .family = .sport, .soc = "27-2021", .wage = .salary, .base_wage_cents = 7_000_000, .minimum_age = 18, .tasks = t2(.perform, .instruct), .task_count = 2, .key_aptitude = .physical, .injury_rate = fixed.fromBps(7000), .next = .{ 117, 0, 0 }, .next_count = 1 },
    .{ .id = 117, .title = "coach", .family = .sport, .soc = "27-2022", .credential = .bachelor, .experience_months = 36, .base_wage_cents = 2_800, .tasks = t3(.instruct, .supervise, .perform), .task_count = 3, .health_insurance = true, .lateral = .{ 95, 116, 0 }, .lateral_count = 2 },
    .{ .id = 118, .title = "content creator", .family = .digital, .soc = "27-3043", .wage = .self_employed, .base_wage_cents = 2_400_000, .tasks = t3(.create, .perform, .negotiate), .task_count = 3, .key_aptitude = .artistic, .turnover_bps = 5000, .minimum_age = 18, .lateral = .{ 114, 162, 0 }, .lateral_count = 2 },
    .{ .id = 119, .title = "reporter", .family = .journalism, .soc = "27-3023", .credential = .bachelor, .wage = .salary, .base_wage_cents = 5_700_000, .tasks = t3(.document, .argue_a_case, .create), .task_count = 3, .key_aptitude = .verbal, .health_insurance = true, .next = .{ 120, 0, 0 }, .next_count = 1 },
    .{ .id = 120, .title = "editor", .family = .journalism, .soc = "27-3041", .credential = .bachelor, .experience_months = 72, .wage = .salary, .base_wage_cents = 7_400_000, .tasks = t3(.document, .supervise, .create), .task_count = 3, .reports = 10, .health_insurance = true, .customer_facing = false, .terminal = true },
    .{ .id = 121, .title = "civil servant", .family = .government, .soc = "43-9061", .credential = .high_school, .base_wage_cents = 2_100, .tasks = t3(.document, .assist_a_person, .transact), .task_count = 3, .health_insurance = true, .retirement_match_bps = 700, .paid_leave_days = 20, .tuition_benefit = true, .next = .{ 122, 0, 0 }, .next_count = 1 },
    .{ .id = 122, .title = "agency manager", .family = .government, .soc = "11-1021", .credential = .bachelor, .experience_months = 84, .wage = .salary, .base_wage_cents = 10_100_000, .tasks = t3(.supervise, .document, .negotiate), .task_count = 3, .reports = 35, .health_insurance = true, .retirement_match_bps = 700, .paid_leave_days = 25, .next = .{ 130, 0, 0 }, .next_count = 1 },
    .{ .id = 130, .title = "city council member", .family = .elected_office, .soc = "11-1031", .minimum_age = 18, .wage = .salary, .base_wage_cents = 3_000_000, .tasks = t3(.negotiate, .argue_a_case, .document), .task_count = 3, .next = .{ 131, 0, 0 }, .next_count = 1 },
    .{ .id = 131, .title = "mayor", .family = .elected_office, .soc = "11-1031", .minimum_age = 21, .experience_months = 48, .wage = .salary, .base_wage_cents = 9_000_000, .tasks = t3(.negotiate, .supervise, .argue_a_case), .task_count = 3, .reports = 200, .next = .{ 132, 0, 0 }, .next_count = 1 },
    .{ .id = 132, .title = "state legislator", .family = .elected_office, .soc = "11-1031", .minimum_age = 25, .experience_months = 48, .wage = .salary, .base_wage_cents = 4_500_000, .tasks = t3(.argue_a_case, .negotiate, .document), .task_count = 3, .next = .{ 133, 0, 0 }, .next_count = 1 },
    .{ .id = 133, .title = "governor", .family = .elected_office, .soc = "11-1031", .minimum_age = 30, .experience_months = 96, .wage = .salary, .base_wage_cents = 14_500_000, .tasks = t3(.negotiate, .supervise, .argue_a_case), .task_count = 3, .reports = 5000, .terminal = true },
    .{ .id = 140, .title = "research scientist", .family = .science, .soc = "19-1021", .credential = .doctorate, .wage = .salary, .base_wage_cents = 10_500_000, .tasks = t3(.inspect_and_diagnose, .document, .instruct), .task_count = 3, .key_aptitude = .quantitative, .health_insurance = true, .retirement_match_bps = 600, .paid_leave_days = 22, .customer_facing = false, .terminal = true },
    .{ .id = 141, .title = "nonprofit coordinator", .family = .nonprofit, .soc = "11-9151", .credential = .bachelor, .base_wage_cents = 2_200, .tasks = t3(.assist_a_person, .document, .negotiate), .task_count = 3, .health_insurance = true, .paid_leave_days = 15, .next = .{ 142, 0, 0 }, .next_count = 1 },
    .{ .id = 142, .title = "executive director", .family = .nonprofit, .soc = "11-1021", .credential = .bachelor, .experience_months = 96, .wage = .salary, .base_wage_cents = 8_600_000, .tasks = t3(.supervise, .negotiate, .document), .task_count = 3, .reports = 20, .health_insurance = true, .paid_leave_days = 20, .terminal = true },
    .{ .id = 150, .title = "small business owner", .family = .entrepreneurship, .soc = "11-1021", .minimum_age = 18, .wage = .self_employed, .base_wage_cents = 5_400_000, .tasks = t3(.supervise, .negotiate, .advise_and_sell), .task_count = 3, .reports = 4, .turnover_bps = 3000, .lateral = .{ 151, 0, 0 }, .lateral_count = 1 },
    .{ .id = 151, .title = "startup founder", .family = .entrepreneurship, .soc = "11-1011", .minimum_age = 18, .wage = .self_employed, .base_wage_cents = 4_000_000, .tasks = t3(.negotiate, .build_software, .supervise), .task_count = 3, .reports = 6, .turnover_bps = 4500, .lateral = .{ 150, 0, 0 }, .lateral_count = 1 },

    // --- Informal work, which most lives include and almost no simulation models.
    .{ .id = 160, .title = "day labourer", .family = .informal, .soc = "47-2061", .minimum_age = 16, .base_wage_cents = 1_500, .tasks = t2(.clean_and_maintain, .assemble_and_repair), .task_count = 2, .exposure = fixed.fromBps(6000), .injury_rate = fixed.fromBps(4500), .turnover_bps = 9000, .customer_facing = false, .next = .{ 50, 0, 0 }, .next_count = 1, .lateral = .{ 63, 0, 0 }, .lateral_count = 1 },
    .{ .id = 161, .title = "rideshare driver", .family = .informal, .soc = "53-3054", .licence = .driving, .minimum_age = 21, .wage = .piece, .base_wage_cents = 1_750, .shift = .rotating, .tasks = t2(.operate_a_vehicle, .assist_a_person), .task_count = 2, .exposure = fixed.fromBps(4000), .turnover_bps = 8000, .next = .{ 60, 0, 0 }, .next_count = 1, .lateral = .{ 162, 0, 0 }, .lateral_count = 1 },
    .{ .id = 162, .title = "freelancer", .family = .informal, .soc = "27-1024", .wage = .self_employed, .base_wage_cents = 3_600_000, .tasks = t3(.create, .negotiate, .document), .task_count = 3, .turnover_bps = 6000, .lateral = .{ 118, 0, 0 }, .lateral_count = 1 },
    .{ .id = 163, .title = "caregiver", .family = .informal, .soc = "39-9021", .base_wage_cents = 1_600, .tasks = t3(.assist_a_person, .treat, .clean_and_maintain), .task_count = 3, .exposure = fixed.fromBps(2500), .injury_rate = fixed.fromBps(2000), .turnover_bps = 7000, .next = .{ 40, 0, 0 }, .next_count = 1 },
};

pub fn byId(id: u16) ?Occupation {
    for (catalogue) |occupation| {
        if (occupation.id == id) return occupation;
    }
    return null;
}

/// Where a job leads. One occupation's ladder plus everything the catalogue
/// says sits beside it.
pub fn ladderFrom(id: u16, out: []u16) usize {
    const occupation = byId(id) orelse return 0;
    var n: usize = 0;
    for (occupation.next[0..occupation.next_count]) |next| {
        if (next != no_occupation and n < out.len) {
            out[n] = next;
            n += 1;
        }
    }
    for (occupation.lateral[0..occupation.lateral_count]) |side| {
        if (side != no_occupation and n < out.len) {
            out[n] = side;
            n += 1;
        }
    }
    return n;
}

/// What stands between a person and a role. Never an age ceiling, and never
/// experience in this exact job: transferable skill counts, which is what
/// makes a career change a supported path rather than a restart.
pub const Candidate = struct {
    age_years: u16 = 0,
    credential: credential_mod.Holdings = .{},
    /// Months of work experience of any kind.
    total_experience_months: u16 = 0,
    /// Months in this occupation's own family, which counts for more.
    family_experience_months: u16 = 0,
    key_aptitude: Fx = fixed.half,
    has_record: bool = false,
    region_id: u16 = 1,
};

pub const Gap = enum(u8) {
    none = 0,
    too_young,
    missing_credential,
    missing_licence,
    needs_experience,
    record_closes_it,

    pub fn label(g: Gap) []const u8 {
        return switch (g) {
            .none => "nothing in the way",
            .too_young => "too young for this role",
            .missing_credential => "the credential is not held",
            .missing_licence => "the licence is not held",
            .needs_experience => "more experience is needed",
            .record_closes_it => "a record closes this door",
        };
    }
};

/// Experience in the same family counts fully; experience anywhere else counts
/// at half, because the social and organisational skill a retail decade gives
/// somebody is real and the simulation gives them credit for it.
pub fn effectiveExperience(candidate: Candidate) u16 {
    const other = candidate.total_experience_months -| candidate.family_experience_months;
    return candidate.family_experience_months + other / 2;
}

pub fn gapFor(occupation: Occupation, candidate: Candidate) Gap {
    if (candidate.age_years < occupation.minimum_age) return .too_young;
    if (!candidate.credential.credential.satisfies(occupation.credential)) return .missing_credential;
    if (occupation.licence != .none and !candidate.credential.hasLicence(occupation.licence)) return .missing_licence;
    if (effectiveExperience(candidate) < occupation.experience_months) return .needs_experience;
    if (occupation.record_sensitive and candidate.has_record) return .record_closes_it;
    return .none;
}

/// What the role pays this person, here, today. Region, credential,
/// experience, performance and the shift differential, in that order.
pub fn monthlyWageCents(
    occupation: Occupation,
    candidate: Candidate,
    performance: Fx,
    hours_per_week: u8,
) Cents {
    const region = region_mod.byId(candidate.region_id);
    // The region index is centred on a half, so a half pays the national rate.
    const region_bps: i64 = 5_000 + @as(i64, fixed.toBps(region.wage_index)) - 5_000;

    var base: Cents = switch (occupation.wage) {
        .salary, .self_employed, .commission => @divTrunc(occupation.base_wage_cents, 12),
        .hourly, .tipped, .piece => @divTrunc(occupation.base_wage_cents * @as(Cents, hours_per_week) * 52, 12),
    };

    base = @divTrunc(base * region_bps, 5_000);

    // The premium is for what a person holds beyond what the role asks for.
    // The role's own base wage already prices the credential it requires, so
    // applying the premium absolutely would charge for it twice.
    const held_bps: Cents = fixed.toBps(candidate.credential.credential.wagePremium());
    const required_bps: Cents = fixed.toBps(occupation.credential.wagePremium());
    if (required_bps > 0) {
        const relative = @divTrunc(held_bps * 10_000, required_bps);
        base = @divTrunc(base * @min(@max(relative, 8_000), 13_000), 10_000);
    }

    // Experience is an asset: a decade in the field is worth real money, which
    // is why a fifty year old is not simply a worse twenty year old.
    const years = @min(effectiveExperience(candidate) / 12, 30);
    base = @divTrunc(base * (10_000 + @as(Cents, years) * 180), 10_000);

    // Performance, centred so an average performer earns the base.
    const performance_term: Cents = 8_500 + @divTrunc(@as(Cents, fixed.toBps(performance)) * 3, 10);
    base = @divTrunc(base * performance_term, 10_000);

    base += @divTrunc(base * occupation.shift.differentialBps(), 10_000);
    return @max(base, 0);
}

/// The federal floor, which is what an hourly role may not pay below.
pub const federal_minimum_hourly_cents: Cents = 725;

pub fn hourlyFloorCents(region_id: u16) Cents {
    return switch (region_id) {
        0 => 1_700,
        1 => 1_500,
        2 => 1_100,
        else => federal_minimum_hourly_cents,
    };
}

const testing = std.testing;

test "every occupation in the catalogue is complete and uniquely numbered" {
    for (catalogue, 0..) |occupation, i| {
        try testing.expect(occupation.id != no_occupation);
        try testing.expect(occupation.title.len > 0);
        try testing.expect(occupation.soc.len > 0);
        try testing.expect(occupation.base_wage_cents > 0);
        try testing.expect(occupation.task_count >= 1 and occupation.task_count <= 4);
        for (catalogue[i + 1 ..]) |other| {
            try testing.expect(occupation.id != other.id);
        }
    }
}

test "every ladder step points at a real occupation" {
    for (catalogue) |occupation| {
        for (occupation.next[0..occupation.next_count]) |next| {
            try testing.expect(byId(next) != null);
        }
        for (occupation.lateral[0..occupation.lateral_count]) |side| {
            try testing.expect(byId(side) != null);
        }
    }
}

test "no occupation is a dead end unless it is the top of its ladder" {
    for (catalogue) |occupation| {
        var out: [8]u16 = undefined;
        const n = ladderFrom(occupation.id, &out);
        if (occupation.terminal) {
            // A summit earns the label: it supervises, it owns the business,
            // or it is the senior professional in its field.
            try testing.expect(occupation.reports > 0 or occupation.wage == .self_employed or
                occupation.credential == .professional or occupation.credential == .doctorate);
        } else {
            try testing.expect(n > 0);
        }
    }
}

test "every industry family appears in the catalogue" {
    inline for (0..Family.count) |i| {
        const family: Family = @enumFromInt(i);
        var found = false;
        for (catalogue) |occupation| {
            if (occupation.family == family) found = true;
        }
        try testing.expect(found);
        try testing.expect(family.label().len > 0);
    }
}

test "every task kind is used by something and reads an aptitude" {
    inline for (0..Task.count) |i| {
        const task: Task = @enumFromInt(i);
        var used = false;
        for (catalogue) |occupation| {
            for (occupation.tasks[0..occupation.task_count]) |t| {
                if (t == task) used = true;
            }
        }
        try testing.expect(used);
        try testing.expect(task.label().len > 0);
        try testing.expect(task.exertion() > 0);
        _ = task.reads();
    }
}

test "a gap is named rather than being a silent refusal" {
    const surgeon = byId(44).?;
    const child: Candidate = .{ .age_years = 12 };
    try testing.expectEqual(Gap.too_young, gapFor(surgeon, child));

    const adult: Candidate = .{ .age_years = 30 };
    try testing.expectEqual(Gap.missing_credential, gapFor(surgeon, adult));

    var qualified: Candidate = .{ .age_years = 40, .total_experience_months = 200, .family_experience_months = 200 };
    qualified.credential.award(.professional);
    try testing.expectEqual(Gap.missing_licence, gapFor(surgeon, qualified));
    qualified.credential.grantLicence(.medical);
    try testing.expectEqual(Gap.none, gapFor(surgeon, qualified));
}

test "no occupation names a maximum age" {
    // A sixty year old with the credential and the experience faces nothing in
    // the way anywhere in the catalogue. If that ever fails, the product's
    // central claim has failed with it.
    for (catalogue) |occupation| {
        var candidate: Candidate = .{ .age_years = 60, .total_experience_months = 480, .family_experience_months = 480 };
        candidate.credential.award(.professional);
        candidate.credential.award(.doctorate);
        if (occupation.licence != .none) candidate.credential.grantLicence(occupation.licence);
        try testing.expectEqual(Gap.none, gapFor(occupation, candidate));
    }
}

test "experience in another field counts at half rather than at nothing" {
    const retail_decade: Candidate = .{ .age_years = 40, .total_experience_months = 120, .family_experience_months = 0 };
    try testing.expectEqual(@as(u16, 60), effectiveExperience(retail_decade));

    const same_field: Candidate = .{ .age_years = 40, .total_experience_months = 120, .family_experience_months = 120 };
    try testing.expectEqual(@as(u16, 120), effectiveExperience(same_field));
}

test "a record closes a sensitive door and leaves the rest open" {
    const officer = byId(82).?;
    var candidate: Candidate = .{ .age_years = 30, .has_record = true, .total_experience_months = 24 };
    candidate.credential.award(.high_school);
    try testing.expectEqual(Gap.record_closes_it, gapFor(officer, candidate));

    // And the warehouse, the trades and informal work stay open, which is what
    // makes reentry possible at all.
    const warehouse = byId(63).?;
    try testing.expectEqual(Gap.none, gapFor(warehouse, candidate));
    const labourer = byId(160).?;
    try testing.expectEqual(Gap.none, gapFor(labourer, candidate));
}

test "wages rise with region, credential, experience and performance" {
    const cashier = byId(3).?;
    var plain: Candidate = .{ .age_years = 20, .region_id = 3 };
    plain.credential.award(.high_school);
    var urban = plain;
    urban.region_id = 0;

    const rural_pay = monthlyWageCents(cashier, plain, fixed.half, 40);
    const urban_pay = monthlyWageCents(cashier, urban, fixed.half, 40);
    try testing.expect(urban_pay > rural_pay);

    var experienced = urban;
    experienced.total_experience_months = 240;
    experienced.family_experience_months = 240;
    try testing.expect(monthlyWageCents(cashier, experienced, fixed.half, 40) > urban_pay);
    try testing.expect(monthlyWageCents(cashier, urban, fixed.one, 40) > urban_pay);

    // And part time pays less than full time for an hourly role.
    try testing.expect(monthlyWageCents(cashier, urban, fixed.half, 20) < urban_pay);
}

test "the overnight shift pays a differential and costs a social life" {
    const stocker = byId(6).?;
    const day_role = byId(3).?;
    try testing.expect(stocker.shift.differentialBps() > day_role.shift.differentialBps());
    try testing.expect(stocker.shift.socialCost() > day_role.shift.socialCost());
}

test "a retail career reaches management from the opening job" {
    // The arc the whole vertical slice was built to support: picked orders at
    // seventeen, running a market at forty.
    var current: u16 = 1;
    var steps: u32 = 0;
    var reached_management = false;
    while (steps < 10) : (steps += 1) {
        const occupation = byId(current) orelse break;
        if (occupation.reports > 100) {
            reached_management = true;
            break;
        }
        if (occupation.next_count == 0) break;
        current = occupation.next[0];
    }
    try testing.expect(reached_management);
}

test "the wage floor is at least the federal minimum everywhere" {
    var region: u16 = 0;
    while (region < 5) : (region += 1) {
        try testing.expect(hourlyFloorCents(region) >= federal_minimum_hourly_cents);
    }
}
