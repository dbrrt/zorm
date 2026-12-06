# Quickstart: Caller Cutover

## Prerequisites

Waves 001, 002, and 003 are implemented in this repository. `zig build test`, `zig build demo`, and `zig build check-wasm` pass here. The cooking API still depends on `../../lib/zorm`. Zig 0.16.0.

## Record, then switch

From `cuichette/platform/apps/api`, before editing the manifest:

```sh
zig build gen-migration > /tmp/zorm-before.sql
```

Point `.dependencies.zorm.path` at `../../../../zorm`. Then:

```sh
zig build gen-migration > /tmp/zorm-after.sql
cmp /tmp/zorm-before.sql /tmp/zorm-after.sql
zig build
zig build wasm
zig build test
```

## Expected

- `cmp` prints nothing and exits 0.
- The server build, the worker build, and the API tests exit 0.
- `build.zig.zon` contains `../../../../zorm` and does not contain `lib/zorm`.

## Failure

If `cmp` differs, fix the renderer in this repository and run the compare again. Do not edit the cooking schema to chase the new bytes. If the worker fails because this library imported the operating system, remove that import. Do not add a stub driver.
