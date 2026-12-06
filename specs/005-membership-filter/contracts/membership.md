# Contract: Membership Filter

Extends the wave 002 query surface. Does not replace it.

## Root additions

- `inList`
- `notIn`

Existing wave 001–004 root names stay. Export nothing else in this wave.

## Match two texts

```text
SELECT "id" FROM "users" WHERE "id" IN (?, ?)
```

Bound values, in order: `ada`, `grace`.

## Exclude two texts

```text
SELECT "id" FROM "users" WHERE "status" NOT IN (?, ?)
```

Bound values, in order: `archived`, `deleted`.

## Match composed with a later comparison

```text
SELECT "id" FROM "users" WHERE ("id" IN (?, ?) AND "age" >= ?)
```

Bound values, in order: `ada`, `grace`, then the integer `18`.

## Empty list

`inList` or `notIn` with no values returns `error.EmptyInList`. No `Rendered` is returned.

## Unchanged

The wave 002 select, insert, update, delete, group, and aggregate fixtures still match [queries.md](../../002-query-builder/contracts/queries.md). A one-value list renders `IN (?)` or `NOT IN (?)`, not `=` or `<>`.
