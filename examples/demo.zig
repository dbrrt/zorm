//! End-to-end walkthrough of zorm. Run with `zig build demo`.
//!
//! Shows: schema declaration -> DDL -> JSON snapshot -> migration generation
//! (initial + an evolution) -> applying migrations through an Executor.
//! Query rendering is a separate wave and is not part of this walkthrough.

const std = @import("std");
const zorm = @import("zorm");

const print = std.debug.print;

fn banner(title: []const u8) void {
    print("\n\x1b[1m== {s} ==\x1b[0m\n", .{title});
}

const Column = zorm.Column;

// --- Schema v1 --------------------------------------------------------------
const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
    name: Column = zorm.text(),
    created_at: Column = zorm.integer().notNull().default(.{ .expr = "unixepoch()" }),
});

const posts = zorm.table("posts", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    author_id: Column = zorm.integer().notNull().references("users", "id").onDelete(.cascade),
    title: Column = zorm.text().notNull(),
    published: Column = zorm.boolean().notNull().default(.{ .int = 0 }),
});

// Indexes are declared next to the schema and fed to the snapshot/diff engine.
const posts_by_author = zorm.index("posts_by_author", posts, &.{posts.author_id});

// --- Schema v2: users gains an "age" column and a new index -----------------
const users_v2 = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
    name: Column = zorm.text(),
    created_at: Column = zorm.integer().notNull().default(.{ .expr = "unixepoch()" }),
    age: Column = zorm.integer(),
});
const users_by_name = zorm.index("users_by_name", users_v2, &.{users_v2.name});

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    // 1. DDL from the schema.
    banner("CREATE TABLE (from schema)");
    inline for (.{ users, posts }) |tbl| {
        const sql = try zorm.createTable(alloc, tbl, .sqlite, true);
        defer alloc.free(sql);
        print("{s}\n", .{sql});
    }
    const idx_sql = try zorm.createIndex(alloc, posts_by_author, .sqlite, true);
    defer alloc.free(idx_sql);
    print("{s}\n", .{idx_sql});

    // 2. Snapshots (use an arena — snapshots borrow from their allocator).
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    const snap_v1 = try zorm.buildSnapshotWith(a, .{ users, posts }, .{posts_by_author});
    const snap_v2 = try zorm.buildSnapshotWith(a, .{ users_v2, posts }, .{ posts_by_author, users_by_name });

    banner("Snapshot v1 (JSON, written next to the migration)");
    const snap_json = try zorm.snapshot.toJson(a, snap_v1);
    print("{s}\n", .{snap_json});

    // 3. Generate migrations by diffing snapshots.
    banner("Migration 0001 (empty -> v1)");
    const mig_0001 = try zorm.generateMigration(alloc, zorm.snapshot.empty, snap_v1, .sqlite);
    defer alloc.free(mig_0001);
    print("{s}", .{mig_0001});

    banner("Migration 0002 (v1 -> v2, adds users.age + users_by_name index)");
    const mig_0002 = try zorm.generateMigration(alloc, snap_v1, snap_v2, .sqlite);
    defer alloc.free(mig_0002);
    print("{s}", .{mig_0002});

    // 4. Apply migrations through an Executor (idempotent via the journal).
    banner("Applying migrations");
    var mem = zorm.migrate.MemoryExecutor.init(alloc);
    defer mem.deinit();

    const migrations = [_]zorm.Migration{
        .{ .tag = "0001_init", .up_sql = mig_0001 },
        .{ .tag = "0002_add_age", .up_sql = mig_0002 },
    };
    const now: i64 = 1_752_624_000; // 2025-07-16, illustrative fixed timestamp
    const first = try zorm.applyMigrations(mem.executor(), .sqlite, &migrations, now);
    print("first run : applied={d} skipped={d}\n", .{ first.applied, first.skipped });
    const second = try zorm.applyMigrations(mem.executor(), .sqlite, &migrations, now);
    print("second run: applied={d} skipped={d} (idempotent)\n", .{ second.applied, second.skipped });

    print("\n\x1b[32mzorm demo complete.\x1b[0m\n", .{});
}
