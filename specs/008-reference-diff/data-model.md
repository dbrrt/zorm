# Data Model: Reference Diff

No new types. Wave 003’s column snapshot already stores the reference.

## Reference

`Column snapshot.references`, when present:

| Field | Required | Notes |
|-------|----------|-------|
| table | yes | Referenced table name |
| column | yes | Referenced column name |
| on_delete | yes | Spelled delete action, including `NO ACTION` |

Absent on both sides is equal. Present on one side only is a change. A difference in any of the three fields is a change.

## Warning

The wave 003 review comment. One comment per changed column, whether the difference is storage, nullability, the key flags, the default, the reference, or several of those.

## Unchanged entities

- `Snapshot.format` stays 1.
- An added column is not a changed column. Its reference is rendered on the add.
- A dropped column stays a drop.
- Index create, drop, and rebuild stay as wave 003 defined them.

## Relationships

- Diff reads two snapshots. It does not write the journal.
- Create-table rendering does not call this comparison.
