# Implementation Plan: Caller Cutover

**Branch**: `004-caller-cutover` | **Date**: 2026-12-05 | **Spec**: [spec.md](./spec.md)

**Input**: Feature specification from `/specs/004-caller-cutover/spec.md`

## Summary

Point the cooking API at this repository for the host server, the freestanding worker, and migration generation. Generated SQL must match a recording taken immediately before the switch. Decisions are in [research.md](./research.md).

## Technical Context

**Language/Version**: Zig 0.16.0 in both repositories.

**Primary Dependencies**: This package, via a relative path. The API build graph does not change except that path.

**Storage**: N/A. The generator prints SQL. It does not apply it in this wave.

**Testing**: `cmp` on generator stdout, then `zig build`, `zig build wasm`, and `zig build test` in `cuichette/platform/apps/api`. See [quickstart.md](./quickstart.md).

**Target Platform**: Host for the server and the generator. Freestanding wasm32 for the worker.

**Project Type**: Dependency cutover. Library code changes only if a byte compare or a wasm link fails.

**Performance Goals**: No speed claim. The worker stays `ReleaseSmall`, as today.

**Constraints**: One module name (`zorm`). No cooking schema moved here. No API test weakened. In-tree tree not deleted. Depends on 001, 002, and 003.

**Scale/Scope**: One manifest path. The API already imports `zorm` from `schema.zig`, `accounts.zig`, `cuisines.zig`, `ingredients.zig`, `pantry.zig`, `recipes.zig`, `plans.zig`, `gen_migration.zig`, and the router tests.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Gate | Plan condition | Result |
|------|----------------|--------|
| I. Values stay parameters | No statement builder is rewritten in this wave unless a compare fails, in which case the fix restores bound parameters rather than interpolating. | Pass |
| II. One dialect, named | The generator compare locks the SQLite text the API already ships. | Pass |
| III. Columns are the names | Cooking declarations stay in the API and keep compiling against wave 001. | Pass |
| IV. Migrations are idempotent and honest | This wave does not change apply. Generator output is create-table text, compared as bytes. | Pass |
| V. The library does not own a connection | The cutover does not add a driver to satisfy the worker. | Pass |
| VI. Extraction preserves caller SQL | `cmp` of before and after generator stdout is the gate. Schema sources are not edited to force a match. | Pass |
| Platform and extraction | Host and freestanding wasm32 are the two existing dependency builds. After this wave the in-tree copy is not the reference. | Pass |
| Development workflow | Starts only after 001, 002, and 003 are implemented. Does not add joins or a dialect. | Pass |

**Post-design re-check**: Passed. The only planned source edit outside this repository is the path in `apps/api/build.zig.zon`. `build.zig` stays because the module name is unchanged.

## Project Structure

### Documentation (this feature)

```text
specs/004-caller-cutover/
├── plan.md
├── research.md
├── data-model.md
├── quickstart.md
├── contracts/
│   └── dependency.md
└── tasks.md             # later, /speckit-tasks
```

### Source Code

```text
cuichette/platform/apps/api/build.zig.zon    # path only
```

This repository gains no new module in the success path. A renderer fix, if a compare fails, lands in the wave 001–003 files that own that statement.

**Structure Decision**: The API already builds `zorm` twice from one dependency key. Changing the path keeps those two `b.dependency` calls honest. Deleting `platform/lib/zorm` is not part of the change.

## Public API

No new exports. The dependency contract is [contracts/dependency.md](./contracts/dependency.md).

## Complexity Tracking

No constitution violations.
