# Quickstart: Postgres Dialect

## Prerequisites

Waves 001 through 008 are implemented. Zig 0.16.0.

## Run

```sh
zig build test
zig build check-wasm
```

## Expected

- Tests exit 0.
- The Postgres create fixture matches [contracts/postgres.md](./contracts/postgres.md), including identity, `BOOLEAN`, `TRUE`, `DOUBLE PRECISION`, and `BYTEA`.
- A two-value Postgres filter is `$1` and `$2` with the same parameter list as the SQLite filter.
- The schema-wave create fixture, the query fixtures, and the SQLite warning fixture still match when called the current way.
- A Postgres nullability change is `ALTER COLUMN … SET NOT NULL`. A Postgres reference change is one `review manually` warning and no alter of that column.
- A snapshot JSON object without `boolean` still parses. `format` is still 1.
- `check-wasm` exits 0.

## Failure

A changed SQLite fixture, a `?` in a Postgres statement, a caller value written into the SQL, a Postgres diff that rebuilds a table, or a snapshot file that no longer parses fails the wave.
