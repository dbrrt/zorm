//! DDL generation — turns a `schema.Column` / table value into SQLite DDL.
//! Shared by both the initial `CREATE TABLE` path and the migration diff
//! engine (which renders columns from serialized snapshots).

const std = @import("std");
const schema = @import("schema.zig");

const Column = schema.Column;
const Default = schema.Default;
const Index = schema.Index;

/// Render a SQL literal for a column default into `buf`.
pub fn renderDefault(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, value: Default) !void {
    switch (value) {
        .none => {},
        .int => |n| try buf.print(alloc, "{d}", .{n}),
        .real => |f| try buf.print(alloc, "{d}", .{f}),
        .expr => |e| try buf.appendSlice(alloc, e),
        .text => |t| {
            try buf.append(alloc, '\'');
            for (t) |ch| {
                if (ch == '\'') try buf.append(alloc, '\''); // escape by doubling
                try buf.append(alloc, ch);
            }
            try buf.append(alloc, '\'');
        },
    }
}

/// Render the definition of a single column, e.g.
/// `"email" TEXT NOT NULL UNIQUE DEFAULT 'x' REFERENCES "orgs"("id")`.
pub fn renderColumn(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, col: Column) !void {
    try buf.print(alloc, "\"{s}\" {s}", .{ col.name, col.sql_type.ddl() });

    if (col.primary_key) {
        try buf.appendSlice(alloc, " PRIMARY KEY");
        if (col.auto_increment) try buf.appendSlice(alloc, " AUTOINCREMENT");
    } else {
        if (col.not_null) try buf.appendSlice(alloc, " NOT NULL");
        if (col.is_unique) try buf.appendSlice(alloc, " UNIQUE");
    }

    if (col.default_value != .none) {
        try buf.appendSlice(alloc, " DEFAULT ");
        try renderDefault(buf, alloc, col.default_value);
    }

    if (col.foreign_key) |fk| {
        try buf.print(alloc, " REFERENCES \"{s}\"(\"{s}\")", .{ fk.table, fk.column });
        if (fk.on_delete != .no_action) {
            try buf.print(alloc, " ON DELETE {s}", .{fk.on_delete.ddl()});
        }
    }
}

/// Generate a `CREATE TABLE` statement for a table value declared with
/// `schema.table(...)`. Caller owns the returned slice.
pub fn createTable(alloc: std.mem.Allocator, tbl: anytype, if_not_exists: bool) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE TABLE ");
    if (if_not_exists) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try buf.print(alloc, "\"{s}\" (\n", .{schema.nameOf(tbl)});

    const fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;
    inline for (fields, 0..) |field, i| {
        try buf.appendSlice(alloc, "  ");
        try renderColumn(&buf, alloc, @field(tbl, field.name));
        if (i + 1 < fields.len) try buf.appendSlice(alloc, ",");
        try buf.append(alloc, '\n');
    }
    try buf.appendSlice(alloc, ");");

    return buf.toOwnedSlice(alloc);
}

/// Generate a `CREATE TABLE` that ends with a table-level primary key.
/// `createTable` is unchanged. A column already marked `primaryKey` or
/// `autoIncrement`, or a key that does not belong to this table, returns
/// `error.CompositeKeyConflict` and no statement. Caller owns the returned slice.
pub fn createTableWithKey(alloc: std.mem.Allocator, tbl: anytype, key: schema.PrimaryKey, if_not_exists: bool) ![]u8 {
    const table_name = schema.nameOf(tbl);
    if (!std.mem.eql(u8, key.table, table_name) or key.columns.len < 2) return error.CompositeKeyConflict;
    for (key.columns) |col| {
        if (!std.mem.eql(u8, col.table, table_name)) return error.CompositeKeyConflict;
    }
    const fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;
    inline for (fields) |field| {
        const col = @field(tbl, field.name);
        if (col.primary_key or col.auto_increment) return error.CompositeKeyConflict;
    }

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE TABLE ");
    if (if_not_exists) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try buf.print(alloc, "\"{s}\" (\n", .{table_name});

    inline for (fields) |field| {
        try buf.appendSlice(alloc, "  ");
        try renderColumn(&buf, alloc, @field(tbl, field.name));
        try buf.appendSlice(alloc, ",\n");
    }
    try buf.appendSlice(alloc, "  PRIMARY KEY (");
    for (key.columns, 0..) |col, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try buf.print(alloc, "\"{s}\"", .{col.name});
    }
    try buf.appendSlice(alloc, ")\n);");

    return buf.toOwnedSlice(alloc);
}

/// Generate a `CREATE [UNIQUE] INDEX` statement for an `Index`. Caller owns
/// the returned slice.
pub fn createIndex(alloc: std.mem.Allocator, idx: Index, if_not_exists: bool) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE ");
    if (idx.is_unique) try buf.appendSlice(alloc, "UNIQUE ");
    try buf.appendSlice(alloc, "INDEX ");
    if (if_not_exists) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try buf.print(alloc, "\"{s}\" ON \"{s}\" (", .{ idx.name, idx.table });
    for (idx.columns, 0..) |c, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try buf.print(alloc, "\"{s}\"", .{c.name});
    }
    try buf.appendSlice(alloc, ");");

    return buf.toOwnedSlice(alloc);
}

test "createIndex renders unique and composite indexes" {
    const alloc = std.testing.allocator;
    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
        name: Column = schema.text(),
    });

    const uq = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), true);
    defer alloc.free(uq);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX IF NOT EXISTS \"users_by_email\" ON \"users\" (\"email\");",
        uq,
    );

    const composite = try createIndex(alloc, schema.index("users_name_email", users, &.{ users.name, users.email }), false);
    defer alloc.free(composite);
    try std.testing.expectEqualStrings(
        "CREATE INDEX \"users_name_email\" ON \"users\" (\"name\", \"email\");",
        composite,
    );
}

test "createTable renders columns, keys and constraints" {
    const alloc = std.testing.allocator;
    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        bio: Column = schema.text(),
    });

    const sql = try createTable(alloc, users, true);
    defer alloc.free(sql);

    const expected =
        "CREATE TABLE IF NOT EXISTS \"users\" (\n" ++
        "  \"id\" INTEGER PRIMARY KEY AUTOINCREMENT,\n" ++
        "  \"email\" TEXT NOT NULL UNIQUE,\n" ++
        "  \"active\" INTEGER NOT NULL DEFAULT 1,\n" ++
        "  \"bio\" TEXT\n" ++
        ");";
    try std.testing.expectEqualStrings(expected, sql);
}

const calendar_completions = schema.table("calendar_completions", struct {
    account_id: Column = schema.text().notNull().references("accounts", "id").onDelete(.cascade),
    completion_key: Column = schema.text().notNull(),
    completed_at: Column = schema.integer().notNull().default(.{ .expr = "(unixepoch())" }),
});

test "createTableWithKey renders the composite key after the columns" {
    const alloc = std.testing.allocator;
    const key = schema.primaryKey(calendar_completions, &.{
        calendar_completions.account_id,
        calendar_completions.completion_key,
    });

    const sql = try createTableWithKey(alloc, calendar_completions, key, false);
    defer alloc.free(sql);

    const expected =
        "CREATE TABLE \"calendar_completions\" (\n" ++
        "  \"account_id\" TEXT NOT NULL REFERENCES \"accounts\"(\"id\") ON DELETE CASCADE,\n" ++
        "  \"completion_key\" TEXT NOT NULL,\n" ++
        "  \"completed_at\" INTEGER NOT NULL DEFAULT (unixepoch()),\n" ++
        "  PRIMARY KEY (\"account_id\", \"completion_key\")\n" ++
        ");";
    try std.testing.expectEqualStrings(expected, sql);
}

test "composite key order is the caller's list" {
    const alloc = std.testing.allocator;
    const key = schema.primaryKey(calendar_completions, &.{
        calendar_completions.completion_key,
        calendar_completions.account_id,
    });

    const sql = try createTableWithKey(alloc, calendar_completions, key, false);
    defer alloc.free(sql);
    try std.testing.expect(std.mem.indexOf(u8, sql, "PRIMARY KEY (\"completion_key\", \"account_id\")") != null);
}

test "composite key rejects a single-column primary key" {
    const alloc = std.testing.allocator;
    const keyed = comptime schema.table("completions", struct {
        account_id: Column = schema.text().primaryKey(),
        completion_key: Column = schema.text().notNull(),
    });
    const key = schema.primaryKey(keyed, &.{ keyed.account_id, keyed.completion_key });
    try std.testing.expectError(error.CompositeKeyConflict, createTableWithKey(alloc, keyed, key, false));
}

test "composite key rejects autoincrement" {
    const alloc = std.testing.allocator;
    const keyed = comptime schema.table("completions", struct {
        account_id: Column = schema.integer().autoIncrement(),
        completion_key: Column = schema.text().notNull(),
    });
    const key = schema.primaryKey(keyed, &.{ keyed.account_id, keyed.completion_key });
    try std.testing.expectError(error.CompositeKeyConflict, createTableWithKey(alloc, keyed, key, false));
}

test "createTable renders real, blob, and a restrict reference" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey(),
        price: Column = schema.real().notNull().default(.{ .real = 1.5 }),
        payload: Column = schema.blob(),
        owner: Column = schema.integer().references("users", "id").onDelete(.restrict),
    });

    const sql = try createTable(alloc, items, false);
    defer alloc.free(sql);

    const expected =
        "CREATE TABLE \"items\" (\n" ++
        "  \"id\" INTEGER PRIMARY KEY,\n" ++
        "  \"price\" REAL NOT NULL DEFAULT 1.5,\n" ++
        "  \"payload\" BLOB,\n" ++
        "  \"owner\" INTEGER REFERENCES \"users\"(\"id\") ON DELETE RESTRICT\n" ++
        ");";
    try std.testing.expectEqualStrings(expected, sql);
}

test "text default is quoted and escaped" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try renderDefault(&buf, alloc, .{ .text = "O'Brien" });
    try std.testing.expectEqualStrings("'O''Brien'", buf.items);
}
