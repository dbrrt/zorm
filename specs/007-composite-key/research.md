# Research: Composite Primary Key

## Decision: A key sits beside the table

**Decision**: `primaryKey(table, columns)` returns a `PrimaryKey` with the table name and the ordered columns. It is not a field of the table struct. `createTableWithKey(alloc, table, key, if_not_exists)` renders the columns as today, then a table constraint `PRIMARY KEY ("a", "b")`. `createTable` is not given a new parameter.

**Rationale**: Wave 001 rejects a field that is not a `Column`. Indexes already live beside the table for that reason. Adding a parameter to `createTable` would touch every cooking call for a key most tables do not have.

**Alternatives considered**: Overload `createTable`. Zig does not overload. A sentinel optional at the call site would still change the signature. Rejected.

## Decision: Snapshot version stays 1

**Decision**: `TableSnap` gains `primary_key: []const []const u8 = &.{}`. Missing JSON means an empty list. An empty list means “use the column `primary_key` flags”, which is every snapshot written before this wave. `toJson` writes the field.

**Rationale**: The index list used the same default so old files still parse. A version bump would reject those files. The layout grows by an optional field, which the migration wave’s version rule allows.

**Alternatives considered**: Bump the format to 2 and require the field. That breaks the snapshots the cooking flow can already write. Rejected.

## Decision: A changed key warns

**Decision**: For a table that exists on both sides, compare the ordered key names. A difference emits the wave 003 warning for the table’s first key column that differs, or for the table name if the whole list moved, and emits no `ALTER` of the key and no rebuild. A table that is new renders `createTableWithKey` text, including the constraint. Column `primary_key` flags still participate in `columnChanged` as they do today.

**Rationale**: SQLite cannot add or swap a primary key in place. Principle IV already chose a warning over a generated rebuild.

**Alternatives considered**: Emit `ALTER TABLE` anyway. SQLite rejects it. Emit the 12-step rebuild. The migration wave forbids inventing that. Rejected.

## Decision: Contradictions fail before SQL

**Decision**: One column in the list, a column of another table, any column on the table with `primary_key` set, or any column on the table with `auto_increment` set, fails. The foreign column and the one-column list fail at compile time. The flag conflicts fail in `createTableWithKey` with a dedicated error.

**Rationale**: A composite key and `INTEGER PRIMARY KEY AUTOINCREMENT` are different SQLite shapes. Rendering both produces a statement SQLite will not run.

**Alternatives considered**: Drop auto-increment silently. That changes the caller’s declaration. Rejected.
