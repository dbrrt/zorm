# Data Model: Postgres Dialect

## Dialect

`schema.Dialect`

| Value | Who selects it | Effect |
|-------|----------------|--------|
| `sqlite` | The current entry points, by passing it | Today's statement text |
| `postgres` | The caller, on an `As` function or `toSqlAs` | The spellings in [contracts/postgres.md](./contracts/postgres.md) |

No other value. The dialect is not stored on a table declaration and not read from the environment.

## Boolean column

`Column.is_boolean`, default false. `boolean()` sets it true and leaves `sql_type` as integer.

| Renderer | `is_boolean` false | `is_boolean` true |
|----------|--------------------|-------------------|
| SQLite | `sql_type.ddl()` | `INTEGER` |
| Postgres | `sql_type.ddl()`, except real and blob | `BOOLEAN` |

A boolean default of integer `1` renders `TRUE` on Postgres. Integer `0` renders `FALSE`. SQLite still renders `1` and `0`.

## Column snapshot

`ColumnSnap` gains:

| Field | Required | Notes |
|-------|----------|-------|
| boolean | no | Default false. True when the column was declared with `boolean()`. |

`type` stays the SQLite keyword, including `INTEGER` for a boolean column. `Snapshot.format` stays 1. A JSON object without `boolean` parses as false.

## Placeholder

The render owns a counter.

| Dialect | Token | Counter |
|---------|-------|---------|
| sqlite | `?` | unused |
| postgres | `$n` | starts at 1, increments once per bound value |

The `Value` list is unchanged. A boolean value stays a boolean value. It is not written into the SQL.

## Postgres diff outcome

One outcome per existing column:

| Change | Outcome |
|--------|---------|
| type, nullability, default, or a combination of only those | one `ALTER COLUMN` per changed item |
| primary key, auto-increment, unique, or reference, alone or with anything else | one warning, no alter of that column |

Added and dropped columns and tables stay the statements wave 003 already emits, with Postgres type words on an add.

## Unchanged entities

- `SqlType` stays integer, real, text, blob.
- `Value` stays nul, int, real, text, blob, boolean.
- Index snapshots and index statements.
- The migration journal, tags, and the executor.
- SQLite warning sentence.

## Relationships

- Create and query rendering read the dialect argument and the column flag. They do not read a snapshot.
- Snapshot writing copies the flag. Snapshot reading defaults it.
- Diff reads two snapshots and the dialect. SQLite diff does not look at the flag except that the stored type word is still `INTEGER`.
