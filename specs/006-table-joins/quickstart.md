# Quickstart: Table Joins

## Prerequisites

Wave 002 is implemented. Wave 005 is not required. Zig 0.16.0.

## Run

```sh
zig build test
zig build check-wasm
```

## Expected

- Tests exit 0, including the inner-join fixture, the left-join fixture, and the unchanged one-table select.
- A repeated table and a column from outside the statement fail at compile time.
- `check-wasm` exits 0.

## Failure

A qualified name on a one-table statement, a bound value written into `ON`, or a join kind other than inner or left fails the wave.
