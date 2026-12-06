// Statement construction for Drizzle and Kysely. No database is opened.
// Keep iters, warmup, and samples aligned with bench/render.zig and bench/py/run.py.

import { sqliteTable, integer, text, QueryBuilder } from "drizzle-orm/sqlite-core";
import { and, eq, gte, inArray } from "drizzle-orm";
import { drizzle } from "drizzle-orm/sqlite-proxy";
import {
  DummyDriver,
  Kysely,
  SqliteAdapter,
  SqliteQueryCompiler,
} from "kysely";

const iters = 5000;
const warmup = 1000;
const samples = 5;

const users = sqliteTable("users", {
  id: integer("id").primaryKey({ autoIncrement: true }),
  email: text("email").notNull(),
  age: integer("age"),
});
const mealSlots = sqliteTable("meal_slots", {
  day_index: integer("day_index"),
  plan_id: text("plan_id"),
});
const weekPlans = sqliteTable("week_plans", {
  id: text("id").primaryKey(),
});

const qb = new QueryBuilder();
// QueryBuilder has no insert. toSQL() on a proxy session builds the statement
// and does not call the driver. The callback throws if it does.
const insertDb = drizzle(async () => {
  throw new Error("drizzle executed SQL during construction");
});

function rejectLiteral(sql) {
  if (sql.includes("a@b.co") || sql.includes("w1")) {
    throw new Error(`caller value interpolated into SQL: ${sql}`);
  }
}

const drizzleWork = {
  filter() {
    const q = qb
      .select({ id: users.id, email: users.email })
      .from(users)
      .where(and(eq(users.email, "a@b.co"), gte(users.age, 18)))
      .toSQL();
    return q.sql.length + q.params.length;
  },
  join() {
    const q = qb
      .select({ day_index: mealSlots.day_index, id: weekPlans.id })
      .from(mealSlots)
      .innerJoin(weekPlans, eq(weekPlans.id, mealSlots.plan_id))
      .where(eq(mealSlots.plan_id, "w1"))
      .toSQL();
    return q.sql.length + q.params.length;
  },
  membership() {
    const q = qb
      .select({ email: users.email })
      .from(users)
      .where(inArray(users.email, ["a", "b", "c"]))
      .toSQL();
    return q.sql.length + q.params.length;
  },
  insert() {
    const q = insertDb.insert(users).values({ email: "a@b.co", age: 18 }).toSQL();
    return q.sql.length + q.params.length;
  },
};

const db = new Kysely({
  dialect: {
    createAdapter: () => new SqliteAdapter(),
    createDriver: () => new DummyDriver(),
    createQueryCompiler: () => new SqliteQueryCompiler(),
  },
});

const kyselyWork = {
  filter() {
    const q = db
      .selectFrom("users")
      .select(["id", "email"])
      .where("email", "=", "a@b.co")
      .where("age", ">=", 18)
      .compile();
    return q.sql.length + q.parameters.length;
  },
  join() {
    const q = db
      .selectFrom("meal_slots")
      .innerJoin("week_plans", "week_plans.id", "meal_slots.plan_id")
      .select(["meal_slots.day_index", "week_plans.id"])
      .where("meal_slots.plan_id", "=", "w1")
      .compile();
    return q.sql.length + q.parameters.length;
  },
  membership() {
    const q = db
      .selectFrom("users")
      .select("email")
      .where("email", "in", ["a", "b", "c"])
      .compile();
    return q.sql.length + q.parameters.length;
  },
  insert() {
    const q = db.insertInto("users").values({ email: "a@b.co", age: 18 }).compile();
    return q.sql.length + q.parameters.length;
  },
};

function measure(name, framework, fn) {
  for (let i = 0; i < warmup; i++) fn();
  const timings = [];
  for (let s = 0; s < samples; s++) {
    const start = process.hrtime.bigint();
    let sink = 0;
    for (let i = 0; i < iters; i++) sink += fn();
    const elapsed = process.hrtime.bigint() - start;
    if (sink === 0) throw new Error("empty statement");
    timings.push(Number(elapsed / BigInt(iters)));
  }
  timings.sort((a, b) => a - b);
  const ns = timings[(samples / 2) | 0];
  const ops = ns === 0 ? 0 : Math.floor(1_000_000_000 / ns);
  process.stdout.write(`${framework},${name},${ns},${ops}\n`);
}

function pretest() {
  rejectLiteral(qb.select().from(users).where(eq(users.email, "a@b.co")).toSQL().sql);
  rejectLiteral(
    qb
      .select()
      .from(mealSlots)
      .innerJoin(weekPlans, eq(weekPlans.id, mealSlots.plan_id))
      .where(eq(mealSlots.plan_id, "w1"))
      .toSQL().sql,
  );
  rejectLiteral(insertDb.insert(users).values({ email: "a@b.co", age: 18 }).toSQL().sql);
  rejectLiteral(db.selectFrom("users").select("id").where("email", "=", "a@b.co").compile().sql);
  rejectLiteral(
    db
      .selectFrom("meal_slots")
      .innerJoin("week_plans", "week_plans.id", "meal_slots.plan_id")
      .select("meal_slots.day_index")
      .where("meal_slots.plan_id", "=", "w1")
      .compile().sql,
  );
  rejectLiteral(db.insertInto("users").values({ email: "a@b.co", age: 18 }).compile().sql);
}

pretest();
for (const name of ["filter", "join", "membership", "insert"]) {
  measure(name, "drizzle", drizzleWork[name]);
  measure(name, "kysely", kyselyWork[name]);
}
