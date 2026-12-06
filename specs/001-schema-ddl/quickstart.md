# Quickstart: Schema and DDL

## Prerequisites

Zig 0.16.0. No database. The behavior reference is `cuichette/platform/lib/zorm` and is not on the build path.

## Run

From this repository:

```sh
zig build test
zig build check-wasm
```

## Expected

- `zig build test` exits 0.
- Tests cover name stamping, foreign-key cascade, the create-table fixture, the apostrophe default, and both index fixtures in [contracts/schema.md](./contracts/schema.md).
- `zig build check-wasm` exits 0 and does not run the test runner. It only compiles a freestanding wasm32 object.

## Failure

A byte difference against the contract is a failed wave. Do not edit the fixture to match new text. Copy the in-tree renderer and fix the port until the contract matches.
