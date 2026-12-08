//! Migration runner. zorm is driver-agnostic: it talks to a database through
//! the `Executor` vtable, which a real backend (Cloudflare D1, libsqlite, ...)
//! implements. Applied migrations are tracked in a `__zorm_migrations` journal
//! table so `apply` is idempotent — re-running skips what's already done.
//!
//! A migration is a `tag` (its stable identity, e.g. "0001_init") plus the SQL
//! produced by `diff.generate`. The tag, not the SQL, decides whether a
//! migration has run, so editing already-applied SQL never silently re-runs it.

const std = @import("std");
const Dialect = @import("dialect.zig").Dialect;

pub const journal_table = "__zorm_migrations";

/// The statement that creates the journal table. PostgreSQL uses BIGINT so a
/// unix timestamp does not overflow in 2038.
pub fn createJournalSql(dialect: Dialect) []const u8 {
    return switch (dialect) {
        .sqlite => "CREATE TABLE IF NOT EXISTS \"" ++ journal_table ++ "\" (\n" ++
            "  \"tag\" TEXT PRIMARY KEY,\n" ++
            "  \"applied_at\" INTEGER NOT NULL\n" ++
            ");",
        .postgres => "CREATE TABLE IF NOT EXISTS \"" ++ journal_table ++ "\" (\n" ++
            "  \"tag\" TEXT PRIMARY KEY,\n" ++
            "  \"applied_at\" BIGINT NOT NULL\n" ++
            ");",
        .mysql, .mariadb => "CREATE TABLE IF NOT EXISTS `" ++ journal_table ++ "` (\n" ++
            "  `tag` TEXT PRIMARY KEY,\n" ++
            "  `applied_at` BIGINT NOT NULL\n" ++
            ");",
        // Oracle has no BIGINT. INTEGER is NUMBER(38), so a unix timestamp fits.
        // TEXT is not a type, and a CLOB cannot be a primary key.
        .oracle => "CREATE TABLE IF NOT EXISTS \"" ++ journal_table ++ "\" (\n" ++
            "  \"tag\" VARCHAR2(4000) PRIMARY KEY,\n" ++
            "  \"applied_at\" INTEGER NOT NULL\n" ++
            ");",
        .db2 => "CREATE TABLE IF NOT EXISTS \"" ++ journal_table ++ "\" (\n" ++
            "  \"tag\" VARCHAR(1000) PRIMARY KEY,\n" ++
            "  \"applied_at\" BIGINT NOT NULL\n" ++
            ");",
        .bigquery => "CREATE TABLE IF NOT EXISTS `" ++ journal_table ++ "` (\n" ++
            "  `tag` STRING NOT NULL,\n" ++
            "  `applied_at` INT64 NOT NULL,\n" ++
            "  PRIMARY KEY (`tag`) NOT ENFORCED\n" ++
            ");",
        .clickhouse => "CREATE TABLE IF NOT EXISTS `" ++ journal_table ++ "` (\n" ++
            "  `tag` String,\n" ++
            "  `applied_at` Int64\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `tag`;",
        .cosmos => "-- Cosmos DB has no SQL DDL. The migration journal is not created here.",
        .adx => ".create table " ++ journal_table ++ " (tag:string, applied_at:long)",
    };
}

pub const Migration = struct {
    tag: []const u8,
    up_sql: []const u8,
};

/// Backend interface. `applied_at` is passed in (scripts have no clock) so the
/// caller controls timestamps and runs stay reproducible.
pub const Executor = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        /// Execute one or more SQL statements with no bound parameters.
        exec: *const fn (ptr: *anyopaque, sql: []const u8) anyerror!void,
        /// Has a migration with this tag already been recorded?
        isApplied: *const fn (ptr: *anyopaque, tag: []const u8) anyerror!bool,
        /// Record a migration tag as applied at `applied_at` (unix seconds).
        markApplied: *const fn (ptr: *anyopaque, tag: []const u8, applied_at: i64) anyerror!void,
    };

    pub fn exec(self: Executor, sql: []const u8) !void {
        return self.vtable.exec(self.ptr, sql);
    }
    pub fn isApplied(self: Executor, tag: []const u8) !bool {
        return self.vtable.isApplied(self.ptr, tag);
    }
    pub fn markApplied(self: Executor, tag: []const u8, applied_at: i64) !void {
        return self.vtable.markApplied(self.ptr, tag, applied_at);
    }
};

pub const ApplyResult = struct {
    applied: usize,
    skipped: usize,
};

/// Apply every pending migration in order. Ensures the journal table exists,
/// skips migrations already recorded, and records each one it runs.
/// `now` is the unix-seconds timestamp recorded for newly applied migrations.
pub fn apply(executor: Executor, dialect: Dialect, migrations: []const Migration, now: i64) !ApplyResult {
    try executor.exec(createJournalSql(dialect));

    var result: ApplyResult = .{ .applied = 0, .skipped = 0 };
    for (migrations) |m| {
        if (try executor.isApplied(m.tag)) {
            result.skipped += 1;
            continue;
        }
        if (m.up_sql.len > 0) try executor.exec(m.up_sql);
        try executor.markApplied(m.tag, now);
        result.applied += 1;
    }
    return result;
}

// ---- MemoryExecutor --------------------------------------------------------
// A dependency-free Executor for tests and the demo. It records the SQL it was
// asked to run and keeps the journal in memory. A production driver would send
// `exec` to the database and implement isApplied/markApplied over the journal
// table with real queries.

pub const MemoryExecutor = struct {
    alloc: std.mem.Allocator,
    log: std.ArrayList([]const u8) = .empty,
    applied: std.ArrayList([]const u8) = .empty,

    pub fn init(alloc: std.mem.Allocator) MemoryExecutor {
        return .{ .alloc = alloc };
    }

    pub fn deinit(self: *MemoryExecutor) void {
        for (self.log.items) |s| self.alloc.free(s);
        for (self.applied.items) |s| self.alloc.free(s);
        self.log.deinit(self.alloc);
        self.applied.deinit(self.alloc);
    }

    pub fn executor(self: *MemoryExecutor) Executor {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable: Executor.VTable = .{
        .exec = execImpl,
        .isApplied = isAppliedImpl,
        .markApplied = markAppliedImpl,
    };

    fn execImpl(ptr: *anyopaque, sql: []const u8) anyerror!void {
        const self: *MemoryExecutor = @ptrCast(@alignCast(ptr));
        try self.log.append(self.alloc, try self.alloc.dupe(u8, sql));
    }

    fn isAppliedImpl(ptr: *anyopaque, tag: []const u8) anyerror!bool {
        const self: *MemoryExecutor = @ptrCast(@alignCast(ptr));
        for (self.applied.items) |t| {
            if (std.mem.eql(u8, t, tag)) return true;
        }
        return false;
    }

    fn markAppliedImpl(ptr: *anyopaque, tag: []const u8, applied_at: i64) anyerror!void {
        _ = applied_at;
        const self: *MemoryExecutor = @ptrCast(@alignCast(ptr));
        try self.applied.append(self.alloc, try self.alloc.dupe(u8, tag));
    }
};

// ---- tests -----------------------------------------------------------------

test "apply runs pending migrations and is idempotent" {
    const alloc = std.testing.allocator;
    var mem = MemoryExecutor.init(alloc);
    defer mem.deinit();

    const migrations = [_]Migration{
        .{ .tag = "0001_init", .up_sql = "CREATE TABLE \"users\" (\"id\" INTEGER PRIMARY KEY);" },
        .{ .tag = "0002_add_email", .up_sql = "ALTER TABLE \"users\" ADD COLUMN \"email\" TEXT;" },
    };

    const first = try apply(mem.executor(), .sqlite, &migrations, 1000);
    try std.testing.expectEqual(@as(usize, 2), first.applied);
    try std.testing.expectEqual(@as(usize, 0), first.skipped);

    // journal creation + 2 migration statements
    try std.testing.expectEqual(@as(usize, 3), mem.log.items.len);
    try std.testing.expectEqualStrings(createJournalSql(.sqlite), mem.log.items[0]);

    // Re-running applies nothing new.
    const second = try apply(mem.executor(), .sqlite, &migrations, 2000);
    try std.testing.expectEqual(@as(usize, 0), second.applied);
    try std.testing.expectEqual(@as(usize, 2), second.skipped);
}

test "an empty migration is recorded and does not execute SQL" {
    const alloc = std.testing.allocator;
    var mem = MemoryExecutor.init(alloc);
    defer mem.deinit();

    const migrations = [_]Migration{.{ .tag = "0001_empty", .up_sql = "" }};
    const report = try apply(mem.executor(), .sqlite, &migrations, 1000);
    try std.testing.expectEqual(@as(usize, 1), report.applied);
    try std.testing.expectEqual(@as(usize, 0), report.skipped);
    try std.testing.expectEqual(@as(usize, 1), mem.log.items.len);
    try std.testing.expectEqualStrings(createJournalSql(.sqlite), mem.log.items[0]);
    try std.testing.expectEqualStrings("0001_empty", mem.applied.items[0]);
}

test "apply picks up a newly added migration" {
    const alloc = std.testing.allocator;
    var mem = MemoryExecutor.init(alloc);
    defer mem.deinit();

    const v1 = [_]Migration{.{ .tag = "0001_init", .up_sql = "CREATE TABLE \"a\" (\"id\" INTEGER);" }};
    _ = try apply(mem.executor(), .sqlite, &v1, 1000);

    const v2 = [_]Migration{
        v1[0],
        .{ .tag = "0002_next", .up_sql = "CREATE TABLE \"b\" (\"id\" INTEGER);" },
    };
    const r = try apply(mem.executor(), .sqlite, &v2, 2000);
    try std.testing.expectEqual(@as(usize, 1), r.applied);
    try std.testing.expectEqual(@as(usize, 1), r.skipped);
}

test "postgres journal uses BIGINT and apply passes the dialect through" {
    const alloc = std.testing.allocator;
    try std.testing.expect(std.mem.indexOf(u8, createJournalSql(.postgres), "\"applied_at\" BIGINT NOT NULL") != null);
    try std.testing.expect(std.mem.indexOf(u8, createJournalSql(.sqlite), "\"applied_at\" INTEGER NOT NULL") != null);

    var mem = MemoryExecutor.init(alloc);
    defer mem.deinit();
    const migrations = [_]Migration{.{ .tag = "0001_init", .up_sql = "SELECT 1;" }};
    _ = try apply(mem.executor(), .postgres, &migrations, 1);
    try std.testing.expectEqualStrings(createJournalSql(.postgres), mem.log.items[0]);
}

test "mysql journal quotes with backticks and stores applied_at as BIGINT" {
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `__zorm_migrations` (\n" ++
            "  `tag` TEXT PRIMARY KEY,\n" ++
            "  `applied_at` BIGINT NOT NULL\n" ++
            ");",
        createJournalSql(.mysql),
    );
    try std.testing.expectEqualStrings(createJournalSql(.mysql), createJournalSql(.mariadb));
}

test "oracle journal uses VARCHAR2 and INTEGER" {
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS \"__zorm_migrations\" (\n" ++
            "  \"tag\" VARCHAR2(4000) PRIMARY KEY,\n" ++
            "  \"applied_at\" INTEGER NOT NULL\n" ++
            ");",
        createJournalSql(.oracle),
    );
}

test "clickhouse journal orders by the tag" {
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `__zorm_migrations` (\n" ++
            "  `tag` String,\n" ++
            "  `applied_at` Int64\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `tag`;",
        createJournalSql(.clickhouse),
    );
}

test "db2 journal uses VARCHAR and BIGINT" {
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS \"__zorm_migrations\" (\n" ++
            "  \"tag\" VARCHAR(1000) PRIMARY KEY,\n" ++
            "  \"applied_at\" BIGINT NOT NULL\n" ++
            ");",
        createJournalSql(.db2),
    );
}

test "bigquery journal uses STRING, INT64, and an unenforced key" {
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `__zorm_migrations` (\n" ++
            "  `tag` STRING NOT NULL,\n" ++
            "  `applied_at` INT64 NOT NULL,\n" ++
            "  PRIMARY KEY (`tag`) NOT ENFORCED\n" ++
            ");",
        createJournalSql(.bigquery),
    );
}

test "cosmos journal is a comment and adx journal is a management command" {
    try std.testing.expectEqualStrings(
        "-- Cosmos DB has no SQL DDL. The migration journal is not created here.",
        createJournalSql(.cosmos),
    );
    try std.testing.expectEqualStrings(
        ".create table __zorm_migrations (tag:string, applied_at:long)",
        createJournalSql(.adx),
    );
}
