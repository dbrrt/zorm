//! A small SQLite driver. zorm renders statements; this file runs them.
//! It opens the connection, binds zorm's parameters, and implements the
//! `Executor` that `applyMigrations` calls.

const std = @import("std");
const zorm = @import("zorm");
const schema = @import("schema.zig");

const c = @cImport(@cInclude("sqlite3.h"));

const transient: c.sqlite3_destructor_type = @ptrFromInt(std.math.maxInt(usize));

pub const Db = struct {
    handle: *c.sqlite3,
    alloc: std.mem.Allocator,

    /// Open (or create) the database file. This is the connection.
    pub fn open(alloc: std.mem.Allocator, path: [:0]const u8) !Db {
        var handle: ?*c.sqlite3 = null;
        if (c.sqlite3_open(path.ptr, &handle) != c.SQLITE_OK) {
            if (handle) |h| _ = c.sqlite3_close(h);
            return error.OpenFailed;
        }
        return .{ .handle = handle.?, .alloc = alloc };
    }

    pub fn close(self: Db) void {
        _ = c.sqlite3_close(self.handle);
    }

    /// Run SQL text with no parameters. Migrations go through here.
    pub fn exec(self: Db, sql: []const u8) !void {
        const text = try self.alloc.dupeZ(u8, sql);
        defer self.alloc.free(text);
        var message: [*c]u8 = null;
        if (c.sqlite3_exec(self.handle, text.ptr, null, null, &message) != c.SQLITE_OK) {
            std.debug.print("sqlite: {s}\n", .{message});
            c.sqlite3_free(message);
            return error.ExecFailed;
        }
    }

    /// Prepare a statement rendered by zorm and bind its parameters in order.
    pub fn prepare(self: Db, rendered: zorm.Rendered) !Stmt {
        var raw: ?*c.sqlite3_stmt = null;
        const rc = c.sqlite3_prepare_v2(self.handle, rendered.sql.ptr, @intCast(rendered.sql.len), &raw, null);
        if (rc != c.SQLITE_OK) {
            std.debug.print("sqlite: {s}\n", .{c.sqlite3_errmsg(self.handle)});
            return error.PrepareFailed;
        }
        const stmt: Stmt = .{ .raw = raw.? };
        errdefer stmt.deinit();
        for (rendered.params, 1..) |value, i| {
            const index: c_int = @intCast(i);
            const bound = switch (value) {
                .nul => c.sqlite3_bind_null(stmt.raw, index),
                .int => |n| c.sqlite3_bind_int64(stmt.raw, index, n),
                .real => |f| c.sqlite3_bind_double(stmt.raw, index, f),
                .text => |t| c.sqlite3_bind_text(stmt.raw, index, t.ptr, @intCast(t.len), transient),
                .blob => |b| c.sqlite3_bind_blob(stmt.raw, index, b.ptr, @intCast(b.len), transient),
                .boolean => |b| c.sqlite3_bind_int(stmt.raw, index, @intFromBool(b)),
            };
            if (bound != c.SQLITE_OK) return error.BindFailed;
        }
        return stmt;
    }

    /// Run a statement that returns no rows (INSERT, UPDATE, DELETE).
    pub fn run(self: Db, rendered: zorm.Rendered) !void {
        const stmt = try self.prepare(rendered);
        defer stmt.deinit();
        _ = try stmt.step();
    }

    pub fn executor(self: *Db) zorm.Executor {
        return .{ .ptr = self, .vtable = &journal_vtable };
    }
};

pub const Stmt = struct {
    raw: *c.sqlite3_stmt,

    pub fn deinit(self: Stmt) void {
        _ = c.sqlite3_finalize(self.raw);
    }

    /// True while a row is available.
    pub fn step(self: Stmt) !bool {
        return switch (c.sqlite3_step(self.raw)) {
            c.SQLITE_ROW => true,
            c.SQLITE_DONE => false,
            else => error.StepFailed,
        };
    }

    pub fn int(self: Stmt, column: c_int) i64 {
        return c.sqlite3_column_int64(self.raw, column);
    }

    pub fn text(self: Stmt, column: c_int) []const u8 {
        const ptr = c.sqlite3_column_text(self.raw, column) orelse return "";
        return std.mem.span(ptr);
    }
};

// ---- The executor zorm calls ------------------------------------------------

const journal_vtable: zorm.Executor.VTable = .{
    .exec = execImpl,
    .isApplied = isAppliedImpl,
    .markApplied = markAppliedImpl,
};

fn execImpl(ptr: *anyopaque, sql: []const u8) anyerror!void {
    const db: *Db = @ptrCast(@alignCast(ptr));
    try db.exec(sql);
}

fn isAppliedImpl(ptr: *anyopaque, tag: []const u8) anyerror!bool {
    const db: *Db = @ptrCast(@alignCast(ptr));
    var query = zorm.select(db.alloc, schema.journal);
    defer query.deinit();
    var rendered = try query
        .where(zorm.eq(schema.journal.tag, .{ .text = tag }))
        .toSql(.sqlite);
    defer rendered.deinit(db.alloc);
    const stmt = try db.prepare(rendered);
    defer stmt.deinit();
    return try stmt.step();
}

fn markAppliedImpl(ptr: *anyopaque, tag: []const u8, applied_at: i64) anyerror!void {
    const db: *Db = @ptrCast(@alignCast(ptr));
    var insert = zorm.insert(db.alloc, schema.journal);
    defer insert.deinit();
    var rendered = try insert
        .values(&.{
            zorm.set(schema.journal.tag, .{ .text = tag }),
            zorm.set(schema.journal.applied_at, .{ .int = applied_at }),
        })
        .toSql(.sqlite);
    defer rendered.deinit(db.alloc);
    try db.run(rendered);
}
