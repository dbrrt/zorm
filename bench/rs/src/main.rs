//! Diesel, SeaQuery, and SeaORM statement construction. Same samples as the
//! other benches. Diesel renders through the SQLite backend's query builder
//! and bind collector; that API is behind Diesel's backend-extension feature.
//! SeaQuery builds with `SqliteQueryBuilder`. SeaORM builds a `Statement`.
//! None of them opens a database.

use std::hint::black_box;
use std::time::Instant;

use diesel::prelude::*;
use diesel::query_builder::{QueryBuilder, QueryFragment};
use diesel::sqlite::{Sqlite, SqliteBindCollector, SqliteQueryBuilder};
use sea_orm::entity::ActiveValue::Set;
use sea_orm::{
    ColumnTrait, DbBackend, EntityTrait, JoinType, QueryFilter, QuerySelect, QueryTrait,
    RelationTrait,
};
use sea_query::{Expr, ExprTrait, Iden, Query, SqliteQueryBuilder as SeaSqlite};

const ITERS: usize = 5000;
const WARMUP: usize = 1000;
const SAMPLES: usize = 5;

diesel::table! {
    users (id) {
        id -> Integer,
        email -> Text,
        age -> Integer,
    }
}

diesel::table! {
    meal_slots (day_index) {
        day_index -> Integer,
        plan_id -> Text,
    }
}

diesel::table! {
    week_plans (id) {
        id -> Text,
    }
}

diesel::allow_tables_to_appear_in_same_query!(meal_slots, week_plans);

#[derive(Clone, Copy, Debug, Iden)]
enum Users {
    Table,
    Id,
    Email,
    Age,
}

#[derive(Clone, Copy, Debug, Iden)]
enum MealSlots {
    Table,
    DayIndex,
    PlanId,
}

#[derive(Clone, Copy, Debug, Iden)]
enum WeekPlans {
    Table,
    Id,
}

mod orm {
    pub mod users {
        use sea_orm::entity::prelude::*;

        #[derive(Clone, Debug, PartialEq, Eq, DeriveEntityModel)]
        #[sea_orm(table_name = "users")]
        pub struct Model {
            #[sea_orm(primary_key)]
            pub id: i32,
            pub email: String,
            pub age: i32,
        }

        #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
        pub enum Relation {}

        impl ActiveModelBehavior for ActiveModel {}
    }

    pub mod weeks {
        use sea_orm::entity::prelude::*;

        #[derive(Clone, Debug, PartialEq, Eq, DeriveEntityModel)]
        #[sea_orm(table_name = "week_plans")]
        pub struct Model {
            #[sea_orm(primary_key, auto_increment = false)]
            pub id: String,
        }

        #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
        pub enum Relation {}

        impl ActiveModelBehavior for ActiveModel {}
    }

    pub mod meals {
        use sea_orm::entity::prelude::*;

        #[derive(Clone, Debug, PartialEq, Eq, DeriveEntityModel)]
        #[sea_orm(table_name = "meal_slots")]
        pub struct Model {
            #[sea_orm(primary_key, auto_increment = false)]
            pub day_index: i32,
            pub plan_id: String,
        }

        #[derive(Copy, Clone, Debug, EnumIter, DeriveRelation)]
        pub enum Relation {
            #[sea_orm(
                belongs_to = "super::weeks::Entity",
                from = "Column::PlanId",
                to = "super::weeks::Column::Id"
            )]
            WeekPlan,
        }

        impl ActiveModelBehavior for ActiveModel {}
    }
}

fn check(sql: &str, what: &str, needles: &[&str], placeholders: usize) {
    let lower = sql.to_ascii_lowercase();
    if lower.contains("a@b.co") || lower.contains("w1") {
        panic!("{what}: caller value interpolated into SQL: {sql}");
    }
    let found = sql.bytes().filter(|byte| *byte == b'?').count();
    if found != placeholders {
        panic!("{what}: expected {placeholders} placeholders, found {found}: {sql}");
    }
    for needle in needles {
        if !lower.contains(&needle.to_ascii_lowercase()) {
            panic!("{what}: missing {needle}: {sql}");
        }
    }
}

fn render_diesel(query: &impl QueryFragment<Sqlite>) -> (String, usize) {
    let mut builder = SqliteQueryBuilder::new();
    query
        .to_sql(&mut builder, &Sqlite)
        .expect("diesel to_sql");
    let mut collector = SqliteBindCollector::new();
    query
        .collect_binds(&mut collector, &mut (), &Sqlite)
        .expect("diesel binds");
    let count = collector.binds().count();
    (builder.finish(), count)
}

fn diesel_filter() -> (String, usize) {
    let query = users::table
        .filter(users::email.eq("a@b.co"))
        .filter(users::age.ge(18))
        .select((users::id, users::email));
    render_diesel(&query)
}

fn diesel_join() -> (String, usize) {
    let query = meal_slots::table
        .inner_join(week_plans::table.on(week_plans::id.eq(meal_slots::plan_id)))
        .filter(meal_slots::plan_id.eq("w1"))
        .select((meal_slots::day_index, week_plans::id));
    render_diesel(&query)
}

fn diesel_membership() -> (String, usize) {
    let query = users::table
        .filter(users::email.eq_any(["a", "b", "c"]))
        .select(users::email);
    render_diesel(&query)
}

fn diesel_insert() -> (String, usize) {
    let query = diesel::insert_into(users::table).values((
        users::email.eq("a@b.co"),
        users::age.eq(18),
    ));
    render_diesel(&query)
}

fn sea_filter() -> (String, usize) {
    let (sql, values) = Query::select()
        .columns([Users::Id, Users::Email])
        .from(Users::Table)
        .and_where(Expr::col(Users::Email).eq("a@b.co"))
        .and_where(Expr::col(Users::Age).gte(18))
        .build(SeaSqlite);
    (sql, values.0.len())
}

fn sea_join() -> (String, usize) {
    let (sql, values) = Query::select()
        .column((MealSlots::Table, MealSlots::DayIndex))
        .column((WeekPlans::Table, WeekPlans::Id))
        .from(MealSlots::Table)
        .inner_join(
            WeekPlans::Table,
            Expr::col((WeekPlans::Table, WeekPlans::Id))
                .equals((MealSlots::Table, MealSlots::PlanId)),
        )
        .and_where(Expr::col((MealSlots::Table, MealSlots::PlanId)).eq("w1"))
        .build(SeaSqlite);
    (sql, values.0.len())
}

fn sea_membership() -> (String, usize) {
    let (sql, values) = Query::select()
        .column(Users::Email)
        .from(Users::Table)
        .and_where(Expr::col(Users::Email).is_in(["a", "b", "c"]))
        .build(SeaSqlite);
    (sql, values.0.len())
}

fn sea_insert() -> (String, usize) {
    let (sql, values) = Query::insert()
        .into_table(Users::Table)
        .columns([Users::Email, Users::Age])
        .values_panic([Expr::value("a@b.co"), Expr::value(18)])
        .build(SeaSqlite);
    (sql, values.0.len())
}

fn orm_size(statement: sea_orm::Statement) -> (String, usize) {
    let count = statement.values.as_ref().map(|values| values.0.len()).unwrap_or(0);
    (statement.sql, count)
}

fn orm_filter() -> (String, usize) {
    orm_size(
        orm::users::Entity::find()
            .select_only()
            .column(orm::users::Column::Id)
            .column(orm::users::Column::Email)
            .filter(orm::users::Column::Email.eq("a@b.co"))
            .filter(orm::users::Column::Age.gte(18))
            .build(DbBackend::Sqlite),
    )
}

fn orm_join() -> (String, usize) {
    orm_size(
        orm::meals::Entity::find()
            .select_only()
            .column(orm::meals::Column::DayIndex)
            .column(orm::weeks::Column::Id)
            .join(JoinType::InnerJoin, orm::meals::Relation::WeekPlan.def())
            .filter(orm::meals::Column::PlanId.eq("w1"))
            .build(DbBackend::Sqlite),
    )
}

fn orm_membership() -> (String, usize) {
    orm_size(
        orm::users::Entity::find()
            .select_only()
            .column(orm::users::Column::Email)
            .filter(orm::users::Column::Email.is_in(["a", "b", "c"]))
            .build(DbBackend::Sqlite),
    )
}

fn orm_insert() -> (String, usize) {
    orm_size(
        orm::users::Entity::insert(orm::users::ActiveModel {
            email: Set("a@b.co".to_owned()),
            age: Set(18),
            ..Default::default()
        })
        .build(DbBackend::Sqlite),
    )
}

fn measure(framework: &str, name: &str, mut workload: impl FnMut() -> (String, usize)) {
    for _ in 0..WARMUP {
        let (sql, count) = workload();
        black_box(sql.len() + count);
    }
    let mut timings = [0u64; SAMPLES];
    for sample in &mut timings {
        let start = Instant::now();
        let mut sink = 0usize;
        for _ in 0..ITERS {
            let (sql, count) = workload();
            sink = black_box(sink + black_box(sql).len() + count);
        }
        if sink == 0 {
            panic!("empty statement");
        }
        *sample = start.elapsed().as_nanos() as u64 / ITERS as u64;
    }
    timings.sort_unstable();
    let ns = timings[SAMPLES / 2];
    let ops = if ns == 0 { 0 } else { 1_000_000_000 / ns };
    println!("{framework},{name},{ns},{ops}");
}

fn main() {
    let (sql, _) = diesel_filter();
    check(&sql, "diesel filter", &["select", "users", "email", "age"], 2);
    let (sql, _) = diesel_join();
    check(
        &sql,
        "diesel join",
        &["join", "meal_slots", "week_plans", "plan_id"],
        1,
    );
    let (sql, _) = diesel_membership();
    check(&sql, "diesel membership", &["select", "users", "email"], 3);
    let (sql, _) = diesel_insert();
    check(&sql, "diesel insert", &["insert", "users", "email", "age"], 2);

    let (sql, _) = sea_filter();
    check(&sql, "sea-query filter", &["select", "users", "email", "age"], 2);
    let (sql, _) = sea_join();
    check(
        &sql,
        "sea-query join",
        &["join", "meal_slots", "week_plans", "plan_id"],
        1,
    );
    let (sql, _) = sea_membership();
    check(&sql, "sea-query membership", &["select", "users", "email"], 3);
    let (sql, _) = sea_insert();
    check(&sql, "sea-query insert", &["insert", "users", "email", "age"], 2);

    let (sql, _) = orm_filter();
    check(&sql, "sea-orm filter", &["select", "users", "email", "age"], 2);
    let (sql, _) = orm_join();
    check(
        &sql,
        "sea-orm join",
        &["join", "meal_slots", "week_plans", "plan_id"],
        1,
    );
    let (sql, _) = orm_membership();
    check(&sql, "sea-orm membership", &["select", "users", "email"], 3);
    let (sql, _) = orm_insert();
    check(&sql, "sea-orm insert", &["insert", "users", "email", "age"], 2);

    measure("diesel", "filter", diesel_filter);
    measure("sea-query", "filter", sea_filter);
    measure("sea-orm", "filter", orm_filter);
    measure("diesel", "join", diesel_join);
    measure("sea-query", "join", sea_join);
    measure("sea-orm", "join", orm_join);
    measure("diesel", "membership", diesel_membership);
    measure("sea-query", "membership", sea_membership);
    measure("sea-orm", "membership", orm_membership);
    measure("diesel", "insert", diesel_insert);
    measure("sea-query", "insert", sea_insert);
    measure("sea-orm", "insert", orm_insert);
}
