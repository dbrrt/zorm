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
<a href="https://dbrrt.github.io/zorm/docs/">Docs</a> ·
<a href="#install">Install</a> ·
<a href="#features">Features</a> ·
<a href="#quick-start">Quick start</a> ·
<a href="#build-from-source">Build from source</a> ·
<a href="#benchmarks">Benchmarks</a> ·
<a href="#security">Security</a> ·
<a href="#license">License</a>
</p>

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

## Install

Zig 0.16.0. The [install guide](https://dbrrt.github.io/zorm/docs/guide/install/) uses this fetch.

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

## Features

- Creates, selects, inserts, updates, deletes, joins, and migrations read the same tables.
- A missing column, a join to a table outside the statement, or an empty `IN` list returns an error before any statement.
- `toSql` returns the statement text and the bound values. You run them on your connection.
- Diff two snapshots and apply each tag once. A later run skips a tag already applied.

## Docs

[https://dbrrt.github.io/zorm/docs/](https://dbrrt.github.io/zorm/docs/)

The pages are MDX files in `docs/`, built with [OpenMint](https://github.com/dbrrt/openmint).

## Quick start

The demo prints the create text and the migration text, applies both tags, then skips those tags. It does not create a database file.

Run

```bash
moon run zorm:demo
```

## Build from source

Clone the repo. Tasks use Zig 0.16.0 and moon 2.6.8.

| Task | Description |
| --- | --- |
| `moon run zorm:test` | Host tests for schema, queries, snapshots, diff, and apply |
| `moon run zorm:coverage` | The same tests under kcov. Needs `kcov` on `PATH` |
| `moon run zorm:demo` | Print create and migration text, apply it, then skip the same tags |
| `moon run zorm:example` | Run the notes app against a real SQLite database. Needs `libsqlite3-dev` |
| `moon run zorm:check-wasm` | Compile a freestanding wasm32 object that imports this module. It does not run the tests |
| `moon run zorm:bench` | Time zorm statement construction. Always ReleaseFast |
| `moon run bench:compare` | Time the same four statements against the other frameworks |
| `moon run zorm:docs` | Preview the docs. Needs [`omint`](https://github.com/dbrrt/openmint#quick-start) on `PATH` |
| `moon run zorm:docs-check` | Check the pages and links of the docs. Needs `omint` |
| `moon run site:build` | Build the landing page |
| `moon run site:dev` | Start the landing page |

## Benchmarks

`./bench/run.sh` times building one parameterized statement and discarding it: each cell is the median nanoseconds of construction cost per statement, counted only when caller text stays out of the SQL, and this local run is not a ranking ([method](bench/README.md)).

| Target | filter | join | membership | insert |
| --- | ---: | ---: | ---: | ---: |
| **zorm 0.1.0** | **183 ns** | **233 ns** | **145 ns** | **97 ns** |
| Diesel 2.4.1 | 411 ns | 493 ns | 287 ns | 217 ns |
| SeaQuery 1.0.2 | 633 ns | 639 ns | 492 ns | 209 ns |
| TypeORM 1.1.4 | 1,043 ns | 913 ns | 620 ns | 989 ns |
| SeaORM 2.0.4 | 1,100 ns | 1,371 ns | 923 ns | 240 ns |
| sqlite_orm 1.9.1 | 1,227 ns | 1,543 ns | 714 ns | 576 ns |
| GORM 1.30.0 | 1,393 ns | 1,925 ns | 1,415 ns | 3,934 ns |
| Knex 3.3.0 | 1,453 ns | 1,852 ns | 1,195 ns | 948 ns |
| Kysely 0.28.20 | 1,810 ns | 2,962 ns | 1,179 ns | 1,255 ns |
| Squirrel 1.5.4 | 2,492 ns | 2,448 ns | 1,900 ns | 1,492 ns |
| Drizzle 0.45.2 | 11,847 ns | 16,298 ns | 8,790 ns | 5,714 ns |
| Peewee 3.17.8 | 71,027 ns | 79,580 ns | 65,310 ns | 32,960 ns |
| Django 5.2.17 | 91,958 ns | 89,483 ns | 72,182 ns | 12,770 ns |
| SQLAlchemy 2.0.44 | 117,238 ns | 112,472 ns | 73,584 ns | 66,730 ns |

## Security

Review a column, key, or foreign-key change yourself: the diff writes a `-- WARNING` comment for that change.

## License

[Apache-2.0](LICENSE). Contributions submitted for inclusion in zorm are licensed as Apache-2.0, with no additional terms.
