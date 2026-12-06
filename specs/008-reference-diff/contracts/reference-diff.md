# Contract: Reference Diff

No new root names.

## Warning

A reference change uses the wave 003 sentence:

```text
-- WARNING: column "users"."email" changed; SQLite needs a table rebuild — review manually.
```

The column and table in the sentence are the column that changed. The text does not contain `ALTER` of that column and does not contain a table rebuild.

The same sentence covers:

- `on_delete` changed, target unchanged
- referenced `table` or `column` changed
- a reference gained, or lost, on a column that exists on both sides

## Identical reference

Two snapshots that differ by nothing, including the same reference, produce an empty string.

## Added column

A column present only on the new side is still:

```text
ALTER TABLE "users" ADD COLUMN "org_id" INTEGER REFERENCES "orgs"("id") ON DELETE CASCADE;
```

Adjust the type and the `ON DELETE` clause to the snapshot. The line is an add, not a warning.

## Unchanged

- The required-mark warning fixture in [migrations.md](../../003-snapshot-migrate/contracts/migrations.md) still matches, and it is still one warning.
- The wave 001 create-table fixture is byte-for-byte unchanged.
- Query fixtures are byte-for-byte unchanged.
