# Data Model: Composite Primary Key

## Primary key

| Field | Required | Notes |
|-------|----------|-------|
| table | yes | The declared table name |
| columns | yes | Ordered column names. Length at least 2. Each column belongs to that table |

Not a column field. Not an index. A table has at most one.

## Create rules

The table rendered with a primary key must not also have a column whose `primary_key` or `auto_increment` flag is set. Those flags remain the wave 001 single-column key.

`createTable` without a primary key ignores this entity and keeps wave 001 text.

## Table snapshot

| Field | Required | Notes |
|-------|----------|-------|
| primary_key | no, default empty | Ordered names. Missing JSON means empty. Empty means the column flags are the key |

`Snapshot.format` stays 1. `Snapshot.tables` and `Snapshot.indexes` are unchanged.

## Diff

- New table with a non-empty `primary_key`: the create text includes the constraint.
- Existing table whose `primary_key` list differs: one review warning, no alter of the key, no rebuild.
- Empty on both sides: no key text. Column-flag changes still follow wave 003.

## Relationships

- Columns in the key are wave 001 columns of that table.
- Queries do not read this entity.
- Indexes stay independent. A unique index is not a primary key.
