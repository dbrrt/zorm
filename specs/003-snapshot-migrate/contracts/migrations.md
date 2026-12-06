# Contract: Snapshots and Migrations

Parity reference: tests in `cuichette/platform/lib/zorm/src/snapshot.zig`, `diff.zig`, and `migrate.zig`.

## Journal

```text
CREATE TABLE IF NOT EXISTS "__zorm_migrations" (
  "tag" TEXT PRIMARY KEY,
  "applied_at" INTEGER NOT NULL
);
```

The table name is `__zorm_migrations`.

## Diff fixtures

New table from an empty snapshot. Columns: `id` INTEGER primary key autoincrement, `email` TEXT not null unique.

```text
CREATE TABLE "users" (
  "id" INTEGER PRIMARY KEY AUTOINCREMENT,
  "email" TEXT NOT NULL UNIQUE
);
```

Drop table `legacy`, add `users.name` TEXT, drop `users.email`:

```text
DROP TABLE "legacy";
ALTER TABLE "users" ADD COLUMN "name" TEXT;
ALTER TABLE "users" DROP COLUMN "email";
```

Index `by_email` becomes unique and `by_id` is removed:

```text
DROP INDEX "by_email";
DROP INDEX "by_id";
CREATE UNIQUE INDEX "by_email" ON "users" ("email");
```

Identical snapshots produce an empty string.

A column that changes from required to optional produces a warning and no `ALTER` of that column:

```text
-- WARNING: column "users"."email" changed; SQLite needs a table rebuild — review manually.
```

The same warning covers a storage-class change. Added columns beside a warned column are still normal `ADD COLUMN` lines.

## Apply

- First apply of two unseen tags runs each non-empty text once and records both tags with the caller-supplied time. Result: applied 2, skipped 0.
- Second apply of the same tags runs nothing. Result: applied 0, skipped 2.
- A third tag appended later runs only that migration.
- Empty text records the tag and does not call exec.

## Root additions

Added in this wave, without removing wave 001 names (or wave 002 names if that wave has landed):

- Modules: `snapshot`, `diff`, `migrate`
- `Snapshot`, `buildSnapshot`, `buildSnapshotWith`
- `generateMigration`
- `Migration`, `Executor`, `applyMigrations`

`MemoryExecutor` is `zorm.migrate.MemoryExecutor`. It is not added to the root.

## Walkthrough

`zig build demo` prints a create statement and migration text, applies once, applies again with every tag skipped, and does not create a database file. It does not need the query builder.
