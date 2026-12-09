//! Migration diff engine — compares two snapshots and emits the SQL that
//! migrates the database from `old` to `new`. This is zorm's own migration
//! generator: no external tool, just snapshot-to-snapshot diffing.
//!
//! Covered automatically:
//!   * created / dropped tables      -> CREATE TABLE / DROP TABLE
//!   * added / dropped columns       -> ALTER TABLE ADD/DROP COLUMN
//! Flagged for manual review:
//!   * a column whose type, constraints, or foreign key changed. SQLite cannot
//!     ALTER these in place; it needs the 12-step table rebuild, which is
//!     unsafe to generate blindly. The diff emits a clearly-marked `-- WARNING`
//!     so it surfaces in review rather than being silently dropped.

const std = @import("std");
const snapshot = @import("snapshot.zig");
const schema = @import("schema.zig");
const dialect_mod = @import("dialect.zig");

const Dialect = dialect_mod.Dialect;

const Snapshot = snapshot.Snapshot;
const TableSnap = snapshot.TableSnap;
const ColumnSnap = snapshot.ColumnSnap;
const IndexSnap = snapshot.IndexSnap;

fn findTable(snap: Snapshot, name: []const u8) ?TableSnap {
    for (snap.tables) |t| {
        if (std.mem.eql(u8, t.name, name)) return t;
    }
    return null;
}

fn findColumn(table: TableSnap, name: []const u8) ?ColumnSnap {
    for (table.columns) |c| {
        if (std.mem.eql(u8, c.name, name)) return c;
    }
    return null;
}

fn referenceChanged(a: ?snapshot.RefSnap, b: ?snapshot.RefSnap) bool {
    const left = a orelse return b != null;
    const right = b orelse return true;
    if (!std.mem.eql(u8, left.table, right.table)) return true;
    if (!std.mem.eql(u8, left.column, right.column)) return true;
    return !std.mem.eql(u8, left.on_delete, right.on_delete);
}

/// True if two columns differ in any way the diff engine can't ALTER directly.
fn columnChanged(a: ColumnSnap, b: ColumnSnap) bool {
    if (!std.mem.eql(u8, a.type, b.type)) return true;
    if (a.not_null != b.not_null) return true;
    if (a.primary_key != b.primary_key) return true;
    if (a.auto_increment != b.auto_increment) return true;
    if (a.unique != b.unique) return true;
    const ad = a.default orelse "";
    const bd = b.default orelse "";
    if (!std.mem.eql(u8, ad, bd)) return true;
    if (referenceChanged(a.references, b.references)) return true;
    return false;
}

fn renderColumnSnap(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, col: ColumnSnap) !void {
    try dialect_mod.writeColumn(dialect, buf, alloc, .{
        .name = col.name,
        .sql_type = schema.SqlType.fromDdl(col.type),
        .is_boolean = col.boolean,
        .not_null = col.not_null,
        .primary_key = col.primary_key,
        .auto_increment = col.auto_increment,
        .unique = col.unique,
        .default = col.default,
        .ref_table = if (col.references) |fk| fk.table else null,
        .ref_column = if (col.references) |fk| fk.column else "",
        .on_delete = if (col.references) |fk| fk.on_delete else "NO ACTION",
    });
}

fn writeChangedWarning(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, table: []const u8, column: []const u8) !void {
    switch (dialect) {
        .sqlite => try buf.print(
            alloc,
            "-- WARNING: column \"{s}\".\"{s}\" changed; SQLite needs a table rebuild — review manually.\n",
            .{ table, column },
        ),
        .postgres, .mysql, .mariadb, .oracle, .clickhouse, .db2, .bigquery, .cosmos, .adx => try buf.print(
            alloc,
            "-- WARNING: column \"{s}\".\"{s}\" changed; zorm does not alter existing columns — review manually.\n",
            .{ table, column },
        ),
    }
}

fn findIndex(snap: Snapshot, name: []const u8) ?IndexSnap {
    for (snap.indexes) |x| {
        if (std.mem.eql(u8, x.name, name)) return x;
    }
    return null;
}

/// True if two indexes with the same name differ in uniqueness or columns.
/// Unlike columns, an index can be safely rebuilt in place (DROP + CREATE).
fn indexChanged(a: IndexSnap, b: IndexSnap) bool {
    if (a.unique != b.unique) return true;
    if (a.columns.len != b.columns.len) return true;
    for (a.columns, b.columns) |ac, bc| {
        if (!std.mem.eql(u8, ac, bc)) return true;
    }
    return false;
}

fn createIndexSnap(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, idx: IndexSnap) !void {
    if (dialect == .cosmos or dialect == .adx) {
        try buf.print(alloc, "-- {s} has no CREATE INDEX.\n", .{if (dialect == .cosmos) "Cosmos DB" else "Azure Data Explorer"});
        return;
    }
    try buf.appendSlice(alloc, "CREATE ");
    if (idx.unique and dialect != .clickhouse and dialect != .bigquery) try buf.appendSlice(alloc, "UNIQUE ");
    try buf.appendSlice(alloc, "INDEX ");
    try dialect.writeIdent(buf, alloc, idx.name);
    try buf.appendSlice(alloc, " ON ");
    try dialect.writeIdent(buf, alloc, idx.table);
    try buf.appendSlice(alloc, " (");
    for (idx.columns, 0..) |c, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try dialect.writeIdent(buf, alloc, c);
    }
    try dialect.writeIndexTail(buf, alloc);
    try buf.append(alloc, '\n');
}

fn dropIndexSnap(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, idx: IndexSnap) !void {
    if (dialect == .cosmos or dialect == .adx) {
        try buf.print(alloc, "-- {s} has no DROP INDEX.\n", .{if (dialect == .cosmos) "Cosmos DB" else "Azure Data Explorer"});
        return;
    }
    try buf.appendSlice(alloc, "DROP INDEX ");
    try dialect.writeIdent(buf, alloc, idx.name);
    switch (dialect) {
        .sqlite, .postgres, .oracle, .db2 => {},
        .mysql, .mariadb, .clickhouse, .bigquery, .cosmos, .adx => {
            try buf.appendSlice(alloc, " ON ");
            try dialect.writeIdent(buf, alloc, idx.table);
        },
    }
    try buf.appendSlice(alloc, ";\n");
}

fn keysDiffer(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return true;
    for (a, b) |left, right| {
        if (!std.mem.eql(u8, left, right)) return true;
    }
    return false;
}

/// The new name at the first position that differs. When the lists differ
/// only by length, the first name of the longer list.
fn changedKeyColumn(old_key: []const []const u8, new_key: []const []const u8) []const u8 {
    const shared = @min(old_key.len, new_key.len);
    for (0..shared) |i| {
        if (!std.mem.eql(u8, old_key[i], new_key[i])) return new_key[i];
    }
    if (new_key.len > old_key.len) return new_key[0];
    return old_key[0];
}

fn columnMarkedKey(columns: []const ColumnSnap) bool {
    for (columns) |col| if (col.primary_key) return true;
    return false;
}

fn createTableSnap(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, table: TableSnap) !void {
    if (dialect == .cosmos) {
        try buf.print(alloc, "-- Cosmos DB has no SQL DDL. Container \"{s}\" is not created here.\n", .{table.name});
        return;
    }
    if (dialect == .adx) {
        try buf.appendSlice(alloc, ".create table ");
        try dialect.writeIdent(buf, alloc, table.name);
        try buf.appendSlice(alloc, " (");
        for (table.columns, 0..) |col, i| {
            if (i > 0) try buf.appendSlice(alloc, ", ");
            try renderColumnSnap(buf, alloc, dialect, col);
        }
        try buf.appendSlice(alloc, ")\n");
        return;
    }
    // A column that already says PRIMARY KEY is the key. ClickHouse then
    // orders by that column and does not repeat a table-level PRIMARY KEY.
    const emit_table_key = table.primary_key.len > 0 and !(dialect == .clickhouse and columnMarkedKey(table.columns));
    try buf.appendSlice(alloc, "CREATE TABLE ");
    try dialect.writeIdent(buf, alloc, table.name);
    try buf.appendSlice(alloc, " (\n");
    for (table.columns, 0..) |col, i| {
        try buf.appendSlice(alloc, "  ");
        try renderColumnSnap(buf, alloc, dialect, col);
        if (i + 1 < table.columns.len or emit_table_key) try buf.appendSlice(alloc, ",");
        try buf.append(alloc, '\n');
    }
    if (emit_table_key) {
        try buf.appendSlice(alloc, "  PRIMARY KEY (");
        for (table.primary_key, 0..) |name, i| {
            if (i > 0) try buf.appendSlice(alloc, ", ");
            try dialect.writeIdent(buf, alloc, name);
        }
        try buf.appendSlice(alloc, ")");
        if (dialect == .bigquery) try buf.appendSlice(alloc, " NOT ENFORCED");
        try buf.append(alloc, '\n');
    }
    var column_order: std.ArrayList([]const u8) = .empty;
    defer column_order.deinit(alloc);
    if ((dialect == .clickhouse or dialect == .bigquery) and table.primary_key.len == 0) {
        for (table.columns) |col| if (col.primary_key) try column_order.append(alloc, col.name);
    }
    const order = if (dialect == .bigquery and emit_table_key) &.{ } else if (table.primary_key.len > 0) table.primary_key else column_order.items;
    try dialect.writeCreateTableEnd(buf, alloc, order, true);
}

/// Generate the migration SQL from `old` to `new`. Returns an empty string
/// when the snapshots are equivalent. Caller owns the result.
pub fn generate(alloc: std.mem.Allocator, old: Snapshot, new: Snapshot, dialect: Dialect) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    // Dropped tables.
    for (old.tables) |ot| {
        if (findTable(new, ot.name) == null) {
            if (dialect == .cosmos) {
                try buf.print(alloc, "-- Cosmos DB has no SQL DDL. Container \"{s}\" is not dropped here.\n", .{ot.name});
            } else if (dialect == .adx) {
                try buf.appendSlice(alloc, ".drop table ");
                try dialect.writeIdent(&buf, alloc, ot.name);
                try buf.append(alloc, '\n');
            } else {
                try buf.appendSlice(alloc, "DROP TABLE ");
                try dialect.writeIdent(&buf, alloc, ot.name);
                try buf.appendSlice(alloc, ";\n");
            }
        }
    }

    for (new.tables) |nt| {
        const maybe_old = findTable(old, nt.name);
        if (maybe_old == null) {
            // New table.
            try createTableSnap(&buf, alloc, dialect, nt);
            continue;
        }
        const ot = maybe_old.?;

        if (keysDiffer(ot.primary_key, nt.primary_key)) {
            try writeChangedWarning(&buf, alloc, dialect, nt.name, changedKeyColumn(ot.primary_key, nt.primary_key));
        }

        // Added / changed columns.
        for (nt.columns) |nc| {
            const oc = findColumn(ot, nc.name);
            if (oc == null) {
                if (dialect == .cosmos or dialect == .adx) {
                    try buf.print(alloc, "-- {s} column \"{s}\".\"{s}\" is not added here — review manually.\n", .{
                        if (dialect == .cosmos) "Cosmos DB" else "Azure Data Explorer",
                        nt.name,
                        nc.name,
                    });
                } else {
                    try buf.appendSlice(alloc, "ALTER TABLE ");
                    try dialect.writeIdent(&buf, alloc, nt.name);
                    try buf.appendSlice(alloc, " ADD COLUMN ");
                    try renderColumnSnap(&buf, alloc, dialect, nc);
                    try buf.appendSlice(alloc, ";\n");
                }
            } else if (columnChanged(oc.?, nc)) {
                try writeChangedWarning(&buf, alloc, dialect, nt.name, nc.name);
            }
        }

        // Dropped columns.
        for (ot.columns) |oc| {
            if (findColumn(nt, oc.name) == null) {
                if (dialect == .cosmos or dialect == .adx) {
                    try buf.print(alloc, "-- {s} column \"{s}\".\"{s}\" is not dropped here — review manually.\n", .{
                        if (dialect == .cosmos) "Cosmos DB" else "Azure Data Explorer",
                        nt.name,
                        oc.name,
                    });
                } else {
                    try buf.appendSlice(alloc, "ALTER TABLE ");
                    try dialect.writeIdent(&buf, alloc, nt.name);
                    try buf.appendSlice(alloc, " DROP COLUMN ");
                    try dialect.writeIdent(&buf, alloc, oc.name);
                    try buf.appendSlice(alloc, ";\n");
                }
            }
        }
    }

    // Dropped or changed indexes (a change drops here, then recreates below).
    for (old.indexes) |ox| {
        const nx = findIndex(new, ox.name);
        if (nx == null or indexChanged(ox, nx.?)) {
            try dropIndexSnap(&buf, alloc, dialect, ox);
        }
    }

    // New or changed indexes.
    for (new.indexes) |nx| {
        const ox = findIndex(old, nx.name);
        if (ox == null or indexChanged(ox.?, nx)) {
            try createIndexSnap(&buf, alloc, dialect, nx);
        }
    }

    return buf.toOwnedSlice(alloc);
}

// ---- tests -----------------------------------------------------------------

const c_id: ColumnSnap = .{
    .name = "id",
    .type = "INTEGER",
    .not_null = true,
    .primary_key = true,
    .auto_increment = true,
    .unique = false,
};
const c_email: ColumnSnap = .{
    .name = "email",
    .type = "TEXT",
    .not_null = true,
    .primary_key = false,
    .auto_increment = false,
    .unique = true,
};

test "create a new table from empty" {
    const alloc = std.testing.allocator;
    const new: Snapshot = .{ .tables = &.{.{ .name = "users", .columns = &.{ c_id, c_email } }} };
    const sql = try generate(alloc, snapshot.empty, new, .sqlite);
    defer alloc.free(sql);

    try std.testing.expectEqualStrings(
        "CREATE TABLE \"users\" (\n" ++
            "  \"id\" INTEGER PRIMARY KEY AUTOINCREMENT,\n" ++
            "  \"email\" TEXT NOT NULL UNIQUE\n" ++
            ");\n",
        sql,
    );
}

test "add and drop columns, drop table" {
    const alloc = std.testing.allocator;
    const c_name: ColumnSnap = .{
        .name = "name",
        .type = "TEXT",
        .not_null = false,
        .primary_key = false,
        .auto_increment = false,
        .unique = false,
    };

    const old: Snapshot = .{ .tables = &.{
        .{ .name = "users", .columns = &.{ c_id, c_email } },
        .{ .name = "legacy", .columns = &.{c_id} },
    } };
    const new: Snapshot = .{ .tables = &.{
        .{ .name = "users", .columns = &.{ c_id, c_name } },
    } };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);

    try std.testing.expectEqualStrings(
        "DROP TABLE \"legacy\";\n" ++
            "ALTER TABLE \"users\" ADD COLUMN \"name\" TEXT;\n" ++
            "ALTER TABLE \"users\" DROP COLUMN \"email\";\n",
        sql,
    );
}

test "changed column is flagged, not silently altered" {
    const alloc = std.testing.allocator;
    const c_email_v2: ColumnSnap = .{
        .name = "email",
        .type = "TEXT",
        .not_null = false, // was NOT NULL
        .primary_key = false,
        .auto_increment = false,
        .unique = true,
    };
    const old: Snapshot = .{ .tables = &.{.{ .name = "users", .columns = &.{c_email} }} };
    const new: Snapshot = .{ .tables = &.{.{ .name = "users", .columns = &.{c_email_v2} }} };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);
    try std.testing.expect(std.mem.indexOf(u8, sql, "WARNING") != null);
}

test "create, drop and rebuild indexes" {
    const alloc = std.testing.allocator;
    const tbl: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };

    const ix_email: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };
    const ix_email_uq: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = true };
    const ix_id: IndexSnap = .{ .name = "by_id", .table = "users", .columns = &.{"id"}, .unique = false };

    // old has by_email(non-unique) + by_id; new makes by_email unique and drops by_id.
    const old: Snapshot = .{ .tables = &.{tbl}, .indexes = &.{ ix_email, ix_id } };
    const new: Snapshot = .{ .tables = &.{tbl}, .indexes = &.{ix_email_uq} };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);

    try std.testing.expectEqualStrings(
        "DROP INDEX \"by_email\";\n" ++ // changed -> rebuilt
            "DROP INDEX \"by_id\";\n" ++ // removed
            "CREATE UNIQUE INDEX \"by_email\" ON \"users\" (\"email\");\n",
        sql,
    );
}

const completion_account: ColumnSnap = .{
    .name = "account_id",
    .type = "TEXT",
    .not_null = true,
    .primary_key = false,
    .auto_increment = false,
    .unique = false,
    .references = .{ .table = "accounts", .column = "id", .on_delete = "CASCADE" },
};
const completion_key_col: ColumnSnap = .{
    .name = "completion_key",
    .type = "TEXT",
    .not_null = true,
    .primary_key = false,
    .auto_increment = false,
    .unique = false,
};
const completion_at: ColumnSnap = .{
    .name = "completed_at",
    .type = "INTEGER",
    .not_null = true,
    .primary_key = false,
    .auto_increment = false,
    .unique = false,
    .default = "(unixepoch())",
};

test "new table with a composite key includes the constraint" {
    const alloc = std.testing.allocator;
    const created: TableSnap = .{
        .name = "calendar_completions",
        .columns = &.{ completion_account, completion_key_col, completion_at },
        .primary_key = &.{ "account_id", "completion_key" },
    };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .sqlite);
    defer alloc.free(sql);

    try std.testing.expectEqualStrings(
        "CREATE TABLE \"calendar_completions\" (\n" ++
            "  \"account_id\" TEXT NOT NULL REFERENCES \"accounts\"(\"id\") ON DELETE CASCADE,\n" ++
            "  \"completion_key\" TEXT NOT NULL,\n" ++
            "  \"completed_at\" INTEGER NOT NULL DEFAULT (unixepoch()),\n" ++
            "  PRIMARY KEY (\"account_id\", \"completion_key\")\n" ++
            ");\n",
        sql,
    );
}

test "changed composite key warns and does not rebuild" {
    const alloc = std.testing.allocator;
    const columns = &.{ completion_account, completion_key_col, completion_at };
    const old: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completion_key" },
    }} };
    const new: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completed_at" },
    }} };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "-- WARNING: column \"calendar_completions\".\"completed_at\" changed; SQLite needs a table rebuild — review manually.\n",
        sql,
    );
    try std.testing.expect(std.mem.indexOf(u8, sql, "ALTER") == null);
    try std.testing.expect(std.mem.indexOf(u8, sql, "CREATE TABLE") == null);
}

test "a longer composite key names the first column of the longer list" {
    const alloc = std.testing.allocator;
    const columns = &.{ completion_account, completion_key_col, completion_at };
    const old: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completion_key" },
    }} };
    const new: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completion_key", "completed_at" },
    }} };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "-- WARNING: column \"calendar_completions\".\"account_id\" changed; SQLite needs a table rebuild — review manually.\n",
        sql,
    );
}

test "identical snapshots produce no SQL" {
    const alloc = std.testing.allocator;
    const s: Snapshot = .{ .tables = &.{.{ .name = "users", .columns = &.{ c_id, c_email } }} };
    const sql = try generate(alloc, s, s, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqual(@as(usize, 0), sql.len);
}

const reference_warning =
    "-- WARNING: column \"users\".\"email\" changed; SQLite needs a table rebuild — review manually.\n";

fn emailReferencing(table: []const u8, column: []const u8, on_delete: []const u8) ColumnSnap {
    var col = c_email;
    col.references = .{ .table = table, .column = column, .on_delete = on_delete };
    return col;
}

fn diffEmail(alloc: std.mem.Allocator, before: ColumnSnap, after: ColumnSnap) ![]u8 {
    const old_cols = [_]ColumnSnap{before};
    const new_cols = [_]ColumnSnap{after};
    const old_tables = [_]TableSnap{.{ .name = "users", .columns = &old_cols }};
    const new_tables = [_]TableSnap{.{ .name = "users", .columns = &new_cols }};
    return generate(alloc, .{ .tables = &old_tables }, .{ .tables = &new_tables }, .sqlite);
}

test "changed delete action warns and does not alter" {
    const alloc = std.testing.allocator;
    const sql = try diffEmail(
        alloc,
        emailReferencing("orgs", "id", "CASCADE"),
        emailReferencing("orgs", "id", "SET NULL"),
    );
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(reference_warning, sql);
}

test "changed reference target warns and does not alter" {
    const alloc = std.testing.allocator;
    const sql = try diffEmail(
        alloc,
        emailReferencing("orgs", "id", "CASCADE"),
        emailReferencing("teams", "org_id", "CASCADE"),
    );
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(reference_warning, sql);
}

test "gained or lost reference warns and does not alter" {
    const alloc = std.testing.allocator;
    const gained = try diffEmail(alloc, c_email, emailReferencing("orgs", "id", "CASCADE"));
    defer alloc.free(gained);
    try std.testing.expectEqualStrings(reference_warning, gained);

    const lost = try diffEmail(alloc, emailReferencing("orgs", "id", "CASCADE"), c_email);
    defer alloc.free(lost);
    try std.testing.expectEqualStrings(reference_warning, lost);
}

test "identical reference produces no SQL" {
    const alloc = std.testing.allocator;
    const linked = emailReferencing("orgs", "id", "NO ACTION");
    const sql = try diffEmail(alloc, linked, linked);
    defer alloc.free(sql);
    try std.testing.expectEqual(@as(usize, 0), sql.len);
}

test "added column keeps its reference" {
    const alloc = std.testing.allocator;
    const org_id: ColumnSnap = .{
        .name = "org_id",
        .type = "INTEGER",
        .not_null = false,
        .primary_key = false,
        .auto_increment = false,
        .unique = false,
        .references = .{ .table = "orgs", .column = "id", .on_delete = "CASCADE" },
    };
    const old_cols = [_]ColumnSnap{c_id};
    const new_cols = [_]ColumnSnap{ c_id, org_id };
    const old_tables = [_]TableSnap{.{ .name = "users", .columns = &old_cols }};
    const new_tables = [_]TableSnap{.{ .name = "users", .columns = &new_cols }};
    const sql = try generate(alloc, .{ .tables = &old_tables }, .{ .tables = &new_tables }, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "ALTER TABLE \"users\" ADD COLUMN \"org_id\" INTEGER REFERENCES \"orgs\"(\"id\") ON DELETE CASCADE;\n",
        sql,
    );
}

test "required-mark change with the same reference warns once" {
    const alloc = std.testing.allocator;
    const old_col = emailReferencing("orgs", "id", "CASCADE");
    var new_col = old_col;
    new_col.not_null = false;
    const sql = try diffEmail(alloc, old_col, new_col);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(reference_warning, sql);
}

test "dropping a referenced column stays a drop" {
    const alloc = std.testing.allocator;
    const linked = emailReferencing("orgs", "id", "CASCADE");
    const old_cols = [_]ColumnSnap{ c_id, linked };
    const new_cols = [_]ColumnSnap{c_id};
    const old_tables = [_]TableSnap{.{ .name = "users", .columns = &old_cols }};
    const new_tables = [_]TableSnap{.{ .name = "users", .columns = &new_cols }};
    const sql = try generate(alloc, .{ .tables = &old_tables }, .{ .tables = &new_tables }, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings("ALTER TABLE \"users\" DROP COLUMN \"email\";\n", sql);
}

test "postgres migration renders identity keys, BOOLEAN defaults and its own warning" {
    const alloc = std.testing.allocator;
    const flag: ColumnSnap = .{
        .name = "active",
        .type = "INTEGER",
        .not_null = true,
        .primary_key = false,
        .auto_increment = false,
        .unique = false,
        .boolean = true,
        .default = "1",
    };
    const created: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email, flag } };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .postgres);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE \"users\" (\n" ++
            "  \"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" TEXT NOT NULL UNIQUE,\n" ++
            "  \"active\" BOOLEAN NOT NULL DEFAULT TRUE\n" ++
            ");\n",
        sql,
    );

    var changed_email = c_email;
    changed_email.unique = false;
    const old: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const new: TableSnap = .{ .name = "users", .columns = &.{ c_id, changed_email } };
    const warn = try generate(alloc, .{ .tables = &.{old} }, .{ .tables = &.{new} }, .postgres);
    defer alloc.free(warn);
    try std.testing.expect(std.mem.indexOf(u8, warn, "-- WARNING: column \"users\".\"email\" changed; zorm does not alter existing columns") != null);
}

test "mysql migration quotes with backticks and drops an index on its table" {
    const alloc = std.testing.allocator;
    const created: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .mysql);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `users` (\n" ++
            "  `id` INTEGER PRIMARY KEY AUTO_INCREMENT,\n" ++
            "  `email` TEXT NOT NULL UNIQUE\n" ++
            ");\n",
        sql,
    );

    const ix: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };
    const with_index: Snapshot = .{ .tables = &.{created}, .indexes = &.{ix} };
    const dropped = try generate(alloc, with_index, .{ .tables = &.{created} }, .mariadb);
    defer alloc.free(dropped);
    try std.testing.expectEqualStrings("DROP INDEX `by_email` ON `users`;\n", dropped);
}

test "oracle migration uses VARCHAR2 and drops an index by name" {
    const alloc = std.testing.allocator;
    const created: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .oracle);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE \"users\" (\n" ++
            "  \"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" VARCHAR2(4000) NOT NULL UNIQUE\n" ++
            ");\n",
        sql,
    );

    const ix: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };
    const with_index: Snapshot = .{ .tables = &.{created}, .indexes = &.{ix} };
    const dropped = try generate(alloc, with_index, .{ .tables = &.{created} }, .oracle);
    defer alloc.free(dropped);
    try std.testing.expectEqualStrings("DROP INDEX \"by_email\";\n", dropped);
}

test "clickhouse migration uses MergeTree, a skipping index, and the review warning" {
    const alloc = std.testing.allocator;
    const created: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .clickhouse);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `users` (\n" ++
            "  `id` Int64 PRIMARY KEY,\n" ++
            "  `email` String NOT NULL\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `id`;\n",
        sql,
    );

    const ix: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = true };
    const with_index: Snapshot = .{ .tables = &.{created}, .indexes = &.{ix} };
    const added = try generate(alloc, .{ .tables = &.{created} }, with_index, .clickhouse);
    defer alloc.free(added);
    try std.testing.expectEqualStrings(
        "CREATE INDEX `by_email` ON `users` (`email`) TYPE minmax GRANULARITY 1;\n",
        added,
    );
    const dropped = try generate(alloc, with_index, .{ .tables = &.{created} }, .clickhouse);
    defer alloc.free(dropped);
    try std.testing.expectEqualStrings("DROP INDEX `by_email` ON `users`;\n", dropped);

    var changed_email = c_email;
    changed_email.unique = false;
    const old: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const new: TableSnap = .{ .name = "users", .columns = &.{ c_id, changed_email } };
    const warn = try generate(alloc, .{ .tables = &.{old} }, .{ .tables = &.{new} }, .clickhouse);
    defer alloc.free(warn);
    try std.testing.expect(std.mem.indexOf(u8, warn, "-- WARNING: column \"users\".\"email\" changed; zorm does not alter existing columns") != null);
}

test "db2 migration uses BIGINT and drops an index by name" {
    const alloc = std.testing.allocator;
    const created: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const sql = try generate(alloc, snapshot.empty, .{ .tables = &.{created} }, .db2);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE \"users\" (\n" ++
            "  \"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" VARCHAR(1000) NOT NULL UNIQUE\n" ++
            ");\n",
        sql,
    );

    const ix: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };
    const with_index: Snapshot = .{ .tables = &.{created}, .indexes = &.{ix} };
    const dropped = try generate(alloc, with_index, .{ .tables = &.{created} }, .db2);
    defer alloc.free(dropped);
    try std.testing.expectEqualStrings("DROP INDEX \"by_email\";\n", dropped);
}

test "an index with different columns is rebuilt, and an unchanged index stays" {
    const alloc = std.testing.allocator;
    const tbl: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const same: IndexSnap = .{ .name = "by_name", .table = "users", .columns = &.{"name"}, .unique = false };
    const short: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };
    const long: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{ "email", "id" }, .unique = false };
    const by_id: IndexSnap = .{ .name = "by_id", .table = "users", .columns = &.{"id"}, .unique = false };
    const by_id_moved: IndexSnap = .{ .name = "by_id", .table = "users", .columns = &.{"email"}, .unique = false };

    const old: Snapshot = .{ .tables = &.{tbl}, .indexes = &.{ same, short, by_id } };
    const new: Snapshot = .{ .tables = &.{tbl}, .indexes = &.{ same, long, by_id_moved } };
    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "DROP INDEX \"by_email\";\n" ++
            "DROP INDEX \"by_id\";\n" ++
            "CREATE INDEX \"by_email\" ON \"users\" (\"email\", \"id\");\n" ++
            "CREATE INDEX \"by_id\" ON \"users\" (\"email\");\n",
        sql,
    );
}

test "a shorter composite key names the first column of the old list" {
    const alloc = std.testing.allocator;
    const columns = &.{ completion_account, completion_key_col, completion_at };
    const old: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completion_key", "completed_at" },
    }} };
    const new: Snapshot = .{ .tables = &.{.{
        .name = "calendar_completions",
        .columns = columns,
        .primary_key = &.{ "account_id", "completion_key" },
    }} };

    const sql = try generate(alloc, old, new, .sqlite);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "-- WARNING: column \"calendar_completions\".\"account_id\" changed; SQLite needs a table rebuild — review manually.\n",
        sql,
    );
}

test "clickhouse skips a table key when a column is already the key" {
    const alloc = std.testing.allocator;
    const marked: TableSnap = .{
        .name = "users",
        .columns = &.{ c_id, c_email },
        .primary_key = &.{"id"},
    };
    const marked_sql = try generate(alloc, snapshot.empty, .{ .tables = &.{marked} }, .clickhouse);
    defer alloc.free(marked_sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `users` (\n" ++
            "  `id` Int64 PRIMARY KEY,\n" ++
            "  `email` String NOT NULL\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `id`;\n",
        marked_sql,
    );

    const email_only: ColumnSnap = .{
        .name = "email",
        .type = "TEXT",
        .not_null = true,
        .primary_key = false,
        .auto_increment = false,
        .unique = false,
    };
    const table_key: TableSnap = .{
        .name = "users",
        .columns = &.{email_only},
        .primary_key = &.{"email"},
    };
    const table_sql = try generate(alloc, snapshot.empty, .{ .tables = &.{table_key} }, .clickhouse);
    defer alloc.free(table_sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `users` (\n" ++
            "  `email` String NOT NULL,\n" ++
            "  PRIMARY KEY (`email`)\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `email`;\n",
        table_sql,
    );
}

test "cosmos and adx migrations describe the DDL they cannot write" {
    const alloc = std.testing.allocator;
    const users: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email } };
    const legacy: TableSnap = .{ .name = "legacy", .columns = &.{c_id} };
    const with_name: TableSnap = .{ .name = "users", .columns = &.{ c_id, c_email, .{
        .name = "name",
        .type = "TEXT",
        .not_null = false,
        .primary_key = false,
        .auto_increment = false,
        .unique = false,
    } } };
    const ix: IndexSnap = .{ .name = "by_email", .table = "users", .columns = &.{"email"}, .unique = false };

    const cosmos_create = try generate(alloc, snapshot.empty, .{ .tables = &.{users} }, .cosmos);
    defer alloc.free(cosmos_create);
    try std.testing.expectEqualStrings(
        "-- Cosmos DB has no SQL DDL. Container \"users\" is not created here.\n",
        cosmos_create,
    );
    const adx_create = try generate(alloc, snapshot.empty, .{ .tables = &.{users} }, .adx);
    defer alloc.free(adx_create);
    try std.testing.expectEqualStrings(".create table users (id:long, email:string)\n", adx_create);

    const cosmos_drop = try generate(alloc, .{ .tables = &.{ legacy, users } }, .{ .tables = &.{users} }, .cosmos);
    defer alloc.free(cosmos_drop);
    try std.testing.expectEqualStrings(
        "-- Cosmos DB has no SQL DDL. Container \"legacy\" is not dropped here.\n",
        cosmos_drop,
    );
    const adx_drop = try generate(alloc, .{ .tables = &.{ legacy, users } }, .{ .tables = &.{users} }, .adx);
    defer alloc.free(adx_drop);
    try std.testing.expectEqualStrings(".drop table legacy\n", adx_drop);

    const cosmos_add = try generate(alloc, .{ .tables = &.{users} }, .{ .tables = &.{with_name} }, .cosmos);
    defer alloc.free(cosmos_add);
    try std.testing.expectEqualStrings(
        "-- Cosmos DB column \"users\".\"name\" is not added here — review manually.\n",
        cosmos_add,
    );
    const adx_add = try generate(alloc, .{ .tables = &.{users} }, .{ .tables = &.{with_name} }, .adx);
    defer alloc.free(adx_add);
    try std.testing.expectEqualStrings(
        "-- Azure Data Explorer column \"users\".\"name\" is not added here — review manually.\n",
        adx_add,
    );

    const cosmos_column_drop = try generate(alloc, .{ .tables = &.{with_name} }, .{ .tables = &.{users} }, .cosmos);
    defer alloc.free(cosmos_column_drop);
    try std.testing.expectEqualStrings(
        "-- Cosmos DB column \"users\".\"name\" is not dropped here — review manually.\n",
        cosmos_column_drop,
    );
    const adx_column_drop = try generate(alloc, .{ .tables = &.{with_name} }, .{ .tables = &.{users} }, .adx);
    defer alloc.free(adx_column_drop);
    try std.testing.expectEqualStrings(
        "-- Azure Data Explorer column \"users\".\"name\" is not dropped here — review manually.\n",
        adx_column_drop,
    );

    const indexed: Snapshot = .{ .tables = &.{users}, .indexes = &.{ix} };
    const cosmos_index = try generate(alloc, .{ .tables = &.{users} }, indexed, .cosmos);
    defer alloc.free(cosmos_index);
    try std.testing.expectEqualStrings("-- Cosmos DB has no CREATE INDEX.\n", cosmos_index);
    const adx_index = try generate(alloc, .{ .tables = &.{users} }, indexed, .adx);
    defer alloc.free(adx_index);
    try std.testing.expectEqualStrings("-- Azure Data Explorer has no CREATE INDEX.\n", adx_index);

    const cosmos_index_drop = try generate(alloc, indexed, .{ .tables = &.{users} }, .cosmos);
    defer alloc.free(cosmos_index_drop);
    try std.testing.expectEqualStrings("-- Cosmos DB has no DROP INDEX.\n", cosmos_index_drop);
    const adx_index_drop = try generate(alloc, indexed, .{ .tables = &.{users} }, .adx);
    defer alloc.free(adx_index_drop);
    try std.testing.expectEqualStrings("-- Azure Data Explorer has no DROP INDEX.\n", adx_index_drop);
}

test "diff frees the statement buffer when allocation fails" {
    const Budget = @import("budget.zig").Budget;
    var budget: Budget = .{ .parent = std.testing.allocator, .left = 0 };
    const created: TableSnap = .{ .name = "users", .columns = &.{c_id} };
    try std.testing.expectError(error.OutOfMemory, generate(budget.allocator(), snapshot.empty, .{ .tables = &.{created} }, .sqlite));
}
