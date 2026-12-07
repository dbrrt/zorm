# zorm waves

Extract the Zig ORM from the cooking platform (`cuichette/platform/lib/zorm`)
into this repository. The in-tree package is v0.1.0: a SQLite / D1 schema
declaration, create-statement rendering, a parameterized query builder, JSON
schema snapshots, a snapshot diff, and tag-idempotent migration apply. It does
not open a database. The cooking API (`cuichette/platform/apps/api`) imports it
for the host server, the freestanding wasm32 worker, and migration generation.

Behavior reference until wave 004: `cuichette/platform/lib/zorm`. After 004,
this repository is the reference.

## Order

| Wave | Directory | Depends on | Delivers |
|------|-----------|------------|----------|
| 001 | `specs/001-schema-ddl` | — | The package. Declare tables, columns, and indexes. Emit create-table and create-index text. |
| 002 | `specs/002-query-builder` | 001 | Parameterized select, insert, update, and delete. |
| 003 | `specs/003-snapshot-migrate` | 001 | JSON snapshots, diff SQL, idempotent apply, the walkthrough. Does not need 002. |
| 004 | `specs/004-caller-cutover` | 001, 002, 003 | The cooking API depends on this package for host and wasm32. The in-tree copy is not imported. |
| 005 | `specs/005-membership-filter` | 002 | `IN` and `NOT IN` of bound values on one declared column. An empty list fails the render. |
| 006 | `specs/006-table-joins` | 002 | `INNER JOIN` and `LEFT JOIN` on column equality. One-table statements stay unqualified. |
| 007 | `specs/007-composite-key` | 001, 003 | A primary key of two or more columns. Single-column create text stays. A key change warns. |
| 008 | `specs/008-reference-diff` | 003 | A foreign-key edit warns. No table rebuild. Create text stays. |
| 009 | `specs/009-postgres-dialect` | 008 | Caller-named Postgres statement text. SQLite entry points stay. |

002 and 003 can be implemented in either order after 001. 004 waits until all
three are in this repository, so the switch drops a whole library rather than
a subset.

005 and 006 both edit `src/query.zig`, so they are not implemented together.
006 does not require 005; a membership test composes with a join if 005 has
already landed. 007 edits schema, DDL, snapshot, and diff, and can be tasked
beside 005. 008 edits `src/diff.zig` and follows 007 when both are in progress.

Waves 001 through 004 are implemented. Their tasks are in
`specs/001-schema-ddl/tasks.md`, `specs/002-query-builder/tasks.md`,
`specs/003-snapshot-migrate/tasks.md`, and `specs/004-caller-cutover/tasks.md`.
This repository is the behavior reference. The cooking API depends on it.
`cuichette/platform/lib/zorm` remains on disk and is not on the API build path.

Waves 005 through 008 are implemented. Their tasks are in
`specs/005-membership-filter/tasks.md`, `specs/006-table-joins/tasks.md`,
`specs/007-composite-key/tasks.md`, and `specs/008-reference-diff/tasks.md`.
Nothing further is scheduled. A new capability needs its own specification.

`.specify/feature.json` points at `specs/009-postgres-dialect`.

## Still unscheduled

A built-in SQLite, D1, or Postgres driver, and automatic table-rebuild
migrations. A driver would need a constitution amendment: the library does
not own a connection. A rebuild stays out until a specification says the
caller asked for that column. Query execution stays with the caller: this
library returns statement text and bound values. Postgres statement text is
specified in wave 009 and is not implemented yet.

Self-joins and aliases are not part of 006. They wait for their own
specification.

## Active feature

`001-schema-ddl` through `004-caller-cutover` are implemented. In this
repository, `zig build test`, `zig build demo`, and `zig build check-wasm`
pass. In the cooking API, `zig build`, `zig build wasm`, and `zig build test`
pass against this package, and the migration generator prints the same SQL as
it did against the in-tree ORM.

`005-membership-filter` through `008-reference-diff` are implemented:
`zig build test` and `zig build check-wasm` pass. A foreign-key change on an
existing column warns and does not rebuild the table. An added column still
renders its reference.

`009-postgres-dialect` is specified and planned. It is not implemented. The
caller names Postgres at the render call. Current entry points stay SQLite.
