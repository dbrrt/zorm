# Contract: Queries

Parity reference: the tests in `cuichette/platform/lib/zorm/src/query.zig`. Table `users` has `id`, `email`, `name`, `age`.

Bound values are listed after each statement in order. They must not appear inside the statement text.

## Select

```text
SELECT "id", "email" FROM "users" WHERE "age" >= ? AND "name" IS NOT NULL ORDER BY "email" LIMIT 10 OFFSET 20
```

Params: `18`.

No column list renders `SELECT *`. Ascending order has no `ASC`. Descending appends ` DESC`.

## Insert

```text
INSERT INTO "users" ("email", "name") VALUES (?, ?) RETURNING "id"
```

Params: `a@b.co`, `Ada`.

Two rows:

```text
INSERT INTO "users" ("email", "name") VALUES (?, ?), (?, ?)
```

Params: `a@b.co`, `Ada`, `g@h.co`, `Grace`.

A later row with a different length or different column order fails with `RowShapeMismatch`. No rows fails with `NoValues`.

## Update

```text
UPDATE "users" SET "name" = ? WHERE "id" = ?
```

Params: `Grace`, `7`.

No assignments fails with `NoValues`. No condition omits the WHERE clause.

## Delete

```text
DELETE FROM "users" WHERE "age" < ?
```

Params: `13`.

No condition is `DELETE FROM "users"` with an empty param list.

## Nested conditions

```text
SELECT * FROM "users" WHERE ("age" >= ? AND ("email" LIKE ? OR NOT ("name" IS NULL)))
```

Params: `18`, `%@z.dev`.

Repeated filters:

```text
SELECT * FROM "users" WHERE "age" >= ? AND ("name" = ? OR "name" = ?)
```

Params: `18`, `Ada`, `Grace`.

## Aggregates

```text
SELECT "age", COUNT(*) AS "n" FROM "users" GROUP BY "age" HAVING "n" > ? ORDER BY "age"
```

Params: `1`.

```text
SELECT AVG("age") AS "avg_age", MAX("age") FROM "users"
```

Params: none.

## Root additions

This wave adds to the wave 001 root, and does not remove those names:

- Module: `query`
- Types: `Value`, `Predicate`, `Condition`, `AggFn`, `Assignment`, `Rendered`
- Builders: `select`, `insert`, `update`, `delete`
- Helpers: `set`, `eq`, `ne`, `lt`, `lte`, `gt`, `gte`, `like`, `isNull`, `isNotNull`, `and_`, `or_`, `not_`

`AggFn` values: `count`, `sum`, `avg`, `min`, `max`.
