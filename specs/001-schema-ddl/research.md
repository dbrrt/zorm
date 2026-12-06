# Research: Schema and DDL

## Decision: Move the declaration form as it is

**Decision**: Keep the struct-of-columns declaration the cooking schema already uses. `table` stamps each field's name and table name. A field that is not a column is a compile error.

**Rationale**: Principle VI. The cooking API declares every table this way. An anonymous-struct redesign would not compile those files.

**Alternatives considered**: A tuple of column pairs, closer to a Drizzle object literal. Zig promotes comptime-known struct literals to comptime fields, which cannot be filled in with each column's name. That form was already rejected when the in-tree ORM was written.

## Decision: SQLite / D1 spelling, including boolean

**Decision**: Storage classes are INTEGER, REAL, TEXT, and BLOB. Boolean is INTEGER. Identifiers are double-quoted. Text defaults are single-quoted with apostrophes doubled. Expression defaults are copied verbatim. `ON DELETE NO ACTION` is omitted. Primary key implies NOT NULL and does not also print UNIQUE. AUTOINCREMENT is rendered only on the primary-key clause.

**Rationale**: This is the spelling `ddl.zig` already tests, and the spelling `gen_migration` prints for the cooking schema.

**Alternatives considered**: Native BOOLEAN, unquoted identifiers, and always printing ON DELETE. Each would change bytes the cooking generator already emits.

## Decision: Package identity stays

**Decision**: `build.zig.zon` keeps `.name = .zorm`, version `0.1.0`, `minimum_zig_version = "0.16.0"`, and fingerprint `0x48471568053c64fb`. No dependencies.

**Rationale**: The cooking API already depends on a package with that name. A new fingerprint makes Zig treat the path change as a different package.

**Alternatives considered**: Let Zig generate a fresh fingerprint on first `build.zig.zon` write. Rejected because the cutover would then be an identity change, not a path change.

## Decision: This wave's root exports only schema and DDL

**Decision**: `src/zorm.zig` imports `schema.zig` and `ddl.zig` only. Query, snapshot, diff, and migrate re-exports arrive with their waves. Tests in those two files are pulled in from the root test block.

**Rationale**: The root file in the in-tree ORM imports every layer. Copying it in this wave would not compile until later files exist.

**Alternatives considered**: Copy the whole tree in wave 001 and let later waves be empty. Rejected because the wave split would no longer gate behavior.

## Decision: Wasm is a compile check, not a test run

**Decision**: `zig build test` runs on the host. `zig build check-wasm` compiles one exported function that references the module, targeted at freestanding wasm32. Tests are not executed on that target.

**Rationale**: The cooking worker links the module freestanding. The standard test runner is not a freestanding target. A compile of a tiny exporter catches an operating-system import without pretending to run tests in the browser.

**Alternatives considered**: `zig build test -Dtarget=wasm32-freestanding`. The test runner will not link there, so a red check would not mean the module is wrong.

## Decision: Source is copied from the in-tree files, not rewritten

**Decision**: `schema.zig` and `ddl.zig` are copied from `cuichette/platform/lib/zorm/src`. Behavior edits are out of scope unless a test and the contract disagree.

**Rationale**: The contracts below are taken from that tree's tests. A rewrite risks Principle VI for no caller benefit.

**Alternatives considered**: Re-implement from the spec prose. Rejected. The spec describes the tree; it is not a cleaner dialect.
