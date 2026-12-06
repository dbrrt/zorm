"""Peewee and Django statement construction. Same samples as bench/py/run.py.

Peewee compiles against an unopened database. Django's SQLite backend supplies
the dialect; the timed loop reads compiled SQL and does not execute it.
"""

import time

import django
from django.conf import settings
from peewee import IntegerField, Model, SqliteDatabase, TextField

ITERS = 5000
WARMUP = 1000
SAMPLES = 5

db = SqliteDatabase(None)


class PUser(Model):
    id = IntegerField(primary_key=True)
    email = TextField()
    age = IntegerField(null=True)

    class Meta:
        database = db
        table_name = "users"


class PWeekPlan(Model):
    id = TextField(primary_key=True)

    class Meta:
        database = db
        table_name = "week_plans"


class PMealSlot(Model):
    day_index = IntegerField()
    plan_id = TextField()

    class Meta:
        database = db
        table_name = "meal_slots"


def peewee_size(query) -> int:
    sql, params = query.sql()
    return len(sql) + len(params)


def peewee_filter() -> int:
    return peewee_size(
        PUser.select(PUser.id, PUser.email).where((PUser.email == "a@b.co") & (PUser.age >= 18))
    )


def peewee_join() -> int:
    return peewee_size(
        PMealSlot.select(PMealSlot.day_index, PWeekPlan.id)
        .join(PWeekPlan, on=(PWeekPlan.id == PMealSlot.plan_id))
        .where(PMealSlot.plan_id == "w1")
    )


def peewee_membership() -> int:
    return peewee_size(PUser.select(PUser.email).where(PUser.email.in_(("a", "b", "c"))))


def peewee_insert() -> int:
    return peewee_size(PUser.insert(email="a@b.co", age=18))


settings.configure(
    DATABASES={"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": ":memory:"}},
    INSTALLED_APPS=[],
    USE_TZ=True,
)
django.setup()

from django.db import models  # noqa: E402
from django.db.models.sql.subqueries import InsertQuery  # noqa: E402


class DUser(models.Model):
    email = models.TextField()
    age = models.IntegerField(null=True)

    class Meta:
        app_label = "bench"
        db_table = "users"
        managed = False


class DWeekPlan(models.Model):
    id = models.TextField(primary_key=True)

    class Meta:
        app_label = "bench"
        db_table = "week_plans"
        managed = False


class DMealSlot(models.Model):
    day_index = models.IntegerField()
    plan = models.ForeignKey(DWeekPlan, db_column="plan_id", on_delete=models.DO_NOTHING)

    class Meta:
        app_label = "bench"
        db_table = "meal_slots"
        managed = False


def django_select(qs) -> int:
    sql, params = qs.query.sql_with_params()
    return len(sql) + len(params)


def django_filter() -> int:
    return django_select(DUser.objects.filter(email="a@b.co", age__gte=18).values("id", "email"))


def django_join() -> int:
    return django_select(
        DMealSlot.objects.filter(plan_id="w1").values("day_index", "plan__id")
    )


def django_membership() -> int:
    return django_select(DUser.objects.filter(email__in=["a", "b", "c"]).values("email"))


def django_insert() -> int:
    query = InsertQuery(DUser)
    query.insert_values(
        [DUser._meta.get_field("email"), DUser._meta.get_field("age")],
        [DUser(email="a@b.co", age=18)],
    )
    sql, params = query.get_compiler(using="default").as_sql()[0]
    return len(sql) + len(params)


def reject_literal(sql: str) -> None:
    if "a@b.co" in sql or "w1" in sql:
        raise SystemExit(f"caller value interpolated into SQL: {sql}")


def measure(name: str, framework: str, fn) -> None:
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
    print(f"{framework},{name},{ns},{ops}", flush=True)


reject_literal(PUser.select().where(PUser.email == "a@b.co").sql()[0])
reject_literal(PMealSlot.select().where(PMealSlot.plan_id == "w1").sql()[0])
reject_literal(PUser.insert(email="a@b.co").sql()[0])
reject_literal(DUser.objects.filter(email="a@b.co").query.sql_with_params()[0])
reject_literal(DMealSlot.objects.filter(plan_id="w1").query.sql_with_params()[0])

insert_sql = InsertQuery(DUser)
insert_sql.insert_values(
    [DUser._meta.get_field("email")],
    [DUser(email="a@b.co")],
)
reject_literal(insert_sql.get_compiler(using="default").as_sql()[0][0])

for workload in ("filter", "join", "membership", "insert"):
    measure(workload, "peewee", globals()[f"peewee_{workload}"])
    measure(workload, "django", globals()[f"django_{workload}"])
