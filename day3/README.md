# Day 3: Foggy Forest

**Problem.** The input is a grid of trees (`#`) and empty ground (`.`). Part 1 counts
the squares whose sides run along the grid and whose four corners are all trees.
Part 2 counts such squares at any rotation.

## Setup: several maps in one file

The examples are several small maps separated by blank lines, so the tables get a
`serial` column, `line`, that records file order. Each line then gets a map number:

```sql
select line, s, count(*) filter (where s is null) over (order by line) as g
from t2
```

`count(*) filter (where s is null) over (order by line)` is a running count of the blank
lines seen so far (blank lines load as `NULL`), so every line of the same map gets the
same `g`. A `row_number()` within each map gives the row number `i`. The real input is
a single map, `g = 0`.

## Grid to points

```sql
select g, i, j
from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, j) on true
where c = '#'
```

This splits each row into characters, numbered by column `j`, and keeps the trees.
`LATERAL` lets the function in `FROM` read the current row of `t` (see
[Day 2](../day2/README.md)). Everything below is a self-join on this list of tree
coordinates; call it `temp1`.

## Part 1: grid-aligned squares

A square is two trees in the same row, `(i, j)` and `(i, j+d)`, plus the two trees `d`
rows below them:

```sql
select a.g, count(*) as squares
from temp1 a
join temp1 b on b.g = a.g and b.i = a.i and b.j > a.j
join temp1 c on c.g = a.g and c.i = a.i + (b.j - a.j) and c.j = a.j
join temp1 d on d.g = a.g and d.i = c.i and d.j = b.j
group by a.g;
```

Each square is counted once, by its top edge.

## Part 2: rotated squares

A square is fixed by one corner `a` and one side vector `v = (di, dj)`. Turning `v` by
90° gives `(-dj, di)`, and the other corners are `a + v`, `a + v + turned v`, and
`a + turned v`. Of a square's four sides, taken in order around it, exactly one has
`dj > 0` and `di >= 0`. Accepting only that side counts each square once:

```sql
select a.g, count(*) as squares
from temp1 a
join temp1 b on b.g = a.g and b.i >= a.i and b.j > a.j
join temp1 c on c.g = a.g and c.i = b.i - (b.j - a.j) and c.j = b.j + (b.i - a.i)
join temp1 d on d.g = a.g and d.i = a.i - (b.j - a.j) and d.j = a.j + (b.i - a.i)
group by a.g;
```

Part 1 is the special case `di = 0`.

This is fast on the real input, which is sparse (about 7% trees), but the first join
looks at every pair of trees. With T trees that is about T²/2 pairs, so on a dense map
it is very slow.

## Part 2, alternative: rows as bitsets

Instead of pairing individual trees, fix the side vector `(di, dj)` and a starting row
`i`, and handle all columns at once. Each row becomes a bit string (`varbit`), with bit
`k` set when column `k` has a tree. The four corners lie in rows `i`, `i+di`,
`i+di-dj` and `i-dj`, at column offsets `0`, `dj`, `dj+di` and `di`. Shifting a row left
by `k` (`<<`) lines column `j+k` up with column `j`. So ANDing the four shifted rows
leaves a 1 at exactly those columns `j` where a square starts, and `bit_count` counts
them:

```sql
with grids as (
        select g, count(*)::int as h, max(length(s)) as w,
               array_agg(replace(replace(s, '#', '1'), '.', '0')::varbit order by i) as r
        from t
        group by g
)
select g, sum(bit_count(r[i] & (r[i + di] << dj) & (r[i + di - dj] << (dj + di)) & (r[i - dj] << di))) as squares
from grids,
     generate_series(0, least(h, w) - 2) as di,
     generate_series(1, least(h, w) - 1 - di) as dj,
     generate_series(dj + 1, h - di) as i
group by g;
```

- `replace(...)::varbit` turns `.#.#` into the bit string `0101`.
- Each map's rows are kept in one array `r` (`array_agg(... order by i)`), so a corner
  row is just `r[i + di]`, an array lookup instead of another join.
- The three `generate_series` calls list every vector `(di, dj)` and every starting row
  `i` for which the square fits on the map. A function call in `FROM` can refer to
  earlier items in the same `FROM` (an implicit `LATERAL`), which is how `dj`'s range
  depends on `di`, and `i`'s on both.
- `bit_count` requires PostgreSQL 14 or later.

The work is now about n³ operations on whole rows for an n×n map, and it doesn't depend
on how many trees there are. Times on 141×141 maps (PostgreSQL 16):

| Trees | Tree pairs | Row bitsets |
|---|---|---|
| 7% | 0.57 s | 0.86 s |
| 25% | 10.7 s | 0.89 s |
| 50% | 1 min 47 s | 1.01 s |
| 100% | 10 min 46 s | 0.78 s |

The first version of this query joined the rows table four times instead of using an
array. Postgres planned those joins as nested loops that threw away hundreds of
millions of rows, and the query took 5 to 12 seconds. Switching to array lookups left
the planner nothing to get wrong.
