# Quickstart: Reference Diff

## Prerequisites

Wave 003 is implemented. If wave 007 is also being implemented, land 007 first so `src/diff.zig` is edited once. Zig 0.16.0.

## Run

```sh
zig build test
zig build check-wasm
```

## Expected

- Tests exit 0, including a delete-action change, a target change, a gained reference, an identical reference, and an added column that still adds.
- The wave 003 warning fixture and the wave 001 create fixture still match.
- `check-wasm` exits 0.

## Failure

An empty diff when only the reference changed, a second warning sentence, or a table rebuild fails the wave.
