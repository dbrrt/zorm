# Quickstart: Snapshots and Migrations

## Prerequisites

Wave 001 is implemented. Wave 002 is not required. Zig 0.16.0. No database server and no database file.

## Run

```sh
zig build test
zig build demo
zig build check-wasm
```

## Expected

- Tests exit 0, including the JSON round trip, the legacy snapshot with no indexes field, every diff fixture in [contracts/migrations.md](./contracts/migrations.md), and the double-apply counts.
- The demo exits 0, prints create and migration text, and reports a second apply that skips. It does not leave a database file in the working tree.
- `check-wasm` still exits 0 after the new imports.

## Failure

A warning that is missing, or an `ALTER` that tries to rewrite a changed column in place, fails the wave. Do not replace the warning with a table rebuild.
