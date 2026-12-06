"""Statement construction for SQLAlchemy Core. No engine, no database.

Keep iters, warmup, and samples aligned with bench/render.zig and bench/js/run.mjs.
"""

import time

from sqlalchemy import Column, Integer, MetaData, String, Table, and_, insert, select

ITERS = 5000
WARMUP = 1000
SAMPLES = 5

meta = MetaData()
users = Table(
    "users",
    meta,
    Column("id", Integer, primary_key=True),
    Column("email", String, nullable=False),
    Column("age", Integer),
)
meal_slots = Table(
    "meal_slots",
    meta,
    Column("day_index", Integer),
    Column("plan_id", String),
)
week_plans = Table(
    "week_plans",
    meta,
    Column("id", String, primary_key=True),
)


def reject_literal(sql: str) -> None:
    if "a@b.co" in sql or "w1" in sql:
        raise SystemExit(f"caller value interpolated into SQL: {sql}")


def filter_stmt() -> int:
    compiled = (
        select(users.c.id, users.c.email)
        .where(and_(users.c.email == "a@b.co", users.c.age >= 18))
        .compile()
    )
    return len(compiled.string) + len(compiled.params)


def join_stmt() -> int:
    compiled = (
        select(meal_slots.c.day_index, week_plans.c.id)
        .select_from(meal_slots.join(week_plans, week_plans.c.id == meal_slots.c.plan_id))
        .where(meal_slots.c.plan_id == "w1")
        .compile()
    )
    return len(compiled.string) + len(compiled.params)


def membership_stmt() -> int:
    compiled = select(users.c.email).where(users.c.email.in_(("a", "b", "c"))).compile()
    return len(compiled.string) + len(compiled.params)


def insert_stmt() -> int:
    compiled = insert(users).values(email="a@b.co", age=18).compile()
    return len(compiled.string) + len(compiled.params)


def measure(name: str, fn) -> None:
    for _ in range(WARMUP):
        fn()
    timings = []
    for _ in range(SAMPLES):
        start = time.perf_counter_ns()
        sink = 0
        for _ in range(ITERS):
            sink += fn()
        elapsed = time.perf_counter_ns() - start
        if sink == 0:
            raise SystemExit("empty statement")
        timings.append(elapsed // ITERS)
    timings.sort()
    ns = timings[SAMPLES // 2]
    ops = 0 if ns == 0 else 1_000_000_000 // ns
    print(f"sqlalchemy,{name},{ns},{ops}", flush=True)


def pretest() -> None:
    reject_literal(select(users.c.email).where(users.c.email == "a@b.co").compile().string)
    reject_literal(
        select(meal_slots.c.day_index)
        .select_from(meal_slots.join(week_plans, week_plans.c.id == meal_slots.c.plan_id))
        .where(meal_slots.c.plan_id == "w1")
        .compile()
        .string
    )


pretest()
measure("filter", filter_stmt)
measure("join", join_stmt)
measure("membership", membership_stmt)
measure("insert", insert_stmt)
