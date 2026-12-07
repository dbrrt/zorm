import { highlight } from "./highlight";

export const fetchCommand = "zig fetch --save git+https://github.com/dbrrt/zorm.git";

export const buildZig = `const zorm_dep = b.dependency("zorm", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("zorm", zorm_dep.module("zorm"));`;

export const declarationCopy = `const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
});

var query = zorm.select(allocator, users);
defer query.deinit();
var rendered = try query
    .where(zorm.eq(users.email, .{ .text = "a@b.co" }))
    .toSql();`;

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

const create = try zorm.createTable(allocator, users, true);
defer allocator.free(create);`;

export const createUsersCopy = `CREATE TABLE IF NOT EXISTS "users" (
  "id" INTEGER PRIMARY KEY AUTOINCREMENT,
  "email" TEXT NOT NULL UNIQUE,
  "active" INTEGER NOT NULL DEFAULT 1,
  "bio" TEXT
);`;

export const postsTableCopy = `const posts = zorm.table("posts", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    author_id: Column = zorm.integer().notNull().references("users", "id").onDelete(.cascade),
    title: Column = zorm.text().notNull(),
});`;

export const pathDepCopy = `.zorm = .{ .path = "../zorm" },`;

export const indexDeclCopy = `const posts_by_author = zorm.index("posts_by_author", posts, &.{posts.author_id});
const index_sql = try zorm.createIndex(allocator, posts_by_author, true);`;

export const selectEmailCopy = `var query = zorm.select(allocator, users);
defer query.deinit();
var rendered = try query
    .where(zorm.eq(users.email, .{ .text = "a@b.co" }))
    .toSql();
defer rendered.deinit(allocator);`;

export const selectEmailSqlCopy = `SELECT * FROM "users" WHERE "email" = ?`;

export const joinQueryCopy = `var query = zorm.select(allocator, posts)
    .join(users, &.{.{ users.id, posts.author_id }});
defer query.deinit();
var rendered = try query
    .pick(&.{ posts.title, users.email })
    .toSql();`;

export const joinSqlCopy = `SELECT "posts"."title", "users"."email"
FROM "posts"
INNER JOIN "users"
  ON "users"."id" = "posts"."author_id"`;

export const migrationCopy = `const snap_v1 = try zorm.buildSnapshotWith(allocator, .{ users, posts }, .{posts_by_author});
const text = try zorm.generateMigration(allocator, zorm.snapshot.empty, snap_v1);
defer allocator.free(text);

const migrations = [_]zorm.Migration{
    .{ .tag = "0001_init", .up_sql = text },
};
const report = try zorm.applyMigrations(executor, &migrations, now);`;

export const demoCommand = "moon run zorm:demo";

export const fetchCommandHtml = highlight(fetchCommand, "shell");
export const buildZigHtml = highlight(buildZig, "zig");
export const declaration = highlight(declarationCopy, "zig");
export const renderedSelect = highlight(renderedSelectCopy, "sql");
export const imports = highlight(importsCopy, "zig");
export const createUsers = highlight(createUsersCopy, "sql");
export const postsTable = highlight(postsTableCopy, "zig");
export const pathDep = highlight(pathDepCopy, "zig");
export const indexDecl = highlight(indexDeclCopy, "zig");
export const selectEmail = highlight(selectEmailCopy, "zig");
export const selectEmailSql = highlight(selectEmailSqlCopy, "sql");
export const joinQuery = highlight(joinQueryCopy, "zig");
export const joinSql = highlight(joinSqlCopy, "sql");
export const migration = highlight(migrationCopy, "zig");
