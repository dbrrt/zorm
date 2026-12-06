# Contract: Composite Primary Key

## Root additions

- `PrimaryKey`
- `primaryKey`
- `createTableWithKey`

`createTable` and `createIndex` stay. Existing root names stay.

## Two-column key

`calendar_completions(account_id text not null references accounts.id on delete cascade, completion_key text not null, completed_at integer not null default (unixepoch()))`, key `(account_id, completion_key)`, if-not-exists off.

```text
CREATE TABLE "calendar_completions" (
  "account_id" TEXT NOT NULL REFERENCES "accounts"("id") ON DELETE CASCADE,
  "completion_key" TEXT NOT NULL,
  "completed_at" INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY ("account_id", "completion_key")
);
```

The constraint is the last line inside the parentheses. Column order is declaration order. Key order is the caller’s list.

## Unchanged single-column create

The wave 001 `users` fixture in [schema.md](../../001-schema-ddl/contracts/schema.md) still matches when rendered with `createTable`.

## Rejected

- A one-column `primaryKey` list: compile error.
- A column from another table: compile error.
- A composite key on a table that also has `primaryKey()` or `autoIncrement()`: render error, no statement.

## Snapshot

A round trip of the two-column table keeps `primary_key` as `account_id`, then `completion_key`. This JSON still parses, and the key list is empty:

```text
{"format":1,"tables":[{"name":"users","columns":[]}]}
```

## Diff

A new table from an empty snapshot includes the constraint above. Changing `primary_key` on a table that exists on both sides emits:

```text
-- WARNING: column "<table>"."<column>" changed; SQLite needs a table rebuild — review manually.
```

and does not emit `ALTER` or a rebuild. `<column>` is the first name that differs; if the lists differ only by length, it is the first name of the longer list.
