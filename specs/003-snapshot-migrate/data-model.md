# Data Model: Snapshots and Migrations

## Snapshot

| Field | Required | Notes |
|-------|----------|-------|
| format | yes, default 1 | Bump only on an incompatible layout, in a later specification |
| tables | yes | Order is declaration order |
| indexes | no, default empty | Missing JSON field means empty |

An empty snapshot has no tables and no indexes. It is the "before" side of the first migration.

## Column snapshot

| Field | Required | Notes |
|-------|----------|-------|
| name | yes | |
| type | yes | DDL keyword: INTEGER, REAL, TEXT, BLOB |
| not_null | yes | |
| primary_key | yes | |
| auto_increment | yes | |
| unique | yes | |
| default | no | Rendered literal or expression, or absent |
| references | no | Table, column, and the spelled delete action |

String data from the declaration is borrowed. Rendered defaults are allocated. Callers build snapshots with an arena.

## Index snapshot

| Field | Required | Notes |
|-------|----------|-------|
| name | yes | |
| table | yes | |
| columns | yes | Ordered column names |
| unique | yes | |

## Migration

| Field | Required | Notes |
|-------|----------|-------|
| tag | yes | Stable identity. Not the SQL text |
| up_sql | yes | May be empty. May contain warning comments |

## Journal row

| Field | Required | Notes |
|-------|----------|-------|
| tag | yes | Primary key of `__zorm_migrations` |
| applied_at | yes | Caller-supplied unix seconds |

## Apply result

Counts of `applied` and `skipped`. A tag already in the journal increments skipped and does not run.

## State

1. Unseen tag: run text if non-empty, then record the tag.
2. Recorded tag: skip, even if the text changed.
3. Empty text: record the tag, do not run.

There is no down migration and no reorder of an already recorded tag.

## Relationships

- A snapshot is derived from wave 001 tables and indexes.
- A diff reads two snapshots and returns text. It does not write the journal.
- Apply reads migrations and talks only to an executor.
