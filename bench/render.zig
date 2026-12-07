//! Statement-construction benchmark. ReleaseFast. Does not open a database.
//!
//! Each sample builds one parameterized statement and frees it. The reported
//! figure is the median of five samples. A caller value interpolated into the
//! SQL fails the run before timing starts.

const std = @import("std");
const zorm = @import("zorm");

const Column = zorm.Column;
const Allocator = std.mem.Allocator;

const iters: usize = 5000;
const warmup: usize = 1000;
const samples: usize = 5;

const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull(),
    age: Column = zorm.integer(),
});
const meal_slots = zorm.table("meal_slots", struct {
    day_index: Column = zorm.integer(),
    plan_id: Column = zorm.text(),
});
const week_plans = zorm.table("week_plans", struct {
    id: Column = zorm.text().primaryKey(),
});

const emails = [_]zorm.Value{
    .{ .text = "a" },
    .{ .text = "b" },
    .{ .text = "c" },
};

fn rejectLiteral(sql: []const u8) !void {
    if (std.mem.indexOf(u8, sql, "a@b.co") != null) return error.Interpolated;
    if (std.mem.indexOf(u8, sql, "w1") != null) return error.Interpolated;
}

fn filter(alloc: Allocator) !usize {
    var q = zorm.select(alloc, users);
    defer q.deinit();
    var rendered = try q.pick(&.{ users.id, users.email }).where(zorm.and_(&.{
        zorm.eq(users.email, .{ .text = "a@b.co" }),
        zorm.gte(users.age, .{ .int = 18 }),
    })).toSql(.sqlite);
    defer rendered.deinit(alloc);
    return rendered.sql.len + rendered.params.len;
}

fn join(alloc: Allocator) !usize {
    var q = zorm.select(alloc, meal_slots).join(week_plans, &.{.{ week_plans.id, meal_slots.plan_id }});
    defer q.deinit();
    var rendered = try q
        .pick(&.{ meal_slots.day_index, week_plans.id })
        .where(zorm.eq(meal_slots.plan_id, .{ .text = "w1" }))
        .toSql(.sqlite);
    defer rendered.deinit(alloc);
    return rendered.sql.len + rendered.params.len;
}

fn membership(alloc: Allocator) !usize {
    var q = zorm.select(alloc, users);
    defer q.deinit();
    var rendered = try q.pick(&.{users.email}).where(zorm.inList(users.email, &emails)).toSql(.sqlite);
    defer rendered.deinit(alloc);
    return rendered.sql.len + rendered.params.len;
}

fn insertRow(alloc: Allocator) !usize {
    var q = zorm.insert(alloc, users);
    defer q.deinit();
    var rendered = try q.values(&.{
        zorm.set(users.email, .{ .text = "a@b.co" }),
        zorm.set(users.age, .{ .int = 18 }),
    }).toSql(.sqlite);
    defer rendered.deinit(alloc);
    return rendered.sql.len + rendered.params.len;
}

fn pretest(alloc: Allocator) !void {
    var q = zorm.select(alloc, users);
    defer q.deinit();
    var rendered = try q.pick(&.{ users.id, users.email }).where(zorm.and_(&.{
        zorm.eq(users.email, .{ .text = "a@b.co" }),
        zorm.gte(users.age, .{ .int = 18 }),
    })).toSql(.sqlite);
    defer rendered.deinit(alloc);
    try rejectLiteral(rendered.sql);

    var joined = zorm.select(alloc, meal_slots).join(week_plans, &.{.{ week_plans.id, meal_slots.plan_id }});
    defer joined.deinit();
    var join_sql = try joined.where(zorm.eq(meal_slots.plan_id, .{ .text = "w1" })).toSql(.sqlite);
    defer join_sql.deinit(alloc);
    try rejectLiteral(join_sql.sql);

    var row = zorm.insert(alloc, users);
    defer row.deinit();
    var inserted = try row.values(&.{zorm.set(users.email, .{ .text = "a@b.co" })}).toSql(.sqlite);
    defer inserted.deinit(alloc);
    try rejectLiteral(inserted.sql);
}

fn measure(io: std.Io, alloc: Allocator, name: []const u8, comptime workload: fn (Allocator) anyerror!usize) !void {
    var i: usize = 0;
    while (i < warmup) : (i += 1) {
        std.mem.doNotOptimizeAway(try workload(alloc));
    }

    var timings: [samples]i64 = undefined;
    for (&timings) |*sample| {
        const start = std.Io.Clock.awake.now(io).nanoseconds;
        var sink: usize = 0;
        var n: usize = 0;
        while (n < iters) : (n += 1) sink +%= try workload(alloc);
        const elapsed: i64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds - start);
        std.mem.doNotOptimizeAway(sink);
        sample.* = @divTrunc(elapsed, iters);
    }
    std.mem.sort(i64, &timings, {}, std.sort.asc(i64));
    const ns = timings[samples / 2];
    const ops: i64 = if (ns == 0) 0 else @divTrunc(1_000_000_000, ns);
    std.debug.print("zorm,{s},{d},{d}\n", .{ name, ns, ops });
}

pub fn main(init: std.process.Init) !void {
    const alloc = init.gpa;
    try pretest(alloc);
    try measure(init.io, alloc, "filter", filter);
    try measure(init.io, alloc, "join", join);
    try measure(init.io, alloc, "membership", membership);
    try measure(init.io, alloc, "insert", insertRow);
}
