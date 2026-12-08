//! Schema definition DSL — the Drizzle-inspired, comptime part of zorm.
//!
//! A table is declared with `table("name", .{ ... })` where each field is a
//! `Column` produced by a type constructor (`integer()`, `text()`, ...) and
//! refined with chainable modifiers (`.primaryKey()`, `.notNull()`, ...).
//!
//!     const users = zorm.table("users", .{
//!         .id    = zorm.integer().primaryKey().autoIncrement(),
//!         .email = zorm.text().notNull().unique(),
//!         .name  = zorm.text(),
//!     });
//!
//! The resulting value is a plain struct whose fields are `Column`s, so a
//! column can be referenced type-safely as `users.email` in queries.

const std = @import("std");

/// Storage classes understood by the SQLite dialect zorm targets (D1).
pub const SqlType = enum {
    integer,
    real,
    text,
    blob,

    pub fn ddl(self: SqlType) []const u8 {
        return switch (self) {
            .integer => "INTEGER",
            .real => "REAL",
            .text => "TEXT",
            .blob => "BLOB",
        };
    }

    pub fn fromDdl(keyword: []const u8) SqlType {
        if (std.mem.eql(u8, keyword, "REAL")) return .real;
        if (std.mem.eql(u8, keyword, "TEXT")) return .text;
        if (std.mem.eql(u8, keyword, "BLOB")) return .blob;
        return .integer;
    }
};

/// A column default. `expr` is emitted verbatim (e.g. "CURRENT_TIMESTAMP"),
/// while the scalar variants are rendered as SQL literals.
pub const Default = union(enum) {
    none,
    int: i64,
    real: f64,
    text: []const u8,
    expr: []const u8,
};

pub const ForeignKeyAction = enum {
    no_action,
    cascade,
    set_null,
    restrict,

    pub fn ddl(self: ForeignKeyAction) []const u8 {
        return switch (self) {
            .no_action => "NO ACTION",
            .cascade => "CASCADE",
            .set_null => "SET NULL",
            .restrict => "RESTRICT",
        };
    }
};

pub const ForeignKey = struct {
    table: []const u8,
    column: []const u8,
    on_delete: ForeignKeyAction = .no_action,
};

/// A single column. Field/table names are filled in by `table()`; everything
/// else is set through the chainable builder methods. Values are copied by the
/// builders, so definitions compose cleanly at comptime.
pub const Column = struct {
    name: []const u8 = "",
    table: []const u8 = "",
    sql_type: SqlType,
    not_null: bool = false,
    primary_key: bool = false,
    auto_increment: bool = false,
    is_unique: bool = false,
    /// Set by `boolean()`. SQLite stores it as INTEGER; PostgreSQL as BOOLEAN.
    is_boolean: bool = false,
    default_value: Default = .none,
    foreign_key: ?ForeignKey = null,

    pub fn primaryKey(self: Column) Column {
        var c = self;
        c.primary_key = true;
        c.not_null = true;
        return c;
    }

    pub fn autoIncrement(self: Column) Column {
        var c = self;
        c.auto_increment = true;
        return c;
    }

    pub fn notNull(self: Column) Column {
        var c = self;
        c.not_null = true;
        return c;
    }

    pub fn unique(self: Column) Column {
        var c = self;
        c.is_unique = true;
        return c;
    }

    pub fn default(self: Column, value: Default) Column {
        var c = self;
        c.default_value = value;
        return c;
    }

    pub fn references(self: Column, target_table: []const u8, target_column: []const u8) Column {
        var c = self;
        c.foreign_key = .{ .table = target_table, .column = target_column };
        return c;
    }

    pub fn onDelete(self: Column, action: ForeignKeyAction) Column {
        var c = self;
        if (c.foreign_key) |*fk| fk.on_delete = action;
        return c;
    }
};

/// A (possibly unique, possibly multi-column) index on a table. Declared
/// separately from the table since a table is a struct whose fields must all be
/// `Column`s:
///
///     const users_by_email = index("users_by_email", users, &.{users.email}).unique();
///
/// Like a table declaration, an Index borrows its column list, so declare it at
/// the same scope as the schema. Indexes are picked up by DDL generation and by
/// the snapshot/diff engine.
pub const Index = struct {
    name: []const u8,
    table: []const u8,
    columns: []const Column,
    is_unique: bool = false,

    pub fn unique(self: Index) Index {
        var i = self;
        i.is_unique = true;
        return i;
    }
};

/// Build an index over one or more columns of `tbl`. You pass the columns
/// themselves (`users.email`), not strings, so a typo is a compile error.
pub fn index(name: []const u8, tbl: anytype, cols: []const Column) Index {
    return .{ .name = name, .table = nameOf(tbl), .columns = cols };
}

/// A primary key of two or more columns of one table. Declared beside the
/// table, the same way an index is. A single-column primary key stays the
/// column flag from `primaryKey()`.
pub const PrimaryKey = struct {
    table: []const u8,
    columns: []const Column,
};

/// Name two or more columns of `tbl` as its primary key. A shorter list, or a
/// column from another table, fails before the program runs.
pub fn primaryKey(comptime tbl: anytype, comptime cols: anytype) PrimaryKey {
    comptime {
        const table_name = nameOf(tbl);
        if (cols.len < 2) @compileError("primary key needs at least two columns");
        for (cols) |col| {
            if (!std.mem.eql(u8, col.table, table_name)) {
                @compileError("column \"" ++ col.name ++ "\" is not on table \"" ++ table_name ++ "\"");
            }
        }
    }
    return .{ .table = nameOf(tbl), .columns = cols };
}

// ---- Type constructors -----------------------------------------------------

pub fn integer() Column {
    return .{ .sql_type = .integer };
}

pub fn real() Column {
    return .{ .sql_type = .real };
}

pub fn text() Column {
    return .{ .sql_type = .text };
}

pub fn blob() Column {
    return .{ .sql_type = .blob };
}

/// SQLite has no native boolean; it is stored as INTEGER 0/1.
pub fn boolean() Column {
    return .{ .sql_type = .integer, .is_boolean = true };
}

/// Declare a table. `Schema` is a struct type whose fields are `Column`s with
/// a column constructor as their default value:
///
///     const users = table("users", struct {
///         id:    Column = integer().primaryKey().autoIncrement(),
///         email: Column = text().notNull().unique(),
///     });
///
/// Returns an instance of `Schema` with each column's `name`/`table` filled in,
/// so a column can be referenced directly as `users.email`.
pub fn table(comptime table_name: []const u8, comptime Schema: type) Schema {
    var result: Schema = .{};
    inline for (@typeInfo(Schema).@"struct".fields) |field| {
        if (field.type != Column) {
            @compileError("table \"" ++ table_name ++ "\": field \"" ++ field.name ++
                "\" is not a Column — declare it as `" ++ field.name ++ ": Column = integer()...`");
        }
        @field(result, field.name).name = field.name;
        @field(result, field.name).table = table_name;
    }
    return result;
}

/// The declared name of a table value.
pub fn nameOf(tbl: anytype) []const u8 {
    const fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;
    if (fields.len == 0) @compileError("table has no columns");
    return @field(tbl, fields[0].name).table;
}

test "table populates column and table names" {
    const users = table("users", struct {
        id: Column = integer().primaryKey().autoIncrement(),
        email: Column = text().notNull().unique(),
    });

    try std.testing.expectEqualStrings("users", nameOf(users));
    try std.testing.expectEqualStrings("id", users.id.name);
    try std.testing.expectEqualStrings("users", users.email.table);
    try std.testing.expect(users.id.primary_key);
    try std.testing.expect(users.id.not_null); // implied by primaryKey()
    try std.testing.expect(users.id.auto_increment);
    try std.testing.expect(users.email.is_unique);
}

test "index captures table and column names" {
    const users = table("users", struct {
        id: Column = integer().primaryKey(),
        email: Column = text().notNull(),
        name: Column = text(),
    });
    const by_email = index("users_by_email", users, &.{users.email}).unique();
    try std.testing.expectEqualStrings("users_by_email", by_email.name);
    try std.testing.expectEqualStrings("users", by_email.table);
    try std.testing.expect(by_email.is_unique);
    try std.testing.expectEqual(@as(usize, 1), by_email.columns.len);
    try std.testing.expectEqualStrings("email", by_email.columns[0].name);

    const composite = index("users_name_email", users, &.{ users.name, users.email });
    try std.testing.expect(!composite.is_unique);
    try std.testing.expectEqual(@as(usize, 2), composite.columns.len);
}

test "boolean columns are stored as integers" {
    try std.testing.expectEqual(SqlType.integer, boolean().sql_type);
}

test "fromDdl maps the storage classes and treats an unknown keyword as integer" {
    try std.testing.expectEqual(SqlType.real, SqlType.fromDdl("REAL"));
    try std.testing.expectEqual(SqlType.text, SqlType.fromDdl("TEXT"));
    try std.testing.expectEqual(SqlType.blob, SqlType.fromDdl("BLOB"));
    try std.testing.expectEqual(SqlType.integer, SqlType.fromDdl("INTEGER"));
    try std.testing.expectEqual(SqlType.integer, SqlType.fromDdl("NUMERIC"));
}

test "on-delete actions spell SET NULL and RESTRICT" {
    try std.testing.expectEqualStrings("SET NULL", ForeignKeyAction.set_null.ddl());
    try std.testing.expectEqualStrings("RESTRICT", ForeignKeyAction.restrict.ddl());
    try std.testing.expectEqualStrings("NO ACTION", ForeignKeyAction.no_action.ddl());

    const posts = table("posts", struct {
        id: Column = integer().primaryKey(),
        author: Column = integer().references("users", "id").onDelete(.set_null),
    });
    try std.testing.expectEqual(ForeignKeyAction.set_null, posts.author.foreign_key.?.on_delete);
    try std.testing.expect(integer().default_value == .none);
    try std.testing.expect(integer().default(.{ .int = 1 }).default_value == .int);
    try std.testing.expect(integer().onDelete(.cascade).foreign_key == null);
}

test "foreign key with on-delete action" {
    const posts = table("posts", struct {
        id: Column = integer().primaryKey(),
        author: Column = integer().notNull().references("users", "id").onDelete(.cascade),
    });
    const fk = posts.author.foreign_key.?;
    try std.testing.expectEqualStrings("users", fk.table);
    try std.testing.expectEqualStrings("id", fk.column);
    try std.testing.expectEqual(ForeignKeyAction.cascade, fk.on_delete);
}
