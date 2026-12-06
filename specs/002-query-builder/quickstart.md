# Quickstart: Query Builder

## Prerequisites

Wave 001 is implemented. `zig build test` already passes for schema and DDL. Zig 0.16.0. No database.

## Run

```sh
zig build test
```

## Expected

- The process exits 0.
- Query tests match every statement and parameter list in [contracts/queries.md](./contracts/queries.md).
- A mismatched insert row and an insert with no rows fail.
- Schema and DDL tests from wave 001 still pass.

## Failure

A statement that contains a bound text or integer data value is a failed wave. Limit and offset literals are the only numbers written into the text on purpose.
