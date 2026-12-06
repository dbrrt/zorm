# Data Model: Membership Filter

No new statement kinds. The condition tree gains one leaf.

## Membership condition

| Field | Required | Notes |
|-------|----------|-------|
| column | yes | Name of a wave 001 column. The caller passes the column, not a string |
| negated | yes | False renders `IN`. True renders `NOT IN` |
| values | yes | Ordered `Value` list. Length at least 1. Empty is `error.EmptyInList` |

`Value` is unchanged from wave 002: `nul`, `int` (`i64`), `real` (`f64`), `text`, `blob`, or `boolean`. Each entry is bound. None is interpolated.

## Rendered

`Rendered.sql` and `Rendered.params` are unchanged. Membership placeholders occupy `Rendered.params` in list order at the point the tree is visited.

## Relationships

- A membership condition is a `Condition` and composes under and, or, and not.
- It names one column of the statement’s table. This wave does not join.
- Insert, update, and delete keep their wave 002 shapes. A membership test is a filter on select, update, or delete.
