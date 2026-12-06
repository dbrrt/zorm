// GORM and Squirrel statement construction. Same samples as the other benches.
// GORM's SQLite dialector opens one in-memory database during setup. The timed
// loop uses DryRun, so those statements are not executed. Squirrel never opens one.
package main

import (
	"fmt"
	"sort"
	"strings"
	"time"

	sq "github.com/Masterminds/squirrel"
	"github.com/glebarez/sqlite"
	"gorm.io/gorm"
)

const (
	iters   = 5000
	warmup  = 1000
	samples = 5
)

type User struct {
	ID    uint
	Email string
	Age   int
}

func (User) TableName() string { return "users" }

func rejectLiteral(sql string) {
	if strings.Contains(sql, "a@b.co") || strings.Contains(sql, "w1") {
		panic("caller value interpolated into SQL: " + sql)
	}
}

func measure(framework, name string, fn func() int) {
	for i := 0; i < warmup; i++ {
		fn()
	}
	timings := make([]int64, samples)
	for s := 0; s < samples; s++ {
		start := time.Now()
		sink := 0
		for i := 0; i < iters; i++ {
			sink += fn()
		}
		elapsed := time.Since(start).Nanoseconds()
		if sink == 0 {
			panic("empty statement")
		}
		timings[s] = elapsed / int64(iters)
	}
	sort.Slice(timings, func(i, j int) bool { return timings[i] < timings[j] })
	ns := timings[samples/2]
	ops := int64(0)
	if ns != 0 {
		ops = 1_000_000_000 / ns
	}
	fmt.Printf("%s,%s,%d,%d\n", framework, name, ns, ops)
}

func gormSQL(db *gorm.DB) int {
	return len(db.Statement.SQL.String()) + len(db.Statement.Vars)
}

func main() {
	db, err := gorm.Open(sqlite.Open(":memory:"), &gorm.Config{})
	if err != nil {
		panic(err)
	}

	dry := func() *gorm.DB { return db.Session(&gorm.Session{DryRun: true}) }

	gormWork := map[string]func() int{
		"filter": func() int {
			return gormSQL(dry().Model(&User{}).Select("id", "email").Where("email = ? AND age >= ?", "a@b.co", 18).Find(&[]User{}))
		},
		"join": func() int {
			return gormSQL(dry().Table("meal_slots").Select("meal_slots.day_index", "week_plans.id").Joins("INNER JOIN week_plans ON week_plans.id = meal_slots.plan_id").Where("meal_slots.plan_id = ?", "w1").Find(&[]User{}))
		},
		"membership": func() int {
			return gormSQL(dry().Model(&User{}).Select("email").Where("email IN ?", []string{"a", "b", "c"}).Find(&[]User{}))
		},
		"insert": func() int {
			return gormSQL(dry().Table("users").Create(map[string]any{"email": "a@b.co", "age": 18}))
		},
	}

	squirrel := sq.StatementBuilder.PlaceholderFormat(sq.Question)
	size := func(b sq.Sqlizer) int {
		sql, args, err := b.ToSql()
		if err != nil {
			panic(err)
		}
		return len(sql) + len(args)
	}
	squirrelWork := map[string]func() int{
		"filter": func() int {
			return size(squirrel.Select("id", "email").From("users").Where(sq.Eq{"email": "a@b.co"}).Where(sq.GtOrEq{"age": 18}))
		},
		"join": func() int {
			return size(squirrel.Select("meal_slots.day_index", "week_plans.id").From("meal_slots").Join("week_plans ON week_plans.id = meal_slots.plan_id").Where(sq.Eq{"meal_slots.plan_id": "w1"}))
		},
		"membership": func() int {
			return size(squirrel.Select("email").From("users").Where(sq.Eq{"email": []string{"a", "b", "c"}}))
		},
		"insert": func() int {
			return size(squirrel.Insert("users").Columns("email", "age").Values("a@b.co", 18))
		},
	}

	rejectLiteral(dry().Model(&User{}).Where("email = ?", "a@b.co").Find(&[]User{}).Statement.SQL.String())
	rejectLiteral(dry().Table("meal_slots").Where("plan_id = ?", "w1").Find(&[]User{}).Statement.SQL.String())
	rejectLiteral(dry().Table("users").Create(map[string]any{"email": "a@b.co"}).Statement.SQL.String())
	sql, _, err := squirrel.Select("id").From("users").Where(sq.Eq{"email": "a@b.co"}).ToSql()
	if err != nil {
		panic(err)
	}
	rejectLiteral(sql)
	sql, _, err = squirrel.Select("day_index").From("meal_slots").Where(sq.Eq{"plan_id": "w1"}).ToSql()
	if err != nil {
		panic(err)
	}
	rejectLiteral(sql)
	sql, _, err = squirrel.Insert("users").Columns("email").Values("a@b.co").ToSql()
	if err != nil {
		panic(err)
	}
	rejectLiteral(sql)

	order := []string{"filter", "join", "membership", "insert"}
	for _, name := range order {
		measure("gorm", name, gormWork[name])
		measure("squirrel", name, squirrelWork[name])
	}
}
