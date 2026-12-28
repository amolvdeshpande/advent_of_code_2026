# Day 10: Icy Expanse

**Problem.** Each region is a map with robots (`@`), shelters (`S`), paths (`.`) and
crystals (`#`). An instruction moves a robot one step, unless a crystal is in the way.
Part 1 asks for the fewest instructions that put every robot on its own shelter, when
each instruction goes to one robot. Part 2 asks the same when every instruction goes to
all robots in the region at once. Both answers multiply the regions' minimums together.

In this input, walls separate every robot into its own area, with exactly one shelter
and no loops, so robots never meet.

## Setup

```sql
create table cells as
select g, n * 1000 + c as id, ch
from t, regexp_split_to_table(s, '') with ordinality as x(ch, c)
where ch <> '#';
```

Each open tile gets an `id` of `1000 × line + column`, so its neighbours are `id ± 1`
and `id ± 1000`.

## Part 1

The robots never meet, so each one walks its own shortest path. A breadth-first search
from each robot keeps one layer (all tiles at distance `d`) per row and stops at the
first layer with a shelter. As in [Day 6](../day6/README.md), a grid tile's neighbours
are one step closer or one step further, so the next layer is the neighbours of this
layer minus the previous one:

```sql
array(select nb.id
      from unnest(cur) as u(id)
      join cells nb on nb.g = bfs.g
                   and nb.id in (u.id - 1000, u.id + 1000, u.id - 1, u.id + 1)
      except
      select unnest(prev))
```

PostgreSQL has no product aggregate, so the regions' totals are multiplied as
`round(exp(sum(ln(moves))))`. This is exact with `numeric`.

## Part 2

Now the state is every robot's position at once, and an instruction moves all of them.
A plain search over these states is hopeless: one region has 12 robots in 17-tile mazes,
so up to 17¹² states. The search needs a **lower bound** on the moves still needed, so
it can skip states that can't lead to a short enough answer.

**Lower bound from pairs.** For every pair of robots, a backward search from "both in
their shelters" gives the exact number of moves that pair needs from every pair of
positions. Any two robots need at least that many, so the largest pair value is a lower
bound for the whole group.

```sql
create table pairdist as
with recursive pbfs(g, i, j, d, cur, seen) as (
        select r1.g, r1.i, r2.i, 0,
               array[r1.shelter * 1000000 + r2.shelter],
               array[r1.shelter * 1000000 + r2.shelter]
        from robots r1 join robots r2 on r2.g = r1.g and r2.i > r1.i
        union all
        select pbfs.g, pbfs.i, pbfs.j, pbfs.d + 1, nxt.cur, pbfs.seen || nxt.cur
        from pbfs
        cross join lateral (
                select array(select pa.id * 1000000 + pb.id
                             from unnest(pbfs.cur) as u(k)
                             join cellmoves pa on pa.nid = u.k / 1000000
                             join cellmoves pb on pb.nid = u.k % 1000000 and pb.dir = pa.dir
                             except
                             select unnest(pbfs.seen)) as cur
        ) as nxt
        where cardinality(pbfs.cur) > 0
)
select g, i, j, (k / 1000000)::int as a, (k % 1000000)::int as b, d
from pbfs, unnest(cur) as u(k);
```

- `cellmoves(id, dir, nid)` says where each instruction takes a robot on each tile.
  Going backwards means looking for tiles whose move ends at the current one
  (`pa.nid = ...`), using the same instruction for both robots.
- A pair of positions is packed into one number, `a × 1000000 + b`.
- Unlike in Part 1, a state's previous states can be in any earlier layer, because a
  robot stuck at a wall stays put while the other moves. So the search keeps every state
  seen so far in `seen`.

**Search with a budget.** For a budget `B`, search forward from the start, but drop any
state where moves made + lower bound > `B`. If the goal isn't reached, raise `B` by one
and try again, starting from the bound at the start. Each budget's search is a recursive
CTE nested inside a recursive CTE over budgets:

```sql
budgets(g, start, goal, b, best) as (
        select ..., <lower bound at start>, null::int from regions r
        union all
        select bu.g, bu.start, bu.goal, bu.b + 1, res.best
        from budgets bu
        cross join lateral (
                with recursive search(pos, d) as (
                        select bu.start, 0
                        union
                        select <pos after instruction dir>, s.d + 1
                        from search s cross join (values (0), (1), (2), (3)) as dirs(dir)
                        ...
                        where s.pos <> bu.goal and s.d + 1 + <lower bound> <= bu.b
                )
                select min(d) as best from search where pos = bu.goal
        ) as res
        where bu.best is null
)
```

- `pos` is an array of robot positions. The new one is built with
  `unnest(...) with ordinality` and `array_agg(... order by i)`.
- The search needs no list of visited states. `union` drops repeated `(pos, d)` rows,
  and the budget caps `d`, so the recursion always ends.
- The lower bound looks up every pair in `pairdist`. If a pair has no entry, it can't
  reach its shelters from there, the bound is `null`, and the state is dropped.

The pruning works very well: no region needs more than about 2,300 states over
at most 7 budgets, and the whole search takes 3 seconds. The cost is building `pairdist`. One
region has only 2 robots in 1,151-tile mazes, so its single pair is the full 1.3-million
state search, which takes most of the run's 2 minutes.
