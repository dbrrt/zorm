import { highlight } from "./highlight";

export const fetchCommand = "zig fetch --save git+https://github.com/dbrrt/zorm.git";

export const declarationCopy = `const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
});

var query = zorm.select(allocator, users);
defer query.deinit();
var rendered = try query
    .where(zorm.eq(users.email, .{ .text = "a@b.co" }))
    .toSql(.sqlite);`;

export const renderedSelectCopy = `SELECT * FROM "users"
WHERE "email" = ?`;

export const importsCopy = `const std = @import("std");
const zorm = @import("zorm");
const Column = zorm.Column;

const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
    active: Column = zorm.boolean().notNull().default(.{ .int = 1 }),
    bio: Column = zorm.text(),
});

const create = try zorm.createTable(allocator, users, .sqlite, true);
defer allocator.free(create);`;

export const createUsersCopy = `CREATE TABLE IF NOT EXISTS "users" (
  "id" INTEGER PRIMARY KEY AUTOINCREMENT,
  "email" TEXT NOT NULL UNIQUE,
  "active" INTEGER NOT NULL DEFAULT 1,
  "bio" TEXT
);`;

export const selectEmailCopy = `var query = zorm.select(allocator, users);
defer query.deinit();
var rendered = try query
    .where(zorm.eq(users.email, .{ .text = "a@b.co" }))
    .toSql(.sqlite);
defer rendered.deinit(allocator);`;

export const selectEmailSqlCopy = `SELECT * FROM "users" WHERE "email" = ?`;

export const joinQueryCopy = `var query = zorm.select(allocator, posts)
    .join(users, &.{.{ users.id, posts.author_id }});
defer query.deinit();
var rendered = try query
    .pick(&.{ posts.title, users.email })
    .toSql(.sqlite);`;

export const joinSqlCopy = `SELECT "posts"."title", "users"."email"
FROM "posts"
INNER JOIN "users"
  ON "users"."id" = "posts"."author_id"`;

export const migrationCopy = `const v1 = try zorm.buildSnapshotWith(
    a, .{ users, posts }, .{posts_by_author},
);
const v2 = try zorm.buildSnapshotWith(
    a, .{ users_v2, posts }, .{posts_by_author},
);

const init_sql = try zorm.generateMigration(
    a, zorm.snapshot.empty, v1, .sqlite,
);
const age_sql = try zorm.generateMigration(
    a, v1, v2, .sqlite,
);

const migrations = [_]zorm.Migration{
    .{ .tag = "0001_init", .up_sql = init_sql },
    .{ .tag = "0002_add_age", .up_sql = age_sql },
};
const report = try zorm.applyMigrations(
    executor, .sqlite, &migrations, now,
);`;

export const imports = highlight(importsCopy, "zig");
export const createUsers = highlight(createUsersCopy, "sql");
export const selectEmail = highlight(selectEmailCopy, "zig");
export const selectEmailSql = highlight(selectEmailSqlCopy, "sql");
export const joinQuery = highlight(joinQueryCopy, "zig");
export const joinSql = highlight(joinSqlCopy, "sql");
export const migration = highlight(migrationCopy, "zig");
