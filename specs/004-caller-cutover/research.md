# Research: Caller Cutover

## Decision: Path dependency, same package name

**Decision**: In `cuichette/platform/apps/api/build.zig.zon`, change the `zorm` dependency from `.path = "../../lib/zorm"` to `.path = "../../../../zorm"`. Leave `build.zig` as it is: it already calls `b.dependency("zorm", ...)` twice, once for the host and once for freestanding wasm32, and imports the module name `zorm`.

**Rationale**: The two trees are siblings under `/Users/david/dev`. A path dependency needs no git remote. This repository's origin is gone and it has no commits yet, so a URL dependency cannot be resolved. The package name and fingerprint were preserved in wave 001 so Zig sees the same package.

**Alternatives considered**: A git URL or a vendored copy inside the cooking platform. A URL does not resolve today. Vendoring would leave two sources of truth, which is the state this wave ends.

## Decision: Record generator bytes, then switch

**Decision**: Immediately before editing the manifest, run the cooking API's migration generator and save the stdout bytes. After the manifest change, run it again and require the same bytes. Do not edit `apps/api/src/schema.zig` or `gen_migration.zig` to make them match.

**Rationale**: There is no checked-in golden file. The in-tree ORM at the moment of the switch is the oracle. Principle VI is a byte compare, not a visual review.

**Alternatives considered**: Re-derive expected SQL by reading the schema. That can miss a spacing change. The generator output is the artifact the cooking deploy actually prints.

## Decision: Do not delete the in-tree tree in this wave

**Decision**: After the API manifest no longer points at `platform/lib/zorm`, leave that directory on disk. Do not import it from `apps/api`.

**Rationale**: The spec allows it to remain as a diff reference. Deleting it is a separate cleanup once the user wants the cooking tree smaller. The wave's gate is that the API build does not use it.

**Alternatives considered**: Delete `lib/zorm` in the same change. A green API build does not require the deletion, and removing it destroys the oracle used for the byte compare if someone needs to re-run it.

## Decision: Fix drifts in this library only

**Decision**: If the API tests or the generator bytes differ, change this repository's renderer until they match. Do not weaken an API assertion and do not fork the module per target.

**Rationale**: A host-only or wasm-only source fork would violate the single-package decision above. Weakening a test hides a Principle VI break.

**Alternatives considered**: Target-specific `zorm` files. Rejected. The cooking build already compiles one module for two targets.
