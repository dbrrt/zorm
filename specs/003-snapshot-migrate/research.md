# Research: Snapshots and Migrations

## Decision: Snapshot JSON is Zig's default encoding of the struct

**Decision**: A snapshot is format version 1 with `tables` and `indexes`. Column objects use the field names already in `snapshot.zig`: `name`, `type`, `not_null`, `primary_key`, `auto_increment`, `unique`, `default`, `references`. Indexes use `name`, `table`, `columns`, `unique`. Serialize with indented JSON. Parse with the standard JSON parser so a missing `indexes` field becomes an empty slice.

**Rationale**: That is the on-disk shape the in-tree tests round-trip. Callers who already wrote a snapshot without indexes must still load it.

**Alternatives considered**: A Drizzle Kit-compatible document. The README compares the workflow to Drizzle Kit and does not claim byte-compatible JSON. Matching Drizzle's document would break the in-tree round trip. Not this extraction.

## Decision: Diff order and the warning string stay

**Decision**: Emit, in this order: dropped tables, then for each surviving or new table either a full create or add-column / warning / drop-column, then drop indexes that are gone or changed, then create indexes that are new or changed. The warning line is exactly:

```text
-- WARNING: column "<table>"."<column>" changed; SQLite needs a table rebuild — review manually.
```

A column counts as changed when type, not-null, primary key, auto-increment, unique, or rendered default differs. Reference changes are not compared today and stay that way.

**Rationale**: The in-tree tests lock the table, column, and index texts. The warning is the honesty rule in Principle IV. Teaching the diff to notice foreign-key edits would be a new behavior.

**Alternatives considered**: Generate SQLite's 12-step table rebuild for a changed column. Rejected. The in-tree comment says that rewrite is unsafe to invent.

## Decision: Journal and apply semantics

**Decision**: Journal table `__zorm_migrations` with `tag` TEXT PRIMARY KEY and `applied_at` INTEGER NOT NULL, created with IF NOT EXISTS on every apply. Identity is the tag. Empty statement text still records the tag and does not call exec. The caller passes the timestamp. The in-memory executor records SQL and tags for tests and the walkthrough.

**Rationale**: Copied from `migrate.zig`. A second apply of the same tags must be a no-op even if someone edited the SQL later.

**Alternatives considered**: Hash the SQL and re-run when the hash changes. That would re-apply edited history. The in-tree design explicitly does not.

## Decision: Walkthrough stops at apply

**Decision**: `examples/demo.zig` shows declaration, create-table, two snapshots, a diff, and two applies. It does not render a query.

**Rationale**: Wave 002 is not a dependency. The in-tree demo's query section is covered by wave 002 tests.

**Alternatives considered**: Depend on wave 002 and port the demo whole. The roadmap allows 002 and 003 in either order after 001. A query section would break that.

## Decision: Root grows by the migration names

**Decision**: Import `snapshot.zig`, `diff.zig`, and `migrate.zig`. Re-export the contracted names. `MemoryExecutor` stays `zorm.migrate.MemoryExecutor`, which is how the in-tree demo constructs it.

**Rationale**: Matches the in-tree root, except this wave still must compile when `query.zig` is absent. Do not add a query import here.
