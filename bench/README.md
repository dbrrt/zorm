# Statement construction benchmark

Compares the time to build one parameterized statement and discard it. The
timed loop does not execute SQL.

zorm renders text and bound values. The other columns are common ORMs and
query builders compiling the same four statements:

| Tool | What is timed |
|------|----------------|
| zorm | `toSql()` on a select, join, `IN` list, or insert, then free |
| Drizzle | `QueryBuilder` `toSQL()` for SQLite. Insert uses `toSQL()` on a proxy session that is never called, because the query builder has no insert |
| Kysely | `compile()` with `DummyDriver` and the SQLite compiler |
| Knex | `toSQL()` for the SQLite client, with no connection acquired |
| TypeORM | `getQuery()` after one sql.js dialector is initialized. The initialization opens an in-memory database; the timed calls do not run it |
| SQLAlchemy Core | `statement.compile()` with no engine |
| Peewee | `query.sql()` against an unopened SQLite database |
| Django | `sql_with_params()` and the insert compiler for the SQLite backend |
| GORM | `DryRun` statement text. Setup opens one in-memory SQLite database; the timed calls do not run |
| Squirrel | `ToSql()` with `?` placeholders. No database |

Prisma, Sequelize, and ActiveRecord are not timed. Sequelize's query generator
and ActiveRecord's `to_sql` quote caller values into the statement, which is a
different operation from binding them. Diesel is not in this run because this
machine has no Rust toolchain. A published execution benchmark times a driver
and a database. This library has no driver.

## Workloads

Each iteration is one statement. Caller text (`a@b.co`, `w1`) must stay out of
the SQL. The run fails if a tool interpolates it.

- **filter** — `id, email` from `users` where `email` equals a text and `age` is at least 18.
- **join** — `meal_slots` inner-joined to `week_plans` on id equality, filtered by `plan_id`.
- **membership** — `email` from `users` where `email` is one of three bound texts.
- **insert** — one row into `users` (`email`, `age`).

5,000 iterations per sample, 1,000 warmup iterations, five samples. The
printed `ns_per_op` is the median sample. zorm is built `ReleaseFast` and
frees every statement. The JavaScript and Python numbers include whatever
garbage collection ran during the sample. The Go numbers include allocation.

These figures are construction cost on one machine. They are not query
latency, and they are not a claim about production throughput.

## Run

From the repository root:

```sh
./bench/run.sh
```

The script installs `bench/js`, `bench/py/.venv`, and the Go modules on first
use. `node_modules` and the virtualenv are gitignored. Zig 0.16.0, Node,
Python 3, and Go are required.

`zig build bench` runs only the zorm column. It is always ReleaseFast, so a
debug `-Doptimize` does not change it.
