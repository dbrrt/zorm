// sqlite_orm statement construction. Same samples as the other benches.
// make_storage opens one in-memory database. dump(..., true) renders
// placeholders and does not prepare or execute.

#include <sqlite_orm/sqlite_orm.h>

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <tuple>
#include <vector>

using namespace sqlite_orm;

namespace {

constexpr int kIters = 5000;
constexpr int kWarmup = 1000;
constexpr int kSamples = 5;

struct User {
    int id;
    std::string email;
    int age;
};

struct MealSlot {
    int day_index;
    std::string plan_id;
};

struct WeekPlan {
    std::string id;
};

void fail(const std::string& message) {
    std::fprintf(stderr, "%s\n", message.c_str());
    std::exit(1);
}

void keep(const std::string& sql) {
    asm volatile("" : : "r"(sql.data()), "r"(sql.size()) : "memory");
}

std::size_t statement_size(std::string sql) {
    keep(sql);
    std::size_t params = 0;
    for (char ch : sql) {
        if (ch == '?') {
            params += 1;
        }
    }
    return sql.size() + params;
}

void check(const std::string& sql, const char* what, const std::vector<const char*>& needles, int placeholders) {
    if (sql.find("a@b.co") != std::string::npos || sql.find("w1") != std::string::npos) {
        fail(std::string(what) + ": caller value interpolated into SQL: " + sql);
    }
    int found = 0;
    for (char ch : sql) {
        if (ch == '?') {
            found += 1;
        }
    }
    if (found != placeholders) {
        fail(std::string(what) + ": expected " + std::to_string(placeholders) + " placeholders, found " +
             std::to_string(found) + ": " + sql);
    }
    std::string lower = sql;
    for (char& ch : lower) {
        if (ch >= 'A' && ch <= 'Z') {
            ch = static_cast<char>(ch - 'A' + 'a');
        }
    }
    for (const char* needle : needles) {
        if (lower.find(needle) == std::string::npos) {
            fail(std::string(what) + ": missing " + needle + ": " + sql);
        }
    }
}

template <typename Storage>
std::string filter_sql(Storage& storage) {
    return storage.dump(
        select(columns(&User::id, &User::email),
               where((c(&User::email) == "a@b.co") && (c(&User::age) >= 18))),
        true);
}

template <typename Storage>
std::string join_sql(Storage& storage) {
    return storage.dump(
        select(columns(&MealSlot::day_index, &WeekPlan::id),
               inner_join<WeekPlan>(on(c(&WeekPlan::id) == &MealSlot::plan_id)),
               where(c(&MealSlot::plan_id) == "w1")),
        true);
}

template <typename Storage>
std::string membership_sql(Storage& storage) {
    return storage.dump(
        select(columns(&User::email), where(in(&User::email, std::vector<std::string>{"a", "b", "c"}))),
        true);
}

template <typename Storage>
std::string insert_sql(Storage& storage) {
    return storage.dump(
        insert(into<User>(), columns(&User::email, &User::age), values(std::make_tuple("a@b.co", 18))),
        true);
}

template <typename Fn>
void measure(const char* framework, const char* name, Fn workload) {
    for (int i = 0; i < kWarmup; ++i) {
        keep(workload());
    }
    std::int64_t timings[kSamples];
    for (int sample = 0; sample < kSamples; ++sample) {
        const auto start = std::chrono::steady_clock::now();
        std::size_t sink = 0;
        for (int i = 0; i < kIters; ++i) {
            std::string sql = workload();
            keep(sql);
            sink += statement_size(std::move(sql));
        }
        if (sink == 0) {
            fail("empty statement");
        }
        const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(
                                 std::chrono::steady_clock::now() - start)
                                 .count();
        timings[sample] = elapsed / kIters;
    }
    for (int i = 0; i < kSamples; ++i) {
        for (int j = i + 1; j < kSamples; ++j) {
            if (timings[j] < timings[i]) {
                const std::int64_t tmp = timings[i];
                timings[i] = timings[j];
                timings[j] = tmp;
            }
        }
    }
    const std::int64_t ns = timings[kSamples / 2];
    const std::int64_t ops = ns == 0 ? 0 : 1000000000LL / ns;
    std::printf("%s,%s,%lld,%lld\n", framework, name, static_cast<long long>(ns), static_cast<long long>(ops));
}

}  // namespace

int main() {
    auto storage = make_storage(
        ":memory:",
        make_table("users",
                   make_column("id", &User::id, primary_key().autoincrement()),
                   make_column("email", &User::email),
                   make_column("age", &User::age)),
        make_table("meal_slots",
                   make_column("day_index", &MealSlot::day_index),
                   make_column("plan_id", &MealSlot::plan_id)),
        make_table("week_plans", make_column("id", &WeekPlan::id, primary_key())));

    check(filter_sql(storage), "sqlite_orm filter", {"select", "users", "email", "age"}, 2);
    check(join_sql(storage), "sqlite_orm join", {"join", "meal_slots", "week_plans", "plan_id"}, 1);
    check(membership_sql(storage), "sqlite_orm membership", {"select", "users", "email"}, 3);
    check(insert_sql(storage), "sqlite_orm insert", {"insert", "users", "email", "age"}, 2);

    measure("sqlite_orm", "filter", [&] { return filter_sql(storage); });
    measure("sqlite_orm", "join", [&] { return join_sql(storage); });
    measure("sqlite_orm", "membership", [&] { return membership_sql(storage); });
    measure("sqlite_orm", "insert", [&] { return insert_sql(storage); });
    return 0;
}
