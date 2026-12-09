//! Schema snapshots — the serializable representation zorm's migration system
//! diffs against. A snapshot is captured from the comptime schema and written
//! to disk as JSON alongside each generated migration (à la Drizzle Kit's
//! `meta/*_snapshot.json`). Diffing snapshot N-1 against N yields migration N.
//!
//! Snapshots borrow string data from the comptime schema (static lifetime).
//! Rendered scalar defaults are allocated, so build snapshots with an arena
//! and free the arena to release everything.

const std = @import("std");
const schema = @import("schema.zig");
const ddl = @import("ddl.zig");

/// Bump when the on-disk snapshot layout changes incompatibly.
pub const format_version: u32 = 1;

pub const RefSnap = struct {
    table: []const u8,
    column: []const u8,
    on_delete: []const u8,
};

pub const ColumnSnap = struct {
    name: []const u8,
    type: []const u8, // SqlType keyword ("INTEGER", ...)
    not_null: bool,
    primary_key: bool,
    auto_increment: bool,
    unique: bool,
    /// Declared with `boolean()`. PostgreSQL, MySQL, MariaDB, and Oracle read it; a missing key means false.
    boolean: bool = false,
    default: ?[]const u8 = null, // rendered SQL literal/expr, or null
    references: ?RefSnap = null,
};

pub const TableSnap = struct {
    name: []const u8,
    columns: []const ColumnSnap,
    /// Ordered composite-key names. Missing JSON means empty, which keeps
    /// snapshots written before composite keys existed.
    primary_key: []const []const u8 = &.{},
};

pub const IndexSnap = struct {
    name: []const u8,
    table: []const u8,
    columns: []const []const u8,
    unique: bool,
};

pub const Snapshot = struct {
    format: u32 = format_version,
    tables: []const TableSnap,
    /// Defaulted so snapshots written before indexes existed still parse.
    indexes: []const IndexSnap = &.{},
};

fn columnSnap(alloc: std.mem.Allocator, col: schema.Column) !ColumnSnap {
    var default_str: ?[]const u8 = null;
    if (col.default_value != .none) {
        var buf: std.ArrayList(u8) = .empty;
        errdefer buf.deinit(alloc);
        try ddl.renderDefault(&buf, alloc, col.default_value);
        default_str = try buf.toOwnedSlice(alloc);
    }

    var ref: ?RefSnap = null;
    if (col.foreign_key) |fk| {
        ref = .{ .table = fk.table, .column = fk.column, .on_delete = fk.on_delete.ddl() };
    }

    return .{
        .name = col.name,
        .type = col.sql_type.ddl(),
        .not_null = col.not_null,
        .primary_key = col.primary_key,
        .auto_increment = col.auto_increment,
        .unique = col.is_unique,
        .boolean = col.is_boolean,
        .default = default_str,
        .references = ref,
    };
}

/// Capture a snapshot from a schema — a tuple/struct of table values,
/// e.g. `build(arena, .{ users, posts })`.
pub fn build(alloc: std.mem.Allocator, tables: anytype) !Snapshot {
    return buildWith(alloc, tables, .{});
}

/// Like `build`, but also captures a tuple of `schema.Index` values:
/// `buildWith(arena, .{ users, posts }, .{ users_by_email })`.
pub fn buildWith(alloc: std.mem.Allocator, tables: anytype, indexes: anytype) !Snapshot {
    return capture(alloc, tables, indexes, .{});
}

/// Like `buildWith`, and also records composite keys beside those tables.
/// `keys` is a tuple of `schema.PrimaryKey` values. A table with no matching
/// key keeps an empty `primary_key`.
pub fn buildKeyed(alloc: std.mem.Allocator, tables: anytype, indexes: anytype, keys: anytype) !Snapshot {
    return capture(alloc, tables, indexes, keys);
}

fn keyColumns(alloc: std.mem.Allocator, table_name: []const u8, keys: anytype) ![]const []const u8 {
    const key_fields = @typeInfo(@TypeOf(keys)).@"struct".fields;
    inline for (key_fields) |kf| {
        const key = @field(keys, kf.name);
        if (std.mem.eql(u8, key.table, table_name)) {
            const names = try alloc.alloc([]const u8, key.columns.len);
            for (key.columns, 0..) |col, i| names[i] = col.name;
            return names;
        }
    }
    return &.{};
}

fn capture(alloc: std.mem.Allocator, tables: anytype, indexes: anytype, keys: anytype) !Snapshot {
    const table_fields = @typeInfo(@TypeOf(tables)).@"struct".fields;

    var table_list = try alloc.alloc(TableSnap, table_fields.len);
    inline for (table_fields, 0..) |tf, ti| {
        const tbl = @field(tables, tf.name);
        const col_fields = @typeInfo(@TypeOf(tbl)).@"struct".fields;

        var cols = try alloc.alloc(ColumnSnap, col_fields.len);
        inline for (col_fields, 0..) |cf, ci| {
            cols[ci] = try columnSnap(alloc, @field(tbl, cf.name));
        }
        const table_name = schema.nameOf(tbl);
        table_list[ti] = .{
            .name = table_name,
            .columns = cols,
            .primary_key = try keyColumns(alloc, table_name, keys),
        };
    }

    const index_fields = @typeInfo(@TypeOf(indexes)).@"struct".fields;
    var index_list = try alloc.alloc(IndexSnap, index_fields.len);
    inline for (index_fields, 0..) |xf, xi| {
        const idx = @field(indexes, xf.name);
        const col_names = try alloc.alloc([]const u8, idx.columns.len);
        for (idx.columns, 0..) |c, ci| col_names[ci] = c.name;
        index_list[xi] = .{
            .name = idx.name,
            .table = idx.table,
            .columns = col_names,
            .unique = idx.is_unique,
        };
    }

    return .{ .tables = table_list, .indexes = index_list };
}

/// Serialize a snapshot to pretty JSON. Caller owns the result.
pub fn toJson(alloc: std.mem.Allocator, snap: Snapshot) ![]u8 {
    return std.json.Stringify.valueAlloc(alloc, snap, .{ .whitespace = .indent_2 });
}

/// Parse a snapshot from JSON. The returned `Parsed` owns its memory; call
/// `.deinit()` on it when done, and use `.value` for the `Snapshot`.
pub fn fromJson(alloc: std.mem.Allocator, json: []const u8) !std.json.Parsed(Snapshot) {
    return std.json.parseFromSlice(Snapshot, alloc, json, .{});
}

/// An empty snapshot (used as the "before" state for the very first migration).
pub const empty: Snapshot = .{ .tables = &.{} };

test "build then round-trip through JSON" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const users = schema.table("users", struct {
        id: schema.Column = schema.integer().primaryKey().autoIncrement(),
        email: schema.Column = schema.text().notNull().unique(),
        created_at: schema.Column = schema.integer().notNull().default(.{ .expr = "unixepoch()" }),
    });

    const snap = try build(a, .{users});
    try std.testing.expectEqual(@as(usize, 1), snap.tables.len);
    try std.testing.expectEqualStrings("users", snap.tables[0].name);
    try std.testing.expectEqualStrings("unixepoch()", snap.tables[0].columns[2].default.?);

    const json = try toJson(a, snap);
    var parsed = try fromJson(std.testing.allocator, json);
    defer parsed.deinit();

    try std.testing.expectEqualStrings("email", parsed.value.tables[0].columns[1].name);
    try std.testing.expect(parsed.value.tables[0].columns[1].unique);
}

test "buildWith captures indexes and round-trips" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const users = schema.table("users", struct {
        id: schema.Column = schema.integer().primaryKey(),
        email: schema.Column = schema.text().notNull(),
        name: schema.Column = schema.text(),
    });
    const by_email = schema.index("users_by_email", users, &.{users.email}).unique();

    const snap = try buildWith(a, .{users}, .{by_email});
    try std.testing.expectEqual(@as(usize, 1), snap.indexes.len);
    try std.testing.expectEqualStrings("users_by_email", snap.indexes[0].name);
    try std.testing.expect(snap.indexes[0].unique);

    const json = try toJson(a, snap);
    var parsed = try fromJson(std.testing.allocator, json);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("email", parsed.value.indexes[0].columns[0]);
}

test "snapshot JSON without an indexes field still parses" {
    const json =
        \\{"format":1,"tables":[{"name":"users","columns":[]}]}
    ;
    var parsed = try fromJson(std.testing.allocator, json);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 0), parsed.value.indexes.len);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.tables[0].primary_key.len);
}

test "composite key round-trips in column order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const completions = comptime schema.table("calendar_completions", struct {
        account_id: schema.Column = schema.text().notNull().references("accounts", "id").onDelete(.cascade),
        completion_key: schema.Column = schema.text().notNull(),
        completed_at: schema.Column = schema.integer().notNull().default(.{ .expr = "unixepoch()" }),
    });
    const key = schema.primaryKey(completions, &.{ completions.account_id, completions.completion_key });

    const snap = try buildKeyed(a, .{completions}, .{}, .{key});
    try std.testing.expectEqual(@as(usize, 2), snap.tables[0].primary_key.len);
    try std.testing.expectEqualStrings("account_id", snap.tables[0].primary_key[0]);
    try std.testing.expectEqualStrings("completion_key", snap.tables[0].primary_key[1]);

    const json = try toJson(a, snap);
    var parsed = try fromJson(std.testing.allocator, json);
    defer parsed.deinit();
    try std.testing.expectEqualStrings("account_id", parsed.value.tables[0].primary_key[0]);
    try std.testing.expectEqualStrings("completion_key", parsed.value.tables[0].primary_key[1]);
}

test "a key for another table leaves this table unkeyed" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const users = comptime schema.table("users", struct {
        id: schema.Column = schema.integer(),
        email: schema.Column = schema.text(),
    });
    const posts = comptime schema.table("posts", struct {
        id: schema.Column = schema.integer(),
        author_id: schema.Column = schema.integer(),
    });
    const posts_key = schema.primaryKey(posts, &.{ posts.id, posts.author_id });

    const snap = try buildKeyed(a, .{ users, posts }, .{}, .{posts_key});
    try std.testing.expectEqual(@as(usize, 0), snap.tables[0].primary_key.len);
    try std.testing.expectEqualStrings("id", snap.tables[1].primary_key[0]);
    try std.testing.expectEqualStrings("author_id", snap.tables[1].primary_key[1]);
}

test "a default frees its buffer when rendering runs out of memory" {
    const Budget = @import("budget.zig").Budget;
    var budget: Budget = .{ .parent = std.testing.allocator, .left = 0 };
    const col = schema.integer().default(.{ .int = 1 });
    try std.testing.expectError(error.OutOfMemory, columnSnap(budget.allocator(), col));
}
