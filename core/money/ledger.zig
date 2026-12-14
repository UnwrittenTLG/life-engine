//! Double entry, integer cents, never a float. Every dollar comes from
//! somewhere and goes somewhere, and the player can see the book.
//!
//! Asset and expense balances are positive, liability and income balances are
//! negative, so the whole book sums to zero at every moment. A mismatch is a
//! hard error rather than a warning, because a money bug in this simulation is
//! a story bug.
const std = @import("std");
const fixed = @import("../fixed.zig");
const store_mod = @import("../person/store.zig");
const Fx = fixed.Fx;
const Store = store_mod.Store;
const Id = store_mod.Id;

pub const Cents = i64;

pub const Error = error{ Unbalanced, NoSuchAccount };

pub const Account = enum(u8) {
    // Assets, held positive.
    cash = 0,
    checking,
    savings,
    retirement,
    vehicle,
    home_equity,
    business_equity,

    // Liabilities, held negative while owed.
    credit_card,
    student_loan,
    auto_loan,
    mortgage,
    medical_debt,
    personal_debt,
    fines,

    // Income, held negative: money arriving credits here and debits an asset.
    wages,
    overtime,
    tips,
    commission,
    self_employment,
    benefits,
    gifts,
    inheritance,
    business_draw,

    // Expenses, held positive.
    rent_paid,
    mortgage_interest,
    utilities,
    food,
    transport,
    insurance,
    healthcare,
    childcare,
    tuition,
    debt_service,
    taxes,
    discretionary,
    business_cost,
    /// What it costs to be permitted to be somewhere: filing fees, renewals,
    /// and a lawyer. Money that buys nothing else.
    fees,

    pub const count: usize = 37;

    pub fn isAsset(a: Account) bool {
        return @intFromEnum(a) <= @intFromEnum(Account.business_equity);
    }

    pub fn isLiability(a: Account) bool {
        const i = @intFromEnum(a);
        return i >= @intFromEnum(Account.credit_card) and i <= @intFromEnum(Account.fines);
    }

    pub fn isIncome(a: Account) bool {
        const i = @intFromEnum(a);
        return i >= @intFromEnum(Account.wages) and i <= @intFromEnum(Account.business_draw);
    }

    pub fn isExpense(a: Account) bool {
        return @intFromEnum(a) >= @intFromEnum(Account.rent_paid);
    }

    pub fn label(a: Account) []const u8 {
        return switch (a) {
            .cash => "cash",
            .checking => "checking",
            .savings => "savings",
            .retirement => "retirement",
            .vehicle => "vehicle",
            .home_equity => "home equity",
            .business_equity => "business equity",
            .credit_card => "credit card",
            .student_loan => "student loan",
            .auto_loan => "auto loan",
            .mortgage => "mortgage",
            .medical_debt => "medical debt",
            .personal_debt => "personal debt",
            .fines => "fines",
            .wages => "wages",
            .overtime => "overtime",
            .tips => "tips",
            .commission => "commission",
            .self_employment => "self employment",
            .benefits => "benefits",
            .gifts => "gifts",
            .inheritance => "inheritance",
            .business_draw => "business draw",
            .rent_paid => "rent",
            .mortgage_interest => "mortgage interest",
            .utilities => "utilities",
            .food => "food",
            .transport => "transport",
            .insurance => "insurance",
            .healthcare => "healthcare",
            .childcare => "childcare",
            .tuition => "tuition",
            .debt_service => "debt service",
            .taxes => "taxes",
            .discretionary => "discretionary",
            .business_cost => "business cost",
            .fees => "fees",
        };
    }
};

/// The spending categories a budget view groups expenses into, so a host draws
/// one line per category rather than one per account.
pub const Category = enum(u8) {
    housing = 0,
    transport,
    food,
    utilities,
    healthcare,
    insurance,
    childcare,
    education,
    debt,
    taxes,
    other,

    pub const count: usize = 11;

    pub fn label(c: Category) []const u8 {
        return switch (c) {
            .housing => "housing",
            .transport => "transport",
            .food => "food",
            .utilities => "utilities",
            .healthcare => "healthcare",
            .insurance => "insurance",
            .childcare => "childcare",
            .education => "education",
            .debt => "debt",
            .taxes => "taxes",
            .other => "other",
        };
    }
};

fn categoryOf(a: Account) Category {
    return switch (a) {
        .rent_paid, .mortgage_interest => .housing,
        .transport => .transport,
        .food => .food,
        .utilities => .utilities,
        .healthcare => .healthcare,
        .insurance => .insurance,
        .childcare => .childcare,
        .tuition => .education,
        .debt_service => .debt,
        .taxes => .taxes,
        else => .other,
    };
}

/// A month's flows, kept beside the balances so a budget view is a read rather
/// than a walk of every posting ever made.
pub const Month = struct {
    income_cents: Cents = 0,
    expense_cents: Cents = 0,
    by_category: [Category.count]Cents = @splat(0),

    pub fn remaining(m: Month) Cents {
        return m.income_cents - m.expense_cents;
    }
};

pub const Book = struct {
    gpa: std.mem.Allocator,
    capacity: u32,
    /// Stride addressed by person index, one run per account.
    balances: []Cents,
    month: []Month,
    /// Cumulative lifetime flows, which is what a summary reads.
    lifetime_income: []Cents,
    lifetime_expense: []Cents,
    postings: u64 = 0,

    pub fn init(gpa: std.mem.Allocator, capacity: u32) !Book {
        var self: Book = .{
            .gpa = gpa,
            .capacity = capacity,
            .balances = undefined,
            .month = undefined,
            .lifetime_income = undefined,
            .lifetime_expense = undefined,
        };
        self.balances = try gpa.alloc(Cents, capacity * Account.count);
        errdefer gpa.free(self.balances);
        self.month = try gpa.alloc(Month, capacity);
        errdefer gpa.free(self.month);
        self.lifetime_income = try gpa.alloc(Cents, capacity);
        errdefer gpa.free(self.lifetime_income);
        self.lifetime_expense = try gpa.alloc(Cents, capacity);
        @memset(self.balances, 0);
        @memset(self.month, .{});
        @memset(self.lifetime_income, 0);
        @memset(self.lifetime_expense, 0);
        return self;
    }

    pub fn deinit(self: *Book) void {
        self.gpa.free(self.lifetime_expense);
        self.gpa.free(self.lifetime_income);
        self.gpa.free(self.month);
        self.gpa.free(self.balances);
        self.* = undefined;
    }

    pub fn accountsOf(self: *const Book, index: u32) []Cents {
        return self.balances[index * Account.count ..][0..Account.count];
    }

    pub fn balance(self: *const Book, index: u32, account: Account) Cents {
        return self.accountsOf(index)[@intFromEnum(account)];
    }

    /// One posting, two accounts, equal and opposite. Every movement of money
    /// in the engine goes through here.
    pub fn post(self: *Book, index: u32, debit: Account, credit: Account, cents: Cents) void {
        if (cents == 0) return;
        const accounts = self.accountsOf(index);
        accounts[@intFromEnum(debit)] += cents;
        accounts[@intFromEnum(credit)] -= cents;
        self.postings +%= 1;

        if (debit.isExpense()) {
            self.month[index].expense_cents += cents;
            self.month[index].by_category[@intFromEnum(categoryOf(debit))] += cents;
            self.lifetime_expense[index] += cents;
        }
        if (credit.isIncome()) {
            self.month[index].income_cents += cents;
            self.lifetime_income[index] += cents;
        }
    }

    /// Income arriving: an asset rises and an income account is credited.
    pub fn earn(self: *Book, index: u32, into: Account, source: Account, cents: Cents) void {
        std.debug.assert(source.isIncome());
        self.post(index, into, source, cents);
    }

    /// Money spent from an account that may not hold enough. Answers what was
    /// actually paid, so a caller can decide what happens to the shortfall
    /// rather than the book inventing credit.
    pub fn spend(self: *Book, index: u32, from: Account, expense: Account, cents: Cents) Cents {
        std.debug.assert(expense.isExpense());
        const available = @max(self.balance(index, from), 0);
        const paid = @min(available, cents);
        self.post(index, expense, from, paid);
        return paid;
    }

    /// Takes on debt: an asset rises and a liability deepens.
    pub fn borrow(self: *Book, index: u32, into: Account, liability: Account, cents: Cents) void {
        std.debug.assert(liability.isLiability());
        self.post(index, into, liability, cents);
    }

    /// Pays a liability down. Answers what was actually paid.
    pub fn repay(self: *Book, index: u32, from: Account, liability: Account, cents: Cents) Cents {
        std.debug.assert(liability.isLiability());
        const owed = -self.balance(index, liability);
        if (owed <= 0) return 0;
        const available = @max(self.balance(index, from), 0);
        const paid = @min(@min(available, owed), cents);
        if (paid <= 0) return 0;
        self.post(index, liability, from, paid);
        return paid;
    }

    /// Interest accruing deepens a liability and books the cost as an expense,
    /// which is why debt that is not serviced grows rather than sitting still.
    pub fn accrue(self: *Book, index: u32, liability: Account, cents: Cents) void {
        std.debug.assert(liability.isLiability());
        if (cents <= 0) return;
        self.post(index, .debt_service, liability, cents);
    }

    pub fn liquid(self: *const Book, index: u32) Cents {
        return self.balance(index, .cash) + self.balance(index, .checking) + self.balance(index, .savings);
    }

    pub fn totalDebt(self: *const Book, index: u32) Cents {
        var total: Cents = 0;
        const accounts = self.accountsOf(index);
        inline for (0..Account.count) |i| {
            const a: Account = @enumFromInt(i);
            if (a.isLiability()) total += -accounts[i];
        }
        return total;
    }

    pub fn netWorth(self: *const Book, index: u32) Cents {
        var total: Cents = 0;
        const accounts = self.accountsOf(index);
        inline for (0..Account.count) |i| {
            const a: Account = @enumFromInt(i);
            if (a.isAsset() or a.isLiability()) total += accounts[i];
        }
        return total;
    }

    /// The invariant, checked rather than trusted: every posting moved equal
    /// and opposite amounts, so the whole book sums to zero.
    pub fn balanced(self: *const Book, index: u32) bool {
        var total: Cents = 0;
        for (self.accountsOf(index)) |v| total += v;
        return total == 0;
    }

    pub fn closeMonth(self: *Book, index: u32) Month {
        const out = self.month[index];
        self.month[index] = .{};
        return out;
    }

    /// Starting capital. Booked against gifts so the book still sums to zero,
    /// but deliberately kept out of the month's flows: an opening balance is
    /// not this month's income and a budget view that said so would be lying.
    pub fn open(self: *Book, index: u32, cents: Cents) void {
        if (cents == 0) return;
        const accounts = self.accountsOf(index);
        accounts[@intFromEnum(Account.checking)] += cents;
        accounts[@intFromEnum(Account.gifts)] -= cents;
        self.postings +%= 1;
    }

    pub fn clear(self: *Book, index: u32) void {
        @memset(self.accountsOf(index), 0);
        self.month[index] = .{};
        self.lifetime_income[index] = 0;
        self.lifetime_expense[index] = 0;
    }
};

const testing = std.testing;

test "every posting keeps the book at zero" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();

    book.open(0, 250_000);
    try testing.expect(book.balanced(0));
    book.earn(0, .checking, .wages, 180_000);
    try testing.expect(book.balanced(0));
    _ = book.spend(0, .checking, .rent_paid, 120_000);
    try testing.expect(book.balanced(0));
    book.borrow(0, .vehicle, .auto_loan, 900_000);
    try testing.expect(book.balanced(0));
    _ = book.repay(0, .checking, .auto_loan, 20_000);
    try testing.expect(book.balanced(0));
    book.accrue(0, .auto_loan, 4_000);
    try testing.expect(book.balanced(0));
}

test "spending is capped by what is there and reports the shortfall" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 50_000);

    const paid = book.spend(0, .checking, .rent_paid, 120_000);
    try testing.expectEqual(@as(Cents, 50_000), paid);
    try testing.expectEqual(@as(Cents, 0), book.balance(0, .checking));
    try testing.expect(book.balanced(0));

    // Nothing left means nothing paid, and no invented credit.
    try testing.expectEqual(@as(Cents, 0), book.spend(0, .checking, .food, 10_000));
}

test "debt deepens, is repaid, and never overpays" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 500_000);
    book.borrow(0, .checking, .student_loan, 2_000_000);

    try testing.expectEqual(@as(Cents, 2_000_000), book.totalDebt(0));
    const paid = book.repay(0, .checking, .student_loan, 10_000_000);
    try testing.expectEqual(@as(Cents, 2_000_000), paid);
    try testing.expectEqual(@as(Cents, 0), book.totalDebt(0));
    try testing.expectEqual(@as(Cents, 0), book.repay(0, .checking, .student_loan, 1));
}

test "net worth counts assets against liabilities and ignores flows" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 300_000);
    book.borrow(0, .home_equity, .mortgage, 20_000_000);
    book.earn(0, .checking, .wages, 400_000);
    _ = book.spend(0, .checking, .food, 100_000);

    // The house and the mortgage cancel; the wage less the food is what is left.
    try testing.expectEqual(@as(Cents, 600_000), book.netWorth(0));
    try testing.expectEqual(@as(Cents, 600_000), book.liquid(0));
}

test "an opening balance is not counted as the month's income" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 500_000);
    try testing.expectEqual(@as(Cents, 0), book.month[0].income_cents);
    try testing.expectEqual(@as(Cents, 500_000), book.liquid(0));
    try testing.expect(book.balanced(0));
}

test "a month groups expenses by category and closes clean" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 500_000);
    book.earn(0, .checking, .wages, 300_000);
    _ = book.spend(0, .checking, .rent_paid, 120_000);
    _ = book.spend(0, .checking, .food, 35_000);
    _ = book.spend(0, .checking, .transport, 40_000);

    const month = book.closeMonth(0);
    try testing.expectEqual(@as(Cents, 300_000), month.income_cents);
    try testing.expectEqual(@as(Cents, 195_000), month.expense_cents);
    try testing.expectEqual(@as(Cents, 120_000), month.by_category[@intFromEnum(Category.housing)]);
    try testing.expectEqual(@as(Cents, 105_000), month.remaining());
    try testing.expectEqual(@as(Cents, 0), book.month[0].income_cents);
}

test "one person's book does not touch another's" {
    var book = try Book.init(testing.allocator, 4);
    defer book.deinit();
    book.open(0, 100_000);
    book.open(1, 900_000);
    try testing.expectEqual(@as(Cents, 100_000), book.liquid(0));
    try testing.expectEqual(@as(Cents, 900_000), book.liquid(1));
    try testing.expect(book.balanced(0) and book.balanced(1));
}

test "the account groups partition the accounts exactly" {
    inline for (0..Account.count) |i| {
        const a: Account = @enumFromInt(i);
        var groups: u32 = 0;
        if (a.isAsset()) groups += 1;
        if (a.isLiability()) groups += 1;
        if (a.isIncome()) groups += 1;
        if (a.isExpense()) groups += 1;
        try testing.expectEqual(@as(u32, 1), groups);
        try testing.expect(a.label().len > 0);
    }
}
