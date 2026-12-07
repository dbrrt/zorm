//! A notes app on SQLite, from an empty file to a migrated database.
//! Run with `zig build example`.
//!
//! 1. Open the connection.
//! 2. Declare the schema twice and diff it into two migrations.
//! 3. Apply them. Run it again and both are skipped.
//! 4. Insert and select through the same declarations.

const std = @import("std");
const zorm = @import("zorm");
const schema = @import("schema.zig");
const sqlite = @import("sqlite.zig");

const print = std.debug.print;

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    // 1. Open the connection.
    var db = try sqlite.Db.open(alloc, "zorm-notes.db");
    defer db.close();
    print("connected to zorm-notes.db\n", .{});

    // 2. Snapshots borrow from their allocator, so use an arena.
    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    const v1 = try zorm.buildSnapshot(a, .{schema.notes_v1});
    const v2 = try zorm.buildSnapshotWith(a, .{schema.notes}, .{schema.notes_by_title});

    const init_sql = try zorm.generateMigration(a, zorm.snapshot.empty, v1, .sqlite);
    const pinned_sql = try zorm.generateMigration(a, v1, v2, .sqlite);
    print("\n0001_init\n{s}\n0002_add_pinned\n{s}\n", .{ init_sql, pinned_sql });

    // 3. Apply through the connection. A tag that already ran is skipped.
    const migrations = [_]zorm.Migration{
        .{ .tag = "0001_init", .up_sql = init_sql },
        .{ .tag = "0002_add_pinned", .up_sql = pinned_sql },
    };
    var now_stmt = try db.prepare(.{ .sql = @constCast("SELECT unixepoch()"), .params = &.{} });
    defer now_stmt.deinit();
    _ = try now_stmt.step();
    const now = now_stmt.int(0);

    const report = try zorm.applyMigrations(db.executor(), .sqlite, &migrations, now);
    print("applied={d} skipped={d}\n", .{ report.applied, report.skipped });

    // 4. Use the migrated database. Start clean so every run prints the same.
    var clear = zorm.delete(alloc, schema.notes);
    defer clear.deinit();
    var cleared = try clear.toSql(.sqlite);
    defer cleared.deinit(alloc);
    try db.run(cleared);

    const rows = [_]struct { title: []const u8, body: []const u8, pinned: bool }{
        .{ .title = "Ship the demo", .body = "Open a connection, then migrate.", .pinned = true },
        .{ .title = "Write the docs", .body = "Link every file.", .pinned = false },
    };
    for (rows) |row| {
        var insert = zorm.insert(alloc, schema.notes);
        defer insert.deinit();
        var rendered = try insert.values(&.{
            zorm.set(schema.notes.title, .{ .text = row.title }),
            zorm.set(schema.notes.body, .{ .text = row.body }),
            zorm.set(schema.notes.pinned, .{ .int = @intFromBool(row.pinned) }),
        }).toSql(.sqlite);
        defer rendered.deinit(alloc);
        try db.run(rendered);
    }

    var query = zorm.select(alloc, schema.notes);
    defer query.deinit();
    var select = try query
        .pick(&.{ schema.notes.id, schema.notes.title, schema.notes.pinned })
        .where(zorm.eq(schema.notes.pinned, .{ .int = 1 }))
        .orderBy(schema.notes.id, false)
        .toSql(.sqlite);
    defer select.deinit(alloc);
    print("\n{s}\n", .{select.sql});

    const stmt = try db.prepare(select);
    defer stmt.deinit();
    while (try stmt.step()) {
        print("  #{d} {s} (pinned)\n", .{ stmt.int(0), stmt.text(1) });
    }
}
