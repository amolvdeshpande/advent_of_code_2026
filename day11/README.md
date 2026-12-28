# Day 11: Sprawling Warehouse

**Problem.** The input is a program for a machine with one number, `acc`. Each line
either adds a constant (`acc = acc + X`) or flips around one (`acc = X - acc`), and may
run only when `acc < Y` or `acc > Y`. Part 1 runs the program once, starting from 2026.
Part 2 asks how many starting values (any integer, even negative) end at 2026.

## Setup

Each line is parsed with one regular expression. `regexp_match` returns the captured
groups as an array, and a group that didn't match is `null`:

```sql
create table t as
with lines as (
        select s, row_number() over () as n
        from t2
)
select n,
       m[1] is not null as is_add,
       coalesce(m[1], m[2])::bigint as x,
       m[3] as cmp,
       m[4]::bigint as y
from lines,
     regexp_match(s, '^acc = (?:acc \+ (-?\d+)|(-?\d+) - acc)(?: if acc ([<>]) (-?\d+))?$') as m;
```

## Part 1

A recursive query runs one instruction per round. Each round joins the current
`(n, acc)` row with instruction `n + 1`, so the query stops after the last line:

```sql
with recursive run(n, acc) as (
        select 0::bigint, 2026::bigint
        union all
        select t.n,
               case when t.cmp = '<' and not run.acc < t.y then run.acc
                    when t.cmp = '>' and not run.acc > t.y then run.acc
                    when t.is_add then run.acc + t.x
                    else t.x - run.acc
               end
        from run join t on t.n = run.n + 1
)
select acc as answer from run order by n desc limit 1;
```

## Part 2

There are infinitely many starting values, and the answer is in the hundreds of
trillions, so they can't be tried one at a time. But each instruction moves a
whole range of values the same way: adding shifts a range, and `X - acc` flips it. So
the state is a set of **ranges** `[lo, hi]` of `acc` values, each with a count `m`: how
many starting values lead to each value in that range. The start is one range
covering all integers (±10¹⁸ stands in for infinity) with `m = 1`.

Each instruction splits a range where its condition changes, and moves the part it
applies to. The moved parts can land on top of other ranges, and then their counts
add up. Without merging those overlaps, the number of ranges grows without limit.
With merging, there are never more than 112.

**Merging inside the recursion.** PostgreSQL doesn't allow `group by` or aggregates
in the recursive part of a query, but it does allow **window functions**, which compute
a value for each row from the rows around it, without collapsing them. The merge uses
them like this:

1. Each moved range becomes two events: `+m` where it starts and `-m` just past its
   end (`cross join lateral (values (a, m), (b + 1, -m))`).
2. `sum(delta) over (order by k)` is the running total at each event. That total is the
   count from that point until the next event. Events at the same `k` are summed
   together, because with `order by` the window includes rows that tie.
3. `min(k) over (order by k range between 1 following and unbounded following)` finds
   the next event at a larger `k`, where the current range ends.
4. `distinct` keeps one row per `k`, and `where cnt <> 0` drops the gaps.

```sql
with recursive run(n, lo, hi, m) as (
        select 0::bigint, -1000000000000000000::bigint, 1000000000000000000::bigint, 1::bigint
        union all
        select n, k, nextk - 1, cnt
        from (
                select distinct n, k,
                       sum(delta) over (order by k)::bigint as cnt,
                       min(k) over (order by k range between 1 following and unbounded following) as nextk
                from (<ranges after applying instruction n + 1>) as pieces
                cross join lateral (values (a, m), (b + 1, -m)) as ev(k, delta)
        ) as merged
        where cnt <> 0 and nextk is not null
)
select sum(m) as answer
from run
where n = (select max(n) from t) and 2026 between lo and hi;
```

Applying an instruction (`pieces` above) uses a `values` list inside `LATERAL` to turn
each range into its two parts, one where the condition holds and one where it doesn't,
dropping any part that is empty. `LATERAL` lets the `values` list refer to columns of
the current row. Then it moves the part the instruction applies to. Flipping
reverses the ends: `[a, b]` becomes `[X - b, X - a]`.

PostgreSQL also doesn't allow the recursive table inside a subquery. That ban covers
subqueries in `WHERE` or `SELECT`, though, not a subquery in `FROM` like `pieces`. The
whole thing runs in 0.2 seconds.
