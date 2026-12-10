drop table if exists t1, t2, t, edges, dist, grid;

-- lines contain commas, so load as plain text (one column per line) rather than CSV
create table t1 (s varchar);
create table t2 (s varchar);

\copy t1(s) from 'input_small.txt' with (format text);
\copy t2(s) from 'input_large.txt' with (format text);

-- switch between t1 (example) and t2 (real input)
create table t as select * from t2;

-- every wire, in both directions
create table edges as
with listed as (
        select split_part(s, '-', 1)::bigint as a, x.b::bigint as b
        from t join lateral regexp_split_to_table(split_part(s, '-', 2), ',') as x(b) on true
)
select a, b from listed
union
select b, a from listed;
create index on edges (a);
analyze edges;

-- Breadth-first search from each corner (the lights with only two wires). A grid has no
-- wires between lights at the same distance, so the next layer is the neighbors of the
-- current layer minus the previous layer. Each row of the recursion holds a whole layer.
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

-- Coordinates. Put corner c1 at (0, 0); a corner c2 at distance n - 1 from it is then at
-- (0, n - 1). A light at (r, c) is r + c steps from c1 and r + (n - 1 - c) from c2.
create table grid as
with c1 as (
        select min(src) as c1 from dist
),
n as (
        select max(d) / 2 + 1 as n from dist, c1 where src = c1
),
c2 as (
        select min(id) as c2
        from dist, c1, n
        where src = c1 and d = n - 1 and id in (select src from dist)
),
d12 as (
        select a.id, a.d as d1, b.d as d2
        from dist a, dist b, c1, c2
        where a.src = c1 and b.src = c2 and b.id = a.id
)
select id, (d1 + d2 - (n - 1)) / 2 as r, (d1 - d2 + (n - 1)) / 2 as c, n
from d12, n;

------- Part 1
\echo '===== Part 1 ====='
select id from grid where r = (n - 1) / 2 and c = (n - 1) / 2;

------- Part 2
\echo '===== Part 2 ====='
-- The correct placement is one of the 8 orientations of the grid (swap rows and
-- columns or not, then negate either axis or not), shifted so that light 1 lands on
-- its target. Keep the orientation that also puts lights 2 and 3 on theirs.
-- example: targets (1, 11, 20), (2, 10, 22), (3, 12, 20), and ask for light 7
with targets(id, x, y) as (
        values (1, 47, 30), (2, 29, 59), (3, 56, 35)
),
ask(id) as (
        values (2026)
),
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
),
fits as (
        select s.*
        from shifts s
        where not exists (
                select 1
                from targets tg join placed p on p.id = tg.id
                where (p.sx, p.sy, p.swap) = (s.sx, s.sy, s.swap)
                  and (p.u + s.dx <> tg.x or p.v + s.dy <> tg.y))
)
select p.id, (p.u + f.dx) || ',' || (p.v + f.dy) as coordinates
from fits f
join placed p on (p.sx, p.sy, p.swap) = (f.sx, f.sy, f.swap)
where p.id in (select id from ask);
