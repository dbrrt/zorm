<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="apps/site/public/logo-dark.png">
    <img src="apps/site/public/logo.png" alt="zorm" width="480">
  </picture>
</h1>

<p align="center">
<b>Centralized, type-safe schema. Run any DB dialect.</b>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: Apache-2.0" src="https://img.shields.io/badge/License-Apache--2.0-blue.svg" /></a>
  <a href="https://ziglang.org/download/"><img alt="Zig 0.16.0" src="https://img.shields.io/badge/zig-0.16.0-f7a41d.svg" /></a>
  <a href="https://github.com/dbrrt/zorm/actions/workflows/ci.yml"><img alt="tests" src="https://img.shields.io/github/actions/workflow/status/dbrrt/zorm/ci.yml?branch=main&label=tests" /></a>
  <a href="https://github.com/dbrrt/zorm/actions/workflows/coverage.yml"><img alt="coverage" src="https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/dbrrt/zorm/main/.github/coverage.json" /></a>
</p>

<p align="center">
<a href="https://dbrrt.github.io/zorm/">Docs</a> ·
<a href="#why">Why</a> ·
<a href="#install">Install</a> ·
<a href="#quick-start">Quick start</a> ·
<a href="#usage">Usage</a> ·
<a href="#build-from-source">Build from source</a> ·
<a href="#benchmarks">Benchmarks</a> ·
<a href="#license">License</a>
</p>

Declare your tables once in Zig. zorm checks each query and migration against that schema and returns SQL text and bound values. You run the statement, and you name the dialect: SQLite and Cloudflare D1, PostgreSQL, MySQL, MariaDB, Oracle Database, ClickHouse, Db2, BigQuery, Azure Cosmos DB, or Azure Data Explorer.

A filtered select takes **183 ns** to build in the [local comparison](#benchmarks). That figure is construction time, not query latency. A column, key, or foreign-key change comes back as a `-- WARNING` comment. The module compiles for the host and for freestanding wasm32.

`build.zig.zon` is version `0.1.0`. `zig fetch --save` pins the commit it resolves.

## Why

- **One schema for the whole lifecycle.** Creates, selects, inserts, updates, deletes, joins, and migrations read the same tables and indexes.
- **Failures happen in Zig.** A missing column, a join to a table outside the statement, or an empty `IN` list returns an error. No statement is produced.
- **Your database stays yours.** `toSql` returns statement text and bound values. Your code owns the connection.
- **Reviewed migrations.** Diff two JSON snapshots and apply each tag once through an executor you supply. The same tag is skipped the next time.

| Dialect | Placeholder |
| --- | --- |
| SQLite, D1, MySQL, MariaDB, Db2 | `?` |
| PostgreSQL | `$1`, `$2`, … |
| Oracle | `:1`, `:2`, … |
| ClickHouse | `{p1: Int64}`, `{p2: String}`, … |
| BigQuery, Azure Cosmos DB | `@p1`, `@p2`, … |
| Azure Data Explorer | `declare query_parameters(p1:string);` and a bare `p1` |

A null ClickHouse parameter is `{pN: Nullable(String)}`.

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

    const create = try zorm.createTable(allocator, users, .sqlite, true);
    defer allocator.free(create);

    var query = zorm.select(allocator, users);
    defer query.deinit();
    var rendered = try query.where(zorm.eq(users.email, .{ .text = "a@b.co" })).toSql(.sqlite);
    defer rendered.deinit(allocator);
}
```

`create` is `CREATE TABLE IF NOT EXISTS "users" (...)`. `rendered.sql` is the select text, and `rendered.params` holds `"a@b.co"`, so the address stays out of the statement. Pass another `Dialect` to `createTable` and `toSql` to render for that engine.

```bash
zig build demo
```

`zig build demo` prints the create text and the migration text, applies it, then applies it again as a skip. It does not create a database file.

## Usage

| Name | What it does |
| --- | --- |
| `table`, `Column` | Declare a table. Each field is a column |
| `integer`, `real`, `text`, `blob`, `boolean` | Build a column. Chain `primaryKey`, `autoIncrement`, `notNull`, and `unique` |
| `Dialect` | `.sqlite` (SQLite and D1), `.postgres`, `.mysql`, `.mariadb`, `.oracle`, `.clickhouse`, `.db2`, `.bigquery`, `.cosmos`, `.adx`. Every render takes one |
| `createTable`, `createIndex` | Render a create statement. `if_not_exists` adds `IF NOT EXISTS` |
| `primaryKey`, `createTableWithKey` | A primary key of two or more columns, beside the table. `createTableWithKey` appends `PRIMARY KEY` in your order, quoted for the dialect |
| `index` | An index beside the table, including a unique index |
| `select`, `insert`, `update`, `delete` | Build one statement. `toSql(dialect)` returns text and bound values, in placeholder order |
| `eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `like`, `isNull`, `isNotNull` | Compare a column with a bound value, or test it for null |
| `and_`, `or_`, `not_`, `set` | Combine conditions, or assign a column on `update` |
| `join`, `leftJoin` | Join another declared table on column equality. Chain each join before `deinit` |
| `inList`, `notIn` | `IN` or `NOT IN` of bound values. An empty list fails the render |
| `columnOf`, `bound`, `call`, `cmp`, `cmpNull` | A column, a bound value, a nested call, or a comparison |
| `pickExpr`, `groupByExpr`, `orderByExpr` | Place a `call` in the select. The name is the dialect's function, such as `lower` or `tolower` |
| `Snapshot`, `buildSnapshot`, `buildSnapshotWith` | Capture tables and indexes as JSON |
| `snapshot.buildKeyed` | Store a composite key's column names on the snapshot |
| `generateMigration` | Diff two snapshots into migration text |
| `applyMigrations`, `Executor` | Run each tag once. You supply the executor and the timestamp |

Caller values are bound parameters. They are not interpolated into statement text.

### Types

| Columns | Rendered as |
| --- | --- |
| Boolean | `INTEGER` on SQLite. `BOOLEAN` on PostgreSQL, MySQL, MariaDB, Oracle, and Db2. `Bool` on ClickHouse. `BOOL` on BigQuery. `bool` on Azure Cosmos DB and Azure Data Explorer |
| Boolean `1` / `0` | `TRUE` / `FALSE` on PostgreSQL, MySQL, MariaDB, Oracle, Db2, and BigQuery. `true` / `false` on ClickHouse, Cosmos DB, and Azure Data Explorer |
| Text | `TEXT`. Oracle uses `VARCHAR2(4000)`. ClickHouse uses `String`. Db2 uses `VARCHAR(1000)`. BigQuery uses `STRING`. Azure Cosmos DB and Azure Data Explorer use `string` |
| Identifiers | Double quotes on SQLite, PostgreSQL, Oracle, and Db2. Backticks on MySQL, MariaDB, ClickHouse, and BigQuery. Bare names on Azure Cosmos DB and Azure Data Explorer |

### Statements

Azure Data Explorer renders KQL.

| Statement | Behavior |
| --- | --- |
| `IN` / `NOT IN` | One placeholder per value. An empty list returns `error.EmptyInList` |
| Function argument | A caller value passed to a function is one more placeholder |
| Function name | A name that is not an identifier returns `error.InvalidFunction`. Grouping on Azure Data Explorer returns `error.StatementUnsupported` |
| Qualifiers | Qualified only when a join is present. A one-table statement stays unqualified |
| Joins | `INNER JOIN` and `LEFT JOIN` on column equality. Select only |
| Cosmos DB joins | Repeats each container as `name AS name`, qualifies every property as `table.column`, and writes `FROM users AS users` |
| Azure Data Explorer joins | A join returns `error.StatementUnsupported` |
| Join scope | A repeated table, or a column from a table outside the statement, fails before the program runs |
| `RETURNING` | Emitted for SQLite, PostgreSQL, and MariaDB. MySQL, Oracle, ClickHouse, Db2, and BigQuery return `error.ReturningUnsupported` |
| `DROP INDEX` | By name on SQLite, PostgreSQL, Oracle, and Db2. `DROP INDEX name ON table` on MySQL, MariaDB, ClickHouse, and BigQuery. Cosmos DB and Azure Data Explorer have no index statement |
| Single-column primary key | A column flag. `createTable` text stays as the schema contract |
| Composite key | Two or more columns of that table, rendered once after the column list |
| Composite key conflict | A table that also uses `primaryKey()` or `autoIncrement()` returns `error.CompositeKeyConflict` and no statement |
| Key columns | A one-column list, or a column from another table, fails before the program runs |
| Column, key, or reference change | A `-- WARNING` comment. No `ALTER` of that change and no table rebuild |
| Added column | `ADD COLUMN`, including its reference when it has one |
| Changed index | Drop plus create |
| Diff | Create, drop, add-column, and drop-column text |
| Snapshot format | `1`. A missing key field means an empty composite key, and the snapshot still loads |
| Apply | One execution per tag in `__zorm_migrations`, then skip |

| Engine | Insert |
| --- | --- |
| Oracle | `RETURNING` needs `INTO` |
| ClickHouse | `RETURNING` needs a subquery |
| Db2 | New rows are read from `FINAL TABLE` |
| Cosmos DB, Azure Data Explorer | No insert statement. `toSql` returns `error.StatementUnsupported` |

Create text follows the engine.

| Engine | Create |
| --- | --- |
| MySQL, Db2 | Indexes omit `IF NOT EXISTS` |
| ClickHouse | `ENGINE = MergeTree()` and `ORDER BY` the key. A skipping index ends with `TYPE minmax GRANULARITY 1` |
| BigQuery | `PRIMARY KEY (…) NOT ENFORCED`. Omits `UNIQUE` |
| Cosmos DB | `error.SchemaUnsupported` |
| Azure Data Explorer | `.create table name (col:type, ...)`. The index returns `error.SchemaUnsupported` |

### Limits

| Engine | Row limit |
| --- | --- |
| SQLite, PostgreSQL, MySQL, MariaDB, ClickHouse, BigQuery | `LIMIT` / `OFFSET` |
| Oracle | `OFFSET n ROWS FETCH NEXT n ROWS ONLY` |
| Db2 | `FETCH FIRST n ROWS ONLY`, or `OFFSET n ROWS FETCH NEXT n ROWS ONLY` |
| Cosmos DB | `OFFSET n LIMIT m`. A limit alone is `OFFSET 0 LIMIT n`. An offset without a limit returns `error.LimitRequired` |
| Azure Data Explorer | `\| take n`. An offset is `\| serialize rn = row_number() \| where rn > n` |

Schema: [`specs/001-schema-ddl/contracts/schema.md`](specs/001-schema-ddl/contracts/schema.md). Queries: [`specs/002-query-builder/contracts/queries.md`](specs/002-query-builder/contracts/queries.md). Migrations: [`specs/003-snapshot-migrate/contracts/migrations.md`](specs/003-snapshot-migrate/contracts/migrations.md). Membership: [`specs/005-membership-filter/contracts/membership.md`](specs/005-membership-filter/contracts/membership.md). Joins: [`specs/006-table-joins/contracts/joins.md`](specs/006-table-joins/contracts/joins.md). Composite keys: [`specs/007-composite-key/contracts/composite-key.md`](specs/007-composite-key/contracts/composite-key.md). Reference diff: [`specs/008-reference-diff/contracts/reference-diff.md`](specs/008-reference-diff/contracts/reference-diff.md).

## Build from source

The checkout is a [moon](https://moonrepo.dev) workspace with the package at the repository root so `zig fetch` resolves `build.zig.zon` (Zig 0.16.0 is `minimum_zig_version`), the site in `apps/site`, and the harness in `bench`, with moon 2.6.8, Zig, and Node pinned in `.prototools`.

```bash
moon run zorm:test
moon run zorm:demo
moon run zorm:check-wasm
```

| Task | Description |
| --- | --- |
| `moon run zorm:test` | `zig build test`. Host tests for schema, queries, snapshots, diff, and apply |
| `moon run zorm:coverage` | `zig build coverage`. The same tests under kcov. Needs `kcov` on `PATH` |
| `moon run zorm:demo` | `zig build demo`. Print create and migration text, apply it, then skip the same tags |
| `moon run zorm:example` | `zig build example`. Run the notes app against a real SQLite database. Needs `libsqlite3-dev` |
| `moon run zorm:check-wasm` | `zig build check-wasm`. Compile a freestanding wasm32 object that imports this module. It does not run the tests |
| `moon run zorm:bench` | `zig build bench`. Time zorm statement construction. Always ReleaseFast |
| `moon run bench:compare` | `./bench/run.sh`. Time the same four statements against the other frameworks in [`bench/README.md`](bench/README.md) |
| `moon run site:build` | Build the documentation site |
| `moon run site:dev` | Start the documentation site |

## Benchmarks

`./bench/run.sh` times building one parameterized statement and discarding it. This table is one local run on this machine: 1,000 warmup iterations, then five samples of 5,000. The figure is the median sample, in nanoseconds per statement. A response counts only when the caller text stays out of the SQL. This is construction cost, not query latency. Method and exclusions: [`bench/README.md`](bench/README.md).

| Target | Language | filter | join | membership | insert |
| --- | --- | ---: | ---: | ---: | ---: |
| **zorm** | **Zig** | **183 ns** | **233 ns** | **145 ns** | **97 ns** |
| Diesel | Rust | 411 ns | 493 ns | 287 ns | 217 ns |
| SeaQuery | Rust | 633 ns | 639 ns | 492 ns | 209 ns |
| TypeORM | TypeScript | 1,043 ns | 913 ns | 620 ns | 989 ns |
| SeaORM | Rust | 1,100 ns | 1,371 ns | 923 ns | 240 ns |
| sqlite_orm | C++ | 1,227 ns | 1,543 ns | 714 ns | 576 ns |
| GORM | Go | 1,393 ns | 1,925 ns | 1,415 ns | 3,934 ns |
| Knex | JavaScript | 1,453 ns | 1,852 ns | 1,195 ns | 948 ns |
| Kysely | TypeScript | 1,810 ns | 2,962 ns | 1,179 ns | 1,255 ns |
| Squirrel | Go | 2,492 ns | 2,448 ns | 1,900 ns | 1,492 ns |
| Drizzle | TypeScript | 11,847 ns | 16,298 ns | 8,790 ns | 5,714 ns |
| Peewee | Python | 71,027 ns | 79,580 ns | 65,310 ns | 32,960 ns |
| Django | Python | 91,958 ns | 89,483 ns | 72,182 ns | 12,770 ns |
| SQLAlchemy | Python | 117,238 ns | 112,472 ns | 73,584 ns | 66,730 ns |

zorm frees every statement. The Rust and C++ builds do too. The JavaScript and Python numbers include whatever garbage collection ran during the sample. TypeORM, GORM, and sqlite_orm each open one in-memory SQLite database during setup. The timed calls do not execute the statement.

## License

[Apache-2.0](LICENSE). Contributions submitted for inclusion in zorm are licensed as Apache-2.0, with no additional terms.
