<h1 align="center">
  <img src="apps/site/public/logo.png" alt="zorm" width="480">
</h1>

<p align="center">
<b>SQLite / Cloudflare D1 library for Zig — declared tables, bound parameters, and migration text the caller runs.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/License-Apache--2.0-blue.svg" /></a>
  <a href="https://ziglang.org/download/"><img alt="Zig 0.16.0" src="https://img.shields.io/badge/zig-0.16.0-f7a41d.svg" /></a>
</p>

<p align="center">
<a href="#install">Install</a> ·
<a href="#quick-start">Quick start</a> ·
<a href="#usage">Usage</a> ·
<a href="#build-from-source">Build from source</a> ·
<a href="#benchmarks">Benchmarks</a>
</p>

[zorm](https://github.com/dbrrt/zorm) declares tables and indexes, renders create statements, and builds parameterized select, insert, update, and delete statements. A select may inner-join or left-join other declared tables. Insert, update, and delete name one table. Snapshots are JSON. Diffing two snapshots produces migration text. Apply runs that text once per tag through a caller-supplied executor. Caller values stay bound parameters. This package does not open a database.

Boolean columns are stored as `INTEGER`. Identifiers are quoted. A column change SQLite cannot do in place, a composite-key change, and a foreign-key change each become a `-- WARNING` comment. The library does not generate a table rebuild. The module compiles for the host and for freestanding wasm32.

A second SQL dialect, a built-in driver, and automatic table rebuilds are unscheduled. A driver would need a constitution amendment: the library does not own a connection. Self-joins and aliases wait for their own specification.

`build.zig.zon` is version `0.1.0`. `zig fetch --save` pins the commit it resolves.

## Install

**Zig** 0.16.0 (`zig` on `PATH`).

```bash
zig fetch --save git+https://github.com/dbrrt/zorm.git
```

```zig
const zorm_dep = b.dependency("zorm", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("zorm", zorm_dep.module("zorm"));
```

A checkout can use `.zorm = .{ .path = "../zorm" }` instead of a fetch.

## Quick start

```zig
const std = @import("std");
const zorm = @import("zorm");
const Column = zorm.Column;

const users = zorm.table("users", struct {
    id: Column = zorm.integer().primaryKey().autoIncrement(),
    email: Column = zorm.text().notNull().unique(),
});

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const create = try zorm.createTable(allocator, users, true);
    defer allocator.free(create);

    var query = zorm.select(allocator, users);
    defer query.deinit();
    var rendered = try query.where(zorm.eq(users.email, .{ .text = "a@b.co" })).toSql();
    defer rendered.deinit(allocator);
}
```

`create` is `CREATE TABLE IF NOT EXISTS "users" (...)`. `rendered.sql` is the select text. `rendered.params` holds `"a@b.co"`. The address is not written into the statement.

```bash
zig build demo
```

`zig build demo` prints create text and migration text, applies it, then applies it again as a skip. It does not create a database file.

## Usage

| Name | What it does |
| --- | --- |
| `table`, `Column` | Declare a table. Each field is a column |
| `createTable`, `createIndex` | Render a create statement. `if_not_exists` adds `IF NOT EXISTS` |
| `primaryKey`, `createTableWithKey` | A primary key of two or more columns, beside the table |
| `index` | An index beside the table, including a unique index |
| `select`, `insert`, `update`, `delete` | Build one statement. `toSql` returns text and bound values |
| `inList`, `notIn` | `IN` or `NOT IN` of bound values. An empty list fails the render |
| `Snapshot`, `buildSnapshot`, `buildSnapshotWith` | Capture tables, and indexes, as JSON |
| `generateMigration` | Diff two snapshots into migration text |
| `applyMigrations`, `Executor` | Run each tag once. The caller supplies the executor and the timestamp |

A select may `join` or `leftJoin` another declared table on column equality. Chain each join before `deinit`. Names are qualified only when a join is present. One-table statements stay unqualified. A repeated table, or a column from a table outside the statement, fails before the program runs.

`createTable` for a single-column primary key is unchanged. `createTableWithKey` appends `PRIMARY KEY ("a", "b")` in the caller's order. A one-column list, or a column from another table, fails before the program runs. A composite key on a table that also uses `primaryKey()` or `autoIncrement()` returns `error.CompositeKeyConflict` and no statement.

Pass a composite key to `zorm.snapshot.buildKeyed` to store its column names. Snapshot format stays `1`. A snapshot with no key field still loads. The diff emits create, drop, add-column, and drop-column text, and it rebuilds a changed index with drop plus create. An added column keeps its reference on the add. Apply records each tag in `__zorm_migrations` and skips a tag it has already recorded.

Schema: [`specs/001-schema-ddl/contracts/schema.md`](specs/001-schema-ddl/contracts/schema.md). Queries: [`specs/002-query-builder/contracts/queries.md`](specs/002-query-builder/contracts/queries.md). Migrations: [`specs/003-snapshot-migrate/contracts/migrations.md`](specs/003-snapshot-migrate/contracts/migrations.md). Membership: [`specs/005-membership-filter/contracts/membership.md`](specs/005-membership-filter/contracts/membership.md). Joins: [`specs/006-table-joins/contracts/joins.md`](specs/006-table-joins/contracts/joins.md). Composite keys: [`specs/007-composite-key/contracts/composite-key.md`](specs/007-composite-key/contracts/composite-key.md). Reference diff: [`specs/008-reference-diff/contracts/reference-diff.md`](specs/008-reference-diff/contracts/reference-diff.md).

### Rules

| Rule | Behavior |
| --- | --- |
| Caller values | Bound parameters. They are not interpolated into statement text |
| Boolean columns | Stored as `INTEGER` |
| Identifiers | Quoted |
| `IN` / `NOT IN` | One `?` per value. An empty list returns `error.EmptyInList` |
| Joins | `INNER JOIN` and `LEFT JOIN` on column equality. Select only |
| Single-column primary key | A column flag. `createTable` text stays as the schema contract |
| Composite key | Two or more columns of that table, rendered once after the column list |
| Column, key, or reference change | A `-- WARNING` comment. No `ALTER` of that change and no table rebuild |
| Added column | `ADD COLUMN`, including its reference when it has one |
| Snapshot format | `1`. A missing key field means an empty composite key |
| Apply | One execution per tag, then skip |

## Build from source

The checkout is a [moon](https://moonrepo.dev) workspace. The Zig package stays at the repository root so `zig fetch` resolves `build.zig.zon`. The site is `apps/site`. The comparison harness is the `bench` project. **Zig** 0.16.0 is the `minimum_zig_version` in `build.zig.zon`. moon 2.6.8, Zig, and Node are pinned in `.prototools`.

```bash
moon run zorm:test
moon run zorm:demo
moon run zorm:check-wasm
```

| Task | What it runs |
| --- | --- |
| `moon run zorm:test` | `zig build test`. Host tests for schema, queries, snapshots, diff, and apply |
| `moon run zorm:demo` | `zig build demo`. Print create and migration text, apply it, then skip the same tags |
| `moon run zorm:check-wasm` | `zig build check-wasm`. Compile a freestanding wasm32 object that imports this module. It does not run the tests |
| `moon run zorm:bench` | `zig build bench`. Time zorm statement construction. Always ReleaseFast |
| `moon run bench:compare` | `./bench/run.sh`. Time the same four statements against the other frameworks in [`bench/README.md`](bench/README.md) |
| `moon run site:build` | Build the documentation site |
| `moon run site:dev` | Start the documentation site |

## Benchmarks

`./bench/run.sh` times building one parameterized statement and discarding it. This table is one local run on this machine: 1,000 warmup iterations, then five samples of 5,000. The figure is the median sample, in nanoseconds per statement. A response counts only when the caller text stays out of the SQL. This is construction cost, not query latency. Method and exclusions: [`bench/README.md`](bench/README.md).

| Target | filter | join | membership | insert |
| --- | ---: | ---: | ---: | ---: |
| **zorm** (Zig 0.16) | **183 ns** | **233 ns** | **145 ns** | **97 ns** |
| Diesel | 411 ns | 493 ns | 287 ns | 217 ns |
| SeaQuery | 633 ns | 639 ns | 492 ns | 209 ns |
| TypeORM | 1,043 ns | 913 ns | 620 ns | 989 ns |
| SeaORM | 1,100 ns | 1,371 ns | 923 ns | 240 ns |
| sqlite_orm | 1,227 ns | 1,543 ns | 714 ns | 576 ns |
| GORM | 1,393 ns | 1,925 ns | 1,415 ns | 3,934 ns |
| Knex | 1,453 ns | 1,852 ns | 1,195 ns | 948 ns |
| Kysely | 1,810 ns | 2,962 ns | 1,179 ns | 1,255 ns |
| Squirrel | 2,492 ns | 2,448 ns | 1,900 ns | 1,492 ns |
| Drizzle | 11,847 ns | 16,298 ns | 8,790 ns | 5,714 ns |
| Peewee | 71,027 ns | 79,580 ns | 65,310 ns | 32,960 ns |
| Django | 91,958 ns | 89,483 ns | 72,182 ns | 12,770 ns |
| SQLAlchemy | 117,238 ns | 112,472 ns | 73,584 ns | 66,730 ns |

zorm frees every statement. The Rust and C++ builds do too. The JavaScript and Python numbers include whatever garbage collection ran during the sample. TypeORM, GORM, and sqlite_orm each open one in-memory SQLite database during setup. The timed calls do not execute the statement.

## License

[Apache-2.0](LICENSE). Contributions submitted for inclusion in zorm are licensed as Apache-2.0, with no additional terms.
