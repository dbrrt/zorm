# Quickstart: Membership Filter

## Prerequisites

Waves 001 and 002 are implemented. Zig 0.16.0.

## Run

```sh
zig build test
zig build check-wasm
```

## Expected

- Tests exit 0, including the two-value match, the two-value exclusion, the composed bound order, and both empty-list failures.
- The wave 002 fixtures still match.
- `check-wasm` exits 0.

## Failure

A list value written into the statement text, an empty list that returns a statement, or a changed wave 002 fixture fails the wave.
