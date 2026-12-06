# Contract: Table Joins

Extends select. Insert, update, and delete are unchanged.

## Methods

On the select builder:

- `join(table, pairs)` renders `INNER JOIN`
- `leftJoin(table, pairs)` renders `LEFT JOIN`

No new root names. A repeated table, or a column from a table that is not in the statement, is a compile error.

## Inner join with one bound filter

Tables `meal_slots` and `week_plans`. Join `week_plans.id` to `meal_slots.plan_id`. Filter `meal_slots.plan_id` by one text.

```text
SELECT "meal_slots"."day_index", "week_plans"."id" FROM "meal_slots" INNER JOIN "week_plans" ON "week_plans"."id" = "meal_slots"."plan_id" WHERE "meal_slots"."plan_id" = ?
```

The bound value is that one text.

## Left join after an inner join

Add `recipes` with `recipes.id` equal to `meal_slots.recipe_id`, and select `recipes.title` as well.

```text
SELECT "meal_slots"."day_index", "recipes"."title" FROM "meal_slots" INNER JOIN "week_plans" ON "week_plans"."id" = "meal_slots"."plan_id" LEFT JOIN "recipes" ON "recipes"."id" = "meal_slots"."recipe_id"
```

No bound values.

## Two equalities on one attachment

`ON` lists the pairs in caller order, separated by ` AND `.

## One table

A select with no join matches [queries.md](../../002-query-builder/contracts/queries.md), including unqualified names.

## Out of this contract

Self-joins, aliases, right joins, full joins, cross joins, and joins on insert, update, or delete.
