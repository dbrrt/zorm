# Data Model: Caller Cutover

No new library types. The entities are dependency edges.

## Package dependency

| Field | Before | After |
|-------|--------|-------|
| Name | `zorm` | `zorm` |
| Path | `../../lib/zorm` relative to `apps/api` | `../../../../zorm` relative to `apps/api` |
| Module import | `zorm` | `zorm` |

One dependency entry. Two builds consume it with different targets.

## Host build

Native target and optimize flags the cooking API already passes. Produces the `cuichette-api` server binary.

## Worker build

`wasm32` freestanding, `ReleaseSmall`, entry disabled. Produces `src/router.wasm` in the API project.

## Generator recording

A byte string of stdout from `zig build gen-migration` in `apps/api`, taken against the in-tree path, kept long enough to compare with the run after the path change. Not committed as a fixture in this repository.

## In-tree copy

The directory `cuichette/platform/lib/zorm`. After the wave it is not named by `apps/api/build.zig.zon` or by `apps/api/build.zig`.

## Relationships

- Host build, worker build, generator, and API tests all resolve the same dependency entry.
- Application tables stay in `apps/api/src/schema.zig`. They are not copied here.
