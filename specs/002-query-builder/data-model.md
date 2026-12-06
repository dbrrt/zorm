# Data Model: Query Builder

No rows are fetched. The caller holds builders and then a rendered statement.

## Bound value

One of: null, integer (`i64`), real (`f64`), text, blob, boolean. Appears only in the parameter list. Order matches `?` left to right.

## Condition

| Form | Holds |
|------|--------|
| Comparison | Column name, operator, one bound value |
| Null test | Column name, is-null or is-not-null |
| And / or | A list of conditions |
| Not | One condition |

Operators: `=`, `<>`, `<`, `<=`, `>`, `>=`, `LIKE`.

A list of top-level conditions on one builder is joined with AND when rendered. Groups add parentheses.

## Assignment

A column name and one bound value. Used by insert and update.

## Rendered statement

| Field | Notes |
|-------|-------|
| sql | Caller-owned text |
| params | Caller-owned list of bound values, same order as `?` |

Limit and offset, when set, are integer literals in `sql` and are not params.

## Builders

| Builder | Required to render | Optional |
|---------|--------------------|----------|
| Select | A table | Column list, filters, group-by, having, order, limit, offset, count, aggregates |
| Insert | At least one row of at least one assignment | More rows of the same shape, returning columns |
| Update | At least one assignment | Filters |
| Delete | A table | Filters |

Select with an empty column list renders `*`.

## Relationships

- Every column reference comes from a wave 001 table declaration, except a having alias the caller builds by name.
- One statement names one table.
- Parameters never include limit or offset.
