// Knex and TypeORM statement construction. Same samples as bench/js/run.mjs.
// Knex compiles with no connection. TypeORM's sql.js dialector is initialized
// once so the query builder has a dialect; getQuery() does not execute.

import knex from "knex";
import { DataSource } from "typeorm";

const iters = 5000;
const warmup = 1000;
const samples = 5;

function rejectLiteral(sql) {
  if (sql.includes("a@b.co") || sql.includes("w1")) {
    throw new Error(`caller value interpolated into SQL: ${sql}`);
  }
}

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

const kx = knex({ client: "sqlite3", useNullAsDefault: true });

const knexWork = {
  filter() {
    const q = kx("users").select("id", "email").where("email", "a@b.co").andWhere("age", ">=", 18).toSQL();
    return q.sql.length + q.bindings.length;
  },
  join() {
    const q = kx("meal_slots")
      .innerJoin("week_plans", "week_plans.id", "meal_slots.plan_id")
      .select("meal_slots.day_index", "week_plans.id")
      .where("meal_slots.plan_id", "w1")
      .toSQL();
    return q.sql.length + q.bindings.length;
  },
  membership() {
    const q = kx("users").select("email").whereIn("email", ["a", "b", "c"]).toSQL();
    return q.sql.length + q.bindings.length;
  },
  insert() {
    const q = kx("users").insert({ email: "a@b.co", age: 18 }).toSQL();
    return q.sql.length + q.bindings.length;
  },
};

const ds = new DataSource({ type: "sqljs", synchronize: false, entities: [] });
await ds.initialize();

function typeormSize(qb) {
  return qb.getQuery().length + Object.keys(qb.getParameters()).length;
}

const typeormWork = {
  filter() {
    return typeormSize(
      ds
        .createQueryBuilder()
        .select(["users.id", "users.email"])
        .from("users", "users")
        .where("users.email = :email", { email: "a@b.co" })
        .andWhere("users.age >= :age", { age: 18 }),
    );
  },
  join() {
    return typeormSize(
      ds
        .createQueryBuilder()
        .select(["meal_slots.day_index", "week_plans.id"])
        .from("meal_slots", "meal_slots")
        .innerJoin("week_plans", "week_plans", "week_plans.id = meal_slots.plan_id")
        .where("meal_slots.plan_id = :plan", { plan: "w1" }),
    );
  },
  membership() {
    return typeormSize(
      ds
        .createQueryBuilder()
        .select("users.email")
        .from("users", "users")
        .where("users.email IN (:...emails)", { emails: ["a", "b", "c"] }),
    );
  },
  insert() {
    return typeormSize(
      ds.createQueryBuilder().insert().into("users").values({ email: "a@b.co", age: 18 }),
    );
  },
};

rejectLiteral(knexWork.filter() && kx("users").select("id").where("email", "a@b.co").toSQL().sql);
rejectLiteral(kx("meal_slots").where("plan_id", "w1").toSQL().sql);
rejectLiteral(kx("users").insert({ email: "a@b.co" }).toSQL().sql);
rejectLiteral(
  ds.createQueryBuilder().select("users.id").from("users", "users").where("users.email = :email", { email: "a@b.co" }).getQuery(),
);
rejectLiteral(
  ds
    .createQueryBuilder()
    .select("meal_slots.day_index")
    .from("meal_slots", "meal_slots")
    .where("meal_slots.plan_id = :plan", { plan: "w1" })
    .getQuery(),
);
rejectLiteral(ds.createQueryBuilder().insert().into("users").values({ email: "a@b.co", age: 18 }).getQuery());

for (const name of ["filter", "join", "membership", "insert"]) {
  measure(name, "knex", knexWork[name]);
  measure(name, "typeorm", typeormWork[name]);
}

await ds.destroy();
await kx.destroy();
