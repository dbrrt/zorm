//! SQL dialects. Every render function takes a `Dialect`, so one declaration
//! renders for any target. The library still does not open a database.

const std = @import("std");
const schema = @import("schema.zig");

pub const Dialect = enum {
    /// SQLite and Cloudflare D1. Placeholders are `?`. Identifiers use `"`.
    sqlite,
    /// PostgreSQL. Placeholders are `$1`, `$2`, ... Identifiers use `"`.
    postgres,
    /// MySQL. Placeholders are `?`. Identifiers use backticks.
    /// `RETURNING` and `CREATE INDEX IF NOT EXISTS` are not emitted.
    mysql,
    /// MariaDB. Placeholders are `?`. Identifiers use backticks.
    /// `RETURNING` and `CREATE INDEX IF NOT EXISTS` are emitted.
    mariadb,
    /// Oracle Database. Placeholders are `:1`, `:2`, ... Identifiers use `"`.
    /// `RETURNING` is not emitted: the clause requires `INTO`.
    oracle,
    /// ClickHouse. Statement placeholders are `{p1: Int64}`, `{p2: String}`, …
    /// written by the query builder from the bound value. Identifiers use backticks.
    /// `RETURNING` is not emitted. Tables use `ENGINE = MergeTree()`.
    clickhouse,
    /// Db2. Placeholders are `?`. Identifiers use `"`. Integers are `BIGINT`
    /// because `INTEGER` is four bytes. `CREATE INDEX` omits `IF NOT EXISTS`.
    /// `RETURNING` is not emitted: Db2 reads new rows from `FINAL TABLE`.
    db2,
    /// BigQuery Standard SQL. Placeholders are `@p1`, `@p2`, …. Identifiers
    /// use backticks. Types are `INT64`, `FLOAT64`, `STRING`, `BYTES`, and
    /// `BOOL`. A primary key is a table constraint marked `NOT ENFORCED`.
    /// `UNIQUE`, `REFERENCES`, and autoincrement are omitted. `RETURNING`
    /// is not emitted.
    bigquery,
    /// Azure Cosmos DB NoSQL, the SQL API. Placeholders are `@p1`, `@p2`, ….
    /// Identifiers are bare, and a column is `table.column`. `FROM` repeats
    /// the container (`FROM users AS users`). Inequality is `!=`. `OFFSET`
    /// and `LIMIT` are written together. There is no SQL DDL or DML.
    cosmos,
    /// Azure Data Explorer. The statement is KQL, not SQL. Parameters are
    /// declared with `declare query_parameters(p1:string);` and named in the
    /// query. A table is `.create table name (col:type, ...)`. There is no
    /// index, join, or DML statement.
    adx,

    /// Append the placeholder for the `index`-th bound value (1-based).
    /// ClickHouse parameters include a type, so `query.zig` writes `{pN: Type}`
    /// itself. This arm writes only the parameter name.
    pub fn writePlaceholder(self: Dialect, buf: *std.ArrayList(u8), alloc: std.mem.Allocator, index: usize) !void {
        switch (self) {
            .sqlite, .mysql, .mariadb, .db2 => try buf.append(alloc, '?'),
            .postgres => try buf.print(alloc, "${d}", .{index}),
            .oracle => try buf.print(alloc, ":{d}", .{index}),
            .clickhouse => try buf.print(alloc, "{{p{d}}}", .{index}),
            .bigquery, .cosmos => try buf.print(alloc, "@p{d}", .{index}),
            .adx => try buf.print(alloc, "p{d}", .{index}),
        }
    }

    /// A constant for an empty AND (true) or OR (false) group.
    pub fn constant(self: Dialect, value: bool) []const u8 {
        return switch (self) {
            .sqlite => if (value) "1" else "0",
            .postgres, .mysql, .mariadb, .oracle, .db2, .bigquery => if (value) "TRUE" else "FALSE",
            .clickhouse, .cosmos, .adx => if (value) "true" else "false",
        };
    }

    /// The column type keyword. SQLite stores a boolean as INTEGER.
    pub fn typeName(self: Dialect, sql_type: schema.SqlType, is_boolean: bool) []const u8 {
        return switch (self) {
            .sqlite => sql_type.ddl(),
            .postgres => if (is_boolean) "BOOLEAN" else switch (sql_type) {
                .integer => "INTEGER",
                .real => "DOUBLE PRECISION",
                .text => "TEXT",
                .blob => "BYTEA",
            },
            .mysql, .mariadb => if (is_boolean) "BOOLEAN" else switch (sql_type) {
                .integer => "INTEGER",
                .real => "DOUBLE",
                .text => "TEXT",
                .blob => "BLOB",
            },
            // Oracle has no TEXT or BIGINT. VARCHAR2(4000) is the default max.
            .oracle => if (is_boolean) "BOOLEAN" else switch (sql_type) {
                .integer => "INTEGER",
                .real => "BINARY_DOUBLE",
                .text => "VARCHAR2(4000)",
                .blob => "BLOB",
            },
            // Native names. INTEGER is Int32 and REAL is Float32, and zorm
            // integers are i64. ClickHouse has no separate blob type.
            .clickhouse => if (is_boolean) "Bool" else switch (sql_type) {
                .integer => "Int64",
                .real => "Float64",
                .text, .blob => "String",
            },
            // INTEGER is four bytes. VARCHAR needs a length; 1000 fits a
            // default 4K index key, so a unique text column and the journal
            // tag can use it. BLOB's default length is 1M.
            .db2 => if (is_boolean) "BOOLEAN" else switch (sql_type) {
                .integer => "BIGINT",
                .real => "DOUBLE",
                .text => "VARCHAR(1000)",
                .blob => "BLOB",
            },
            .bigquery => if (is_boolean) "BOOL" else switch (sql_type) {
                .integer => "INT64",
                .real => "FLOAT64",
                .text => "STRING",
                .blob => "BYTES",
            },
            // Cosmos DB items are JSON. These names are the value kinds.
            .cosmos => if (is_boolean) "bool" else switch (sql_type) {
                .integer, .real => "number",
                .text, .blob => "string",
            },
            .adx => if (is_boolean) "bool" else switch (sql_type) {
                .integer => "long",
                .real => "real",
                .text => "string",
                .blob => "dynamic",
            },
        };
    }

    /// A rendered default literal in this dialect. PostgreSQL, MySQL,
    /// MariaDB, and Oracle spell the integers 1 and 0 on a boolean column
    /// `TRUE` and `FALSE`. ClickHouse spells them `true` and `false`.
    pub fn defaultLiteral(self: Dialect, is_boolean: bool, rendered: []const u8) []const u8 {
        switch (self) {
            .postgres, .mysql, .mariadb, .oracle, .db2, .bigquery => if (is_boolean) {
                if (std.mem.eql(u8, rendered, "1")) return "TRUE";
                if (std.mem.eql(u8, rendered, "0")) return "FALSE";
            },
            .clickhouse, .cosmos, .adx => if (is_boolean) {
                if (std.mem.eql(u8, rendered, "1")) return "true";
                if (std.mem.eql(u8, rendered, "0")) return "false";
            },
            .sqlite => {},
        }
        return rendered;
    }

    /// MySQL rejects `RETURNING`. Oracle's clause requires `INTO`, which this
    /// statement has no target for. ClickHouse requires `RETURNING (SELECT ...)`.
    /// MariaDB 10.5+ accepts a bare `RETURNING`.
    pub fn supportsReturning(self: Dialect) bool {
        return switch (self) {
            .mysql, .oracle, .clickhouse, .db2, .bigquery, .cosmos, .adx => false,
            .sqlite, .postgres, .mariadb => true,
        };
    }

    /// Quote one identifier. SQLite, PostgreSQL, and Oracle use `"`.
    /// MySQL, MariaDB, and ClickHouse use backticks.
    pub fn writeIdent(self: Dialect, buf: *std.ArrayList(u8), alloc: std.mem.Allocator, name: []const u8) !void {
        // Cosmos double quotes are string literals. ADX quotes only special
        // names. zorm identifiers are plain, so both stay bare.
        const mark: ?u8 = switch (self) {
            .sqlite, .postgres, .oracle, .db2 => '"',
            .mysql, .mariadb, .clickhouse, .bigquery => '`',
            .cosmos, .adx => null,
        };
        if (mark) |quote| {
            try buf.append(alloc, quote);
            try buf.appendSlice(alloc, name);
            try buf.append(alloc, quote);
        } else {
            try buf.appendSlice(alloc, name);
        }
    }

    /// Close a `CREATE TABLE`. ClickHouse adds `ENGINE = MergeTree()` and
    /// `ORDER BY` the primary-key columns, or `ORDER BY tuple()` when the
    /// table has no key. One key is a bare identifier. Several are parenthesized.
    pub fn writeCreateTableEnd(self: Dialect, buf: *std.ArrayList(u8), alloc: std.mem.Allocator, order: []const []const u8, trailing_newline: bool) !void {
        if (self == .adx) {
            try buf.append(alloc, ')');
            if (trailing_newline) try buf.append(alloc, '\n');
            return;
        }
        if (self == .bigquery and order.len > 0) {
            if (buf.items.len > 0 and buf.items[buf.items.len - 1] == '\n') {
                buf.items[buf.items.len - 1] = ',';
                try buf.append(alloc, '\n');
            }
            try buf.appendSlice(alloc, "  PRIMARY KEY (");
            for (order, 0..) |name, i| {
                if (i > 0) try buf.appendSlice(alloc, ", ");
                try self.writeIdent(buf, alloc, name);
            }
            try buf.appendSlice(alloc, ") NOT ENFORCED\n");
        }
        if (self != .clickhouse) {
            try buf.appendSlice(alloc, ");");
        } else {
            try buf.appendSlice(alloc, ")\nENGINE = MergeTree()\nORDER BY ");
            switch (order.len) {
                0 => try buf.appendSlice(alloc, "tuple()"),
                1 => try self.writeIdent(buf, alloc, order[0]),
                else => {
                    try buf.append(alloc, '(');
                    for (order, 0..) |name, i| {
                        if (i > 0) try buf.appendSlice(alloc, ", ");
                        try self.writeIdent(buf, alloc, name);
                    }
                    try buf.append(alloc, ')');
                },
            }
            try buf.append(alloc, ';');
        }
        if (trailing_newline) try buf.append(alloc, '\n');
    }

    /// Finish a `CREATE INDEX`. ClickHouse data skipping indexes take
    /// `TYPE minmax GRANULARITY 1`.
    pub fn writeIndexTail(self: Dialect, buf: *std.ArrayList(u8), alloc: std.mem.Allocator) !void {
        try buf.append(alloc, ')');
        if (self == .clickhouse) try buf.appendSlice(alloc, " TYPE minmax GRANULARITY 1");
        try buf.append(alloc, ';');
    }
};

/// Everything needed to render one column definition. `default` is an
/// already-rendered literal or expression.
pub const ColumnParts = struct {
    name: []const u8,
    sql_type: schema.SqlType,
    is_boolean: bool = false,
    not_null: bool,
    primary_key: bool,
    auto_increment: bool,
    unique: bool,
    default: ?[]const u8 = null,
    ref_table: ?[]const u8 = null,
    ref_column: []const u8 = "",
    on_delete: []const u8 = "NO ACTION",
};

/// Append `"name" TYPE ...` for one column.
pub fn writeColumn(dialect: Dialect, buf: *std.ArrayList(u8), alloc: std.mem.Allocator, c: ColumnParts) !void {
    try dialect.writeIdent(buf, alloc, c.name);
    if (dialect == .adx) {
        try buf.append(alloc, ':');
        try buf.appendSlice(alloc, dialect.typeName(c.sql_type, c.is_boolean));
        return;
    }
    try buf.append(alloc, ' ');
    try buf.appendSlice(alloc, dialect.typeName(c.sql_type, c.is_boolean));
    // Cosmos items have no column constraints. The SQL API has no DDL.
    if (dialect == .cosmos) return;

    if (c.primary_key) {
        switch (dialect) {
            .sqlite => {
                try buf.appendSlice(alloc, " PRIMARY KEY");
                if (c.auto_increment) try buf.appendSlice(alloc, " AUTOINCREMENT");
            },
            .postgres, .oracle, .db2 => {
                if (c.auto_increment) try buf.appendSlice(alloc, " GENERATED BY DEFAULT AS IDENTITY");
                try buf.appendSlice(alloc, " PRIMARY KEY");
            },
            .mysql, .mariadb => {
                try buf.appendSlice(alloc, " PRIMARY KEY");
                if (c.auto_increment) try buf.appendSlice(alloc, " AUTO_INCREMENT");
            },
            // ClickHouse has no autoincrement. The key is not unique.
            .clickhouse => try buf.appendSlice(alloc, " PRIMARY KEY"),
            // BigQuery rejects a column-level key. The table constraint is
            // written when the CREATE TABLE closes.
            .bigquery => if (c.not_null) try buf.appendSlice(alloc, " NOT NULL"),
            .cosmos, .adx => {},
        }
    } else {
        if (c.not_null) try buf.appendSlice(alloc, " NOT NULL");
        // UNIQUE on a ClickHouse or BigQuery column is a syntax error.
        if (c.unique and dialect != .clickhouse and dialect != .bigquery) try buf.appendSlice(alloc, " UNIQUE");
    }

    if (c.default) |d| try buf.print(alloc, " DEFAULT {s}", .{dialect.defaultLiteral(c.is_boolean, d)});

    // Column-level REFERENCES is outside the ClickHouse column grammar.
    if (dialect != .clickhouse and dialect != .bigquery) {
        if (c.ref_table) |table| {
            try buf.appendSlice(alloc, " REFERENCES ");
            try dialect.writeIdent(buf, alloc, table);
            try buf.append(alloc, '(');
            try dialect.writeIdent(buf, alloc, c.ref_column);
            try buf.append(alloc, ')');
            if (!std.mem.eql(u8, c.on_delete, "NO ACTION")) {
                try buf.print(alloc, " ON DELETE {s}", .{c.on_delete});
            }
        }
    }
}

test "placeholders follow the dialect" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.sqlite.writePlaceholder(&buf, alloc, 3);
    try Dialect.postgres.writePlaceholder(&buf, alloc, 3);
    try std.testing.expectEqualStrings("?$3", buf.items);
}

test "postgres spells boolean defaults TRUE and FALSE" {
    try std.testing.expectEqualStrings("TRUE", Dialect.postgres.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("1", Dialect.sqlite.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("1", Dialect.postgres.defaultLiteral(false, "1"));
}

test "mysql and mariadb use question marks, TRUE and FALSE, and backticks" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.mysql.writePlaceholder(&buf, alloc, 1);
    try Dialect.mariadb.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings("??", buf.items);

    try std.testing.expectEqualStrings("TRUE", Dialect.mysql.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("FALSE", Dialect.mariadb.defaultLiteral(true, "0"));
    try std.testing.expectEqualStrings("TRUE", Dialect.mysql.constant(true));
    try std.testing.expectEqualStrings("FALSE", Dialect.mariadb.constant(false));
    try std.testing.expect(!Dialect.mysql.supportsReturning());
    try std.testing.expect(Dialect.mariadb.supportsReturning());

    buf.clearRetainingCapacity();
    try Dialect.mysql.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("`users`", buf.items);
}

test "oracle binds with colon numbers and quotes identifiers" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.oracle.writePlaceholder(&buf, alloc, 1);
    try Dialect.oracle.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings(":1:2", buf.items);
    try std.testing.expectEqualStrings("TRUE", Dialect.oracle.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("FALSE", Dialect.oracle.constant(false));
    try std.testing.expect(!Dialect.oracle.supportsReturning());
    try std.testing.expectEqualStrings("VARCHAR2(4000)", Dialect.oracle.typeName(.text, false));
    try std.testing.expectEqualStrings("BINARY_DOUBLE", Dialect.oracle.typeName(.real, false));
    buf.clearRetainingCapacity();
    try Dialect.oracle.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("\"users\"", buf.items);
}

test "clickhouse uses native types, backticks, and lowercase booleans" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.clickhouse.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("`users`", buf.items);
    buf.clearRetainingCapacity();
    try Dialect.clickhouse.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings("{p2}", buf.items);
    try std.testing.expectEqualStrings("true", Dialect.clickhouse.constant(true));
    try std.testing.expectEqualStrings("false", Dialect.clickhouse.constant(false));
    try std.testing.expectEqualStrings("true", Dialect.clickhouse.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("false", Dialect.clickhouse.defaultLiteral(true, "0"));
    try std.testing.expectEqualStrings("Int64", Dialect.clickhouse.typeName(.integer, false));
    try std.testing.expectEqualStrings("Float64", Dialect.clickhouse.typeName(.real, false));
    try std.testing.expectEqualStrings("String", Dialect.clickhouse.typeName(.text, false));
    try std.testing.expectEqualStrings("String", Dialect.clickhouse.typeName(.blob, false));
    try std.testing.expectEqualStrings("Bool", Dialect.clickhouse.typeName(.integer, true));
    try std.testing.expect(!Dialect.clickhouse.supportsReturning());
}

test "db2 uses BIGINT, VARCHAR(1000), question marks, and quoted identifiers" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.db2.writePlaceholder(&buf, alloc, 1);
    try Dialect.db2.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings("??", buf.items);
    try std.testing.expectEqualStrings("TRUE", Dialect.db2.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("FALSE", Dialect.db2.constant(false));
    try std.testing.expect(!Dialect.db2.supportsReturning());
    try std.testing.expectEqualStrings("BIGINT", Dialect.db2.typeName(.integer, false));
    try std.testing.expectEqualStrings("DOUBLE", Dialect.db2.typeName(.real, false));
    try std.testing.expectEqualStrings("VARCHAR(1000)", Dialect.db2.typeName(.text, false));
    try std.testing.expectEqualStrings("BLOB", Dialect.db2.typeName(.blob, false));
    try std.testing.expectEqualStrings("BOOLEAN", Dialect.db2.typeName(.integer, true));
    buf.clearRetainingCapacity();
    try Dialect.db2.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("\"users\"", buf.items);
}

test "bigquery uses standard types, named parameters, and backticks" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.bigquery.writePlaceholder(&buf, alloc, 1);
    try Dialect.bigquery.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings("@p1@p2", buf.items);
    try std.testing.expectEqualStrings("TRUE", Dialect.bigquery.defaultLiteral(true, "1"));
    try std.testing.expectEqualStrings("FALSE", Dialect.bigquery.constant(false));
    try std.testing.expect(!Dialect.bigquery.supportsReturning());
    try std.testing.expectEqualStrings("INT64", Dialect.bigquery.typeName(.integer, false));
    try std.testing.expectEqualStrings("FLOAT64", Dialect.bigquery.typeName(.real, false));
    try std.testing.expectEqualStrings("STRING", Dialect.bigquery.typeName(.text, false));
    try std.testing.expectEqualStrings("BYTES", Dialect.bigquery.typeName(.blob, false));
    try std.testing.expectEqualStrings("BOOL", Dialect.bigquery.typeName(.integer, true));
    buf.clearRetainingCapacity();
    try Dialect.bigquery.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("`users`", buf.items);
}

test "cosmos uses bare names, @ parameters, and lowercase booleans" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.cosmos.writePlaceholder(&buf, alloc, 1);
    try Dialect.cosmos.writePlaceholder(&buf, alloc, 2);
    try std.testing.expectEqualStrings("@p1@p2", buf.items);
    try std.testing.expectEqualStrings("true", Dialect.cosmos.constant(true));
    try std.testing.expectEqualStrings("false", Dialect.cosmos.defaultLiteral(true, "0"));
    try std.testing.expect(!Dialect.cosmos.supportsReturning());
    try std.testing.expectEqualStrings("number", Dialect.cosmos.typeName(.integer, false));
    try std.testing.expectEqualStrings("string", Dialect.cosmos.typeName(.text, false));
    try std.testing.expectEqualStrings("bool", Dialect.cosmos.typeName(.integer, true));
    buf.clearRetainingCapacity();
    try Dialect.cosmos.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("users", buf.items);
}

test "adx uses bare names and KQL types" {
    const alloc = std.testing.allocator;
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(alloc);
    try Dialect.adx.writePlaceholder(&buf, alloc, 1);
    try std.testing.expectEqualStrings("p1", buf.items);
    try std.testing.expectEqualStrings("true", Dialect.adx.constant(true));
    try std.testing.expectEqualStrings("false", Dialect.adx.constant(false));
    try std.testing.expect(!Dialect.adx.supportsReturning());
    try std.testing.expectEqualStrings("long", Dialect.adx.typeName(.integer, false));
    try std.testing.expectEqualStrings("real", Dialect.adx.typeName(.real, false));
    try std.testing.expectEqualStrings("string", Dialect.adx.typeName(.text, false));
    try std.testing.expectEqualStrings("dynamic", Dialect.adx.typeName(.blob, false));
    try std.testing.expectEqualStrings("bool", Dialect.adx.typeName(.integer, true));
    buf.clearRetainingCapacity();
    try Dialect.adx.writeIdent(&buf, alloc, "users");
    try std.testing.expectEqualStrings("users", buf.items);
    buf.clearRetainingCapacity();
    try Dialect.adx.writeCreateTableEnd(&buf, alloc, &.{}, false);
    try std.testing.expectEqualStrings(")", buf.items);
    buf.clearRetainingCapacity();
    try Dialect.adx.writeCreateTableEnd(&buf, alloc, &.{}, true);
    try std.testing.expectEqualStrings(")\n", buf.items);
}
