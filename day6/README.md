# Day 6: Obscured Airfield

**Problem.** A square grid of lights is wired to its up, down, left and right
neighbors, but the input only lists the wires, as lines like `5-7,6,2` (light 5 is
wired to 7, 6 and 2). Part 1 asks for the light in the middle of the grid. Part 2 fixes
where lights 1, 2 and 3 must go, which allows rotating and flipping the grid, and asks
where light 2026 ends up.

The lines contain commas, so they are loaded as plain text (`format text`), not CSV.

## Wires

```sql
create table edges as
with listed as (
        select split_part(s, '-', 1)::bigint as a, x.b::bigint as b
        from t join lateral regexp_split_to_table(split_part(s, '-', 2), ',') as x(b) on true
)
select a, b from listed
union
select b, a from listed;
create index on edges (a);
```

Every wire is stored in both directions, so "the neighbors of `a`" is simply
`where a = ...`. See [Day 2](../day2/README.md) for `LATERAL`.

## Distances from the corners

The corners are the lights with only two wires. A breadth-first search from each
corner gives every light's distance from it:

```sql
create table dist as
with recursive bfs(src, d, cur, prev) as (
        select a, 0, array[a], array[]::bigint[]
        from edges group by a having count(*) = 2
        union all
        select src, d + 1,
               array(select e.b from unnest(cur) as u(a) join edges e on e.a = u.a
                     except
                     select unnest(prev)),
               cur
        from bfs
        where cardinality(cur) > 0
)
select src, d, unnest(cur) as id from bfs;
```

- Each row of the recursion holds a whole layer: all lights at distance `d`, as an
  array `cur`. `unnest` turns an array into rows, and `array(select ...)` turns rows
  back into an array.
- In a grid, a light's neighbors are exactly one step closer to the corner or one step
  further away. So the next layer is the neighbors of `cur`, minus the previous layer
  `prev`, and no list of visited lights is needed.
- The last line expands the layers into one row per (corner, distance, light).

## Coordinates and Part 1

Put one corner `c1` at (0, 0), and choose a second corner `c2` that is `n - 1` steps
away, so it is at (0, `n - 1`). A light at row `r`, column `c` is then `d1 = r + c`
steps from `c1` and `d2 = r + (n - 1 - c)` steps from `c2`. Solving for `r` and `c`:

```sql
select id, (d1 + d2 - (n - 1)) / 2 as r, (d1 - d2 + (n - 1)) / 2 as c, n
```

This gives the whole grid as a table `grid(id, r, c, n)`, with `n` the side length (one
more than half the largest distance from `c1`). The middle light is the one at
`r = c = (n - 1) / 2`.

## Part 2

The grid found above may be rotated or mirrored relative to the target. There are 8
possible orientations: swap rows and columns or not, then negate either coordinate or
not. For each orientation, shift the grid so light 1 lands on its target, and keep the
orientation where lights 2 and 3 land on theirs too:

```sql
orientations as (
        select sx, sy, swap
        from (values (1), (-1)) as a(sx), (values (1), (-1)) as b(sy), (values (false), (true)) as c(swap)
),
placed as (
        select o.*, g.id,
               sx * case when swap then c else r end as u,
               sy * case when swap then r else c end as v
        from orientations o, grid g
),
shifts as (
        select p.sx, p.sy, p.swap, tg.x - p.u as dx, tg.y - p.v as dy
        from placed p join targets tg on tg.id = p.id
        where p.id = 1
)
```

- `(values (1), (-1)) as a(sx)` is a small inline table; listing three of them in
  `FROM` gives all 2 × 2 × 2 combinations.
- A `not exists` check then keeps the orientation whose shift also puts lights 2 and 3
  on their targets, and the answer is light 2026's shifted position.
- The three target positions and the light being asked about are typed into the query
  as `values`, because the example uses different ones.
