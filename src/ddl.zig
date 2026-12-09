//! DDL generation — turns a `schema.Column` / table value into SQLite DDL.
//! Shared by both the initial `CREATE TABLE` path and the migration diff
//! engine (which renders columns from serialized snapshots).

const std = @import("std");
const schema = @import("schema.zig");
const dialect_mod = @import("dialect.zig");

const Dialect = dialect_mod.Dialect;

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
pub fn renderColumn(buf: *std.ArrayList(u8), alloc: std.mem.Allocator, dialect: Dialect, col: Column) !void {
    var default_buf: std.ArrayList(u8) = .empty;
    defer default_buf.deinit(alloc);
    if (col.default_value != .none) try renderDefault(&default_buf, alloc, col.default_value);

    try dialect_mod.writeColumn(dialect, buf, alloc, .{
        .name = col.name,
        .sql_type = col.sql_type,
        .is_boolean = col.is_boolean,
        .not_null = col.not_null,
        .primary_key = col.primary_key,
        .auto_increment = col.auto_increment,
        .unique = col.is_unique,
        .default = if (col.default_value != .none) default_buf.items else null,
        .ref_table = if (col.foreign_key) |fk| fk.table else null,
        .ref_column = if (col.foreign_key) |fk| fk.column else "",
        .on_delete = if (col.foreign_key) |fk| fk.on_delete.ddl() else "NO ACTION",
    });
}

/// Generate a `CREATE TABLE` statement for a table value declared with
/// `schema.table(...)`. Caller owns the returned slice.
pub fn createTable(alloc: std.mem.Allocator, tbl: anytype, dialect: Dialect, if_not_exists: bool) ![]u8 {
    // The Cosmos SQL API cannot create a container.
    if (dialect == .cosmos) return error.SchemaUnsupported;
    if (dialect == .adx) return createAdxTable(alloc, tbl);

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE TABLE ");
    if (if_not_exists) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try dialect.writeIdent(&buf, alloc, schema.nameOf(tbl));
    try buf.appendSlice(alloc, " (\n");

    const fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;
    inline for (fields, 0..) |field, i| {
        try buf.appendSlice(alloc, "  ");
        try renderColumn(&buf, alloc, dialect, @field(tbl, field.name));
        if (i + 1 < fields.len) try buf.appendSlice(alloc, ",");
        try buf.append(alloc, '\n');
    }
    var order: std.ArrayList([]const u8) = .empty;
    defer order.deinit(alloc);
    if (dialect == .clickhouse or dialect == .bigquery) {
        inline for (fields) |field| {
            const col = @field(tbl, field.name);
            if (col.primary_key) try order.append(alloc, col.name);
        }
    }
    try dialect.writeCreateTableEnd(&buf, alloc, order.items, false);

    return buf.toOwnedSlice(alloc);
}

/// `.create table` already succeeds when the table exists, so this omits
/// `IF NOT EXISTS`. Columns are `name:type` only.
fn createAdxTable(alloc: std.mem.Allocator, tbl: anytype) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);
    try buf.appendSlice(alloc, ".create table ");
    try Dialect.adx.writeIdent(&buf, alloc, schema.nameOf(tbl));
    try buf.appendSlice(alloc, " (");
    const fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;
    inline for (fields, 0..) |field, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try renderColumn(&buf, alloc, .adx, @field(tbl, field.name));
    }
    try buf.append(alloc, ')');
    return buf.toOwnedSlice(alloc);
}

/// Generate a `CREATE TABLE` that ends with a table-level primary key.
/// `createTable` is unchanged. A column already marked `primaryKey` or
/// `autoIncrement`, or a key that does not belong to this table, returns
/// `error.CompositeKeyConflict` and no statement. Caller owns the returned slice.
pub fn createTableWithKey(alloc: std.mem.Allocator, tbl: anytype, key: schema.PrimaryKey, dialect: Dialect, if_not_exists: bool) ![]u8 {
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
    // Neither target has a table-level PRIMARY KEY in the statement zorm writes.
    if (dialect == .cosmos or dialect == .adx) return error.SchemaUnsupported;

    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE TABLE ");
    if (if_not_exists) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try dialect.writeIdent(&buf, alloc, table_name);
    try buf.appendSlice(alloc, " (\n");

    inline for (fields) |field| {
        try buf.appendSlice(alloc, "  ");
        try renderColumn(&buf, alloc, dialect, @field(tbl, field.name));
        try buf.appendSlice(alloc, ",\n");
    }
    try buf.appendSlice(alloc, "  PRIMARY KEY (");
    for (key.columns, 0..) |col, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try dialect.writeIdent(&buf, alloc, col.name);
    }
    try buf.appendSlice(alloc, ")");
    if (dialect == .bigquery) try buf.appendSlice(alloc, " NOT ENFORCED");
    try buf.append(alloc, '\n');
    var order: std.ArrayList([]const u8) = .empty;
    defer order.deinit(alloc);
    if (dialect == .clickhouse) {
        for (key.columns) |col| try order.append(alloc, col.name);
    }
    try dialect.writeCreateTableEnd(&buf, alloc, order.items, false);

    return buf.toOwnedSlice(alloc);
}

/// Generate a `CREATE [UNIQUE] INDEX` statement for an `Index`. Caller owns
/// the returned slice.
pub fn createIndex(alloc: std.mem.Allocator, idx: Index, dialect: Dialect, if_not_exists: bool) ![]u8 {
    if (dialect == .cosmos or dialect == .adx) return error.SchemaUnsupported;
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(alloc);

    try buf.appendSlice(alloc, "CREATE ");
    // UNIQUE on a ClickHouse index is a constraint, not a skipping index.
    if (idx.is_unique and dialect != .clickhouse and dialect != .bigquery) try buf.appendSlice(alloc, "UNIQUE ");
    try buf.appendSlice(alloc, "INDEX ");
    // MySQL rejects IF NOT EXISTS on CREATE INDEX. MariaDB accepts it.
    // MySQL and Db2 reject IF NOT EXISTS on CREATE INDEX.
    if (if_not_exists and dialect != .mysql and dialect != .db2) try buf.appendSlice(alloc, "IF NOT EXISTS ");
    try dialect.writeIdent(&buf, alloc, idx.name);
    try buf.appendSlice(alloc, " ON ");
    try dialect.writeIdent(&buf, alloc, idx.table);
    try buf.appendSlice(alloc, " (");
    for (idx.columns, 0..) |c, i| {
        if (i > 0) try buf.appendSlice(alloc, ", ");
        try dialect.writeIdent(&buf, alloc, c.name);
    }
    try dialect.writeIndexTail(&buf, alloc);

    return buf.toOwnedSlice(alloc);
}

test "createIndex renders unique and composite indexes" {
    const alloc = std.testing.allocator;
    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
        name: Column = schema.text(),
    });

    const uq = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .sqlite, true);
    defer alloc.free(uq);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX IF NOT EXISTS \"users_by_email\" ON \"users\" (\"email\");",
        uq,
    );

    const composite = try createIndex(alloc, schema.index("users_name_email", users, &.{ users.name, users.email }), .sqlite, false);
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

    const sql = try createTable(alloc, users, .sqlite, true);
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

    const sql = try createTableWithKey(alloc, calendar_completions, key, .sqlite, false);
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

    const sql = try createTableWithKey(alloc, calendar_completions, key, .sqlite, false);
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
    try std.testing.expectError(error.CompositeKeyConflict, createTableWithKey(alloc, keyed, key, .sqlite, false));
}

test "composite key rejects autoincrement" {
    const alloc = std.testing.allocator;
    const keyed = comptime schema.table("completions", struct {
        account_id: Column = schema.integer().autoIncrement(),
        completion_key: Column = schema.text().notNull(),
    });
    const key = schema.primaryKey(keyed, &.{ keyed.account_id, keyed.completion_key });
    try std.testing.expectError(error.CompositeKeyConflict, createTableWithKey(alloc, keyed, key, .sqlite, false));
}

test "createTable renders real, blob, and a restrict reference" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey(),
        price: Column = schema.real().notNull().default(.{ .real = 1.5 }),
        payload: Column = schema.blob(),
        owner: Column = schema.integer().references("users", "id").onDelete(.restrict),
    });

    const sql = try createTable(alloc, items, .sqlite, false);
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

test "postgres create table uses identity, BOOLEAN, DOUBLE PRECISION and BYTEA" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .postgres, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS \"items\" (\n" ++
            "  \"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" TEXT NOT NULL UNIQUE,\n" ++
            "  \"active\" BOOLEAN NOT NULL DEFAULT TRUE,\n" ++
            "  \"score\" DOUBLE PRECISION,\n" ++
            "  \"raw\" BYTEA,\n" ++
            "  \"owner_id\" INTEGER REFERENCES \"users\"(\"id\") ON DELETE CASCADE\n" ++
            ");",
        sql,
    );

    const lite = try createTable(alloc, items, .sqlite, false);
    defer alloc.free(lite);
    try std.testing.expect(std.mem.indexOf(u8, lite, "\"active\" INTEGER NOT NULL DEFAULT 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, lite, "AUTOINCREMENT") != null);
}

test "mysql and mariadb quote with backticks and spell AUTO_INCREMENT" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        active: Column = schema.boolean().notNull().default(.{ .int = 0 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .mysql, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `items` (\n" ++
            "  `id` INTEGER PRIMARY KEY AUTO_INCREMENT,\n" ++
            "  `active` BOOLEAN NOT NULL DEFAULT FALSE,\n" ++
            "  `score` DOUBLE,\n" ++
            "  `raw` BLOB,\n" ++
            "  `owner_id` INTEGER REFERENCES `users`(`id`) ON DELETE CASCADE\n" ++
            ");",
        sql,
    );

    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    const mysql_idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .mysql, true);
    defer alloc.free(mysql_idx);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX `users_by_email` ON `users` (`email`);",
        mysql_idx,
    );
    const maria_idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .mariadb, true);
    defer alloc.free(maria_idx);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX IF NOT EXISTS `users_by_email` ON `users` (`email`);",
        maria_idx,
    );
}

test "oracle create table uses identity, BOOLEAN, VARCHAR2 and BINARY_DOUBLE" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .oracle, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS \"items\" (\n" ++
            "  \"id\" INTEGER GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" VARCHAR2(4000) NOT NULL UNIQUE,\n" ++
            "  \"active\" BOOLEAN NOT NULL DEFAULT TRUE,\n" ++
            "  \"score\" BINARY_DOUBLE,\n" ++
            "  \"raw\" BLOB,\n" ++
            "  \"owner_id\" INTEGER REFERENCES \"users\"(\"id\") ON DELETE CASCADE\n" ++
            ");",
        sql,
    );

    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    const idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .oracle, true);
    defer alloc.free(idx);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX IF NOT EXISTS \"users_by_email\" ON \"users\" (\"email\");",
        idx,
    );
}

test "clickhouse create table uses MergeTree and omits unique, references, and autoincrement" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .clickhouse, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `items` (\n" ++
            "  `id` Int64 PRIMARY KEY,\n" ++
            "  `email` String NOT NULL,\n" ++
            "  `active` Bool NOT NULL DEFAULT true,\n" ++
            "  `score` Float64,\n" ++
            "  `raw` String,\n" ++
            "  `owner_id` Int64\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY `id`;",
        sql,
    );

    const notes = schema.table("notes", struct {
        body: Column = schema.text(),
    });
    const bare = try createTable(alloc, notes, .clickhouse, false);
    defer alloc.free(bare);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `notes` (\n" ++
            "  `body` String\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY tuple();",
        bare,
    );

    const pair = comptime schema.table("pair", struct {
        a: Column = schema.integer().notNull(),
        b: Column = schema.integer().notNull(),
    });
    const key = schema.primaryKey(pair, &.{ pair.a, pair.b });
    const keyed = try createTableWithKey(alloc, pair, key, .clickhouse, false);
    defer alloc.free(keyed);
    try std.testing.expectEqualStrings(
        "CREATE TABLE `pair` (\n" ++
            "  `a` Int64 NOT NULL,\n" ++
            "  `b` Int64 NOT NULL,\n" ++
            "  PRIMARY KEY (`a`, `b`)\n" ++
            ")\n" ++
            "ENGINE = MergeTree()\n" ++
            "ORDER BY (`a`, `b`);",
        keyed,
    );

    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    const idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .clickhouse, true);
    defer alloc.free(idx);
    try std.testing.expectEqualStrings(
        "CREATE INDEX IF NOT EXISTS `users_by_email` ON `users` (`email`) TYPE minmax GRANULARITY 1;",
        idx,
    );
}

test "db2 create table uses identity, BIGINT, and VARCHAR, and the index omits IF NOT EXISTS" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .db2, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS \"items\" (\n" ++
            "  \"id\" BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,\n" ++
            "  \"email\" VARCHAR(1000) NOT NULL UNIQUE,\n" ++
            "  \"active\" BOOLEAN NOT NULL DEFAULT TRUE,\n" ++
            "  \"score\" DOUBLE,\n" ++
            "  \"raw\" BLOB,\n" ++
            "  \"owner_id\" BIGINT REFERENCES \"users\"(\"id\") ON DELETE CASCADE\n" ++
            ");",
        sql,
    );

    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    const idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .db2, true);
    defer alloc.free(idx);
    try std.testing.expectEqualStrings(
        "CREATE UNIQUE INDEX \"users_by_email\" ON \"users\" (\"email\");",
        idx,
    );
}

test "bigquery create table uses standard types and an unenforced key" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .bigquery, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        "CREATE TABLE IF NOT EXISTS `items` (\n" ++
            "  `id` INT64 NOT NULL,\n" ++
            "  `email` STRING NOT NULL,\n" ++
            "  `active` BOOL NOT NULL DEFAULT TRUE,\n" ++
            "  `score` FLOAT64,\n" ++
            "  `raw` BYTES,\n" ++
            "  `owner_id` INT64,\n" ++
            "  PRIMARY KEY (`id`) NOT ENFORCED\n" ++
            ");",
        sql,
    );

    const users = schema.table("users", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    const idx = try createIndex(alloc, schema.index("users_by_email", users, &.{users.email}).unique(), .bigquery, true);
    defer alloc.free(idx);
    try std.testing.expectEqualStrings(
        "CREATE INDEX IF NOT EXISTS `users_by_email` ON `users` (`email`);",
        idx,
    );
}

test "cosmos has no SQL DDL" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey(),
        email: Column = schema.text().notNull(),
    });
    try std.testing.expectError(error.SchemaUnsupported, createTable(alloc, items, .cosmos, true));
    try std.testing.expectError(error.SchemaUnsupported, createIndex(alloc, schema.index("items_by_email", items, &.{items.email}), .cosmos, true));
}

test "adx create table is a management command of name and type" {
    const alloc = std.testing.allocator;
    const items = schema.table("items", struct {
        id: Column = schema.integer().primaryKey().autoIncrement(),
        email: Column = schema.text().notNull().unique(),
        active: Column = schema.boolean().notNull().default(.{ .int = 1 }),
        score: Column = schema.real(),
        raw: Column = schema.blob(),
        owner_id: Column = schema.integer().references("users", "id").onDelete(.cascade),
    });
    const sql = try createTable(alloc, items, .adx, true);
    defer alloc.free(sql);
    try std.testing.expectEqualStrings(
        ".create table items (id:long, email:string, active:bool, score:real, raw:dynamic, owner_id:long)",
        sql,
    );
    try std.testing.expectError(error.SchemaUnsupported, createIndex(alloc, schema.index("items_by_email", items, &.{items.email}), .adx, true));
}

test "ddl frees the statement buffer when allocation fails" {
    const Budget = @import("budget.zig").Budget;
    var budget: Budget = .{ .parent = std.testing.allocator, .left = 0 };
    const alloc = budget.allocator();
    const key = schema.primaryKey(calendar_completions, &.{
        calendar_completions.account_id,
        calendar_completions.completion_key,
    });
    const idx = schema.index("by_account", calendar_completions, &.{calendar_completions.account_id});
    try std.testing.expectError(error.OutOfMemory, createTable(alloc, calendar_completions, .sqlite, false));
    try std.testing.expectError(error.OutOfMemory, createTable(alloc, calendar_completions, .adx, false));
    try std.testing.expectError(error.OutOfMemory, createTableWithKey(alloc, calendar_completions, key, .sqlite, false));
    try std.testing.expectError(error.OutOfMemory, createIndex(alloc, idx, .sqlite, false));
}
