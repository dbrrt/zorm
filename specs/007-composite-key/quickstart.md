# Quickstart: Composite Primary Key

## Prerequisites

Waves 001 and 003 are implemented. Zig 0.16.0.

## Run

```sh
zig build test
zig build check-wasm
```

## Expected

- Tests exit 0, including the two-column create, the unchanged wave 001 create, the snapshot round trip, the legacy snapshot with no key field, and the key-change warning.
- Rejected declarations and rejected renders fail as the contract says.
- `check-wasm` exits 0.

## Failure

A changed single-column create statement, a key rendered as a column flag, or a table rebuild fails the wave.
