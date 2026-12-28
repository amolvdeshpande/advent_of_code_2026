drop table if exists t1, t2, t, cells, robots, cellmoves, pairdist;

-- line keeps the file order; blank lines separate the regions
create table t1 (line serial, s varchar);
create table t2 (line serial, s varchar);

\copy t1(s) from 'input_small.txt' with (format csv);
\copy t2(s) from 'input_large.txt' with (format csv);

-- switch between t1 (examples) and t2 (real input)
-- g = which region (count of blank lines seen so far)
create table t as
with temp1 as (
        select line, s, count(*) filter (where s is null) over (order by line) as g
        from t2
)
select g, line as n, s
from temp1
where s is not null;

-- one row per open tile; id = 1000 * row + column is unique within a region
create table cells as
select g, n * 1000 + c as id, ch
from t, regexp_split_to_table(s, '') with ordinality as x(ch, c)
where ch <> '#';
create index on cells (g, id);

------- Part 1
\echo '===== Part 1 ====='
-- The robots never meet, so each one simply walks its own shortest path to a shelter.
-- Breadth-first search from every robot, one layer (all tiles at distance d) per row.
-- A grid is bipartite: a tile's neighbours are one step closer or one step further,
-- so the next layer is the neighbours of this layer minus the previous layer.
with recursive bfs(g, robot, d, cur, prev) as (
        select g, id, 0, array[id], array[]::bigint[]
        from cells where ch = '@'
        union all
        select g, robot, d + 1,
               array(select nb.id
                     from unnest(cur) as u(id)
                     join cells nb on nb.g = bfs.g
                                  and nb.id in (u.id - 1000, u.id + 1000, u.id - 1, u.id + 1)
                     except
                     select unnest(prev)),
               cur
        from bfs
        -- stop once this robot's layer contains a shelter
        where cardinality(cur) > 0
          and not exists (select 1 from unnest(cur) as u(id)
                          join cells s on s.g = bfs.g and s.id = u.id and s.ch = 'S')
),
nearest as (
        select g, robot, max(d) as d
        from bfs
        group by g, robot
),
per_region as (
        select g, sum(d) as moves
        from nearest
        group by g
)
-- there is no product aggregate, but a product is exp of a sum of logs; numeric's
-- exp and ln are precise enough that rounding gives the exact integer
select round(exp(sum(ln(moves)))) as answer
from per_region;

------- Part 2
\echo '===== Part 2 ====='
-- Every instruction now goes to all robots in a region at once, so the search is over
-- the robots' joint positions. That space is huge (up to 17^12 states), so the search
-- is pruned with a lower bound on the moves still needed: for every pair of robots,
-- the exact number of moves that pair alone needs (precomputed below), and take the max.

-- each robot, numbered i within its region, with its start and its own shelter
create table robots as
with recursive area(g, start, id) as (
        select g, id, id from cells where ch = '@'
        union
        select a.g, a.start, nb.id
        from area a join cells nb on nb.g = a.g and nb.id in (a.id - 1000, a.id + 1000, a.id - 1, a.id + 1)
)
select a.g, row_number() over (partition by a.g order by a.start)::int as i, a.start, a.id as shelter
from area a join cells c on c.g = a.g and c.id = a.id
where c.ch = 'S';

-- what each instruction does to a robot on each tile: move, or stay if blocked
create table cellmoves as
select c.id, dirs.dir, coalesce(nb.id, c.id) as nid
from cells c
cross join (values (0, -1000), (1, 1000), (2, -1), (3, 1)) as dirs(dir, delta)
left join cells nb on nb.g = c.g and nb.id = c.id + dirs.delta;
create index on cellmoves (id, dir);
create index on cellmoves (nid, dir);

-- For every pair of robots (i, j): breadth-first search backwards from both robots in
-- their shelters, giving the fewest moves from every pair of positions (a, b). A pair
-- state is encoded as one number a * 1000000 + b. A previous state is one that some
-- instruction moves to this one, for both robots at once. Unlike Day 6 the layers are
-- not neighbours only of the layers next to them, so all states seen so far are kept.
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
create index on pairdist (g, i, j, a, b);

-- Budgeted search: for a budget B, search forward but drop any state where
-- moves made + lower bound > B. Start B at the starting position's bound and raise it
-- by one until the goal is reached. The state is the array of robot positions.
with recursive regions as (
        select g, array_agg(start order by i) as start, array_agg(shelter order by i) as goal
        from robots
        group by g
),
budgets(g, start, goal, b, best) as (
        select r.g, r.start, r.goal,
               (select max(pd.d) from robots r1 join robots r2 on r2.g = r1.g and r2.i > r1.i
                join pairdist pd on pd.g = r1.g and pd.i = r1.i and pd.j = r2.i
                                and pd.a = r.start[r1.i] and pd.b = r.start[r2.i]
                where r1.g = r.g),
               null::int
        from regions r
        union all
        select bu.g, bu.start, bu.goal, bu.b + 1, res.best
        from budgets bu
        cross join lateral (
                with recursive search(pos, d) as (
                        select bu.start, 0
                        union
                        select nxt.pos, s.d + 1
                        from search s
                        cross join (values (0), (1), (2), (3)) as dirs(dir)
                        cross join lateral (
                                select array_agg(m.nid order by u.i) as pos
                                from unnest(s.pos) with ordinality as u(id, i)
                                join cellmoves m on m.id = u.id and m.dir = dirs.dir
                        ) as nxt
                        -- lower bound: the largest pair distance; null if some pair
                        -- can't reach its shelters from here at all
                        cross join lateral (
                                select case when count(pd.d) = count(*) then max(pd.d) end as h
                                from robots r1 join robots r2 on r2.g = r1.g and r2.i > r1.i
                                left join pairdist pd on pd.g = r1.g and pd.i = r1.i and pd.j = r2.i
                                                     and pd.a = nxt.pos[r1.i] and pd.b = nxt.pos[r2.i]
                                where r1.g = bu.g
                        ) as lb
                        where s.pos <> bu.goal and s.d + 1 + lb.h <= bu.b
                )
                select min(d) as best from search where pos = bu.goal
        ) as res
        where bu.best is null
)
select string_agg(best::text, ' * ' order by g) as per_region,
       round(exp(sum(ln(best)))) as answer
from budgets
where best is not null;
