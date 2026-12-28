-- Day 12: Unfathomable Workshop
drop table if exists t1, t2, t, rooms, recgrid, muncell, doorcell, links, d0, levels;
create table t1 (s text);
create table t2 (s text);
\copy t1 from 'input_small.txt'
\copy t2 from 'input_large.txt'

-- Doors are numbered 0 = N, 1 = E, 2 = S, 3 = W.
-- Every grid (recursive and mundane) is n x n, and every door is in the middle (m) of its side.

-- Each grid line, with its room and its row number within the room (1..2n).
create table t as
with numbered as (
        select s, row_number() over () as ln
        from t2
),
grouped as (
        select s, ln, count(*) filter (where s like 'Room %') over (order by ln) as grp
        from numbered
)
select max(substring(s from '^Room "(.)":$')) over (partition by grp) as room,
       s, ln
from grouped;
delete from t where s = '' or s like 'Room %';

create table rooms as
select room, (dense_rank() over (order by room collate "C") - 1)::int as num,
       (count(*) / 2)::int as n
from t group by room;

-- recursive grids: room r has room s at (i, j)
create table recgrid as
select r.num as r, (x.rn - 1)::int as i, (c.j - 1)::int as j, sub.num as s
from (select room, s, row_number() over (partition by room order by ln) as rn from t) as x
join rooms r on r.room = x.room
cross join lateral regexp_split_to_table(x.s, '') with ordinality as c(ch, j)
join rooms sub on sub.room = c.ch
where x.rn <= r.n;
create index on recgrid (r, i, j);

-- mundane grids: open cells of room r, id = 100 * row + column
create table muncell as
select r.num as r, ((x.rn - r.n - 1) * 100 + c.j - 1)::int as id
from (select room, s, row_number() over (partition by room order by ln) as rn from t) as x
join rooms r on r.room = x.room
cross join lateral regexp_split_to_table(x.s, '') with ordinality as c(ch, j)
where x.rn > r.n and c.ch = '.';

-- where door a is, in grid coordinates (i, j)
create table doorcell as
select a, i, j
from (select max(n) as n from rooms) as g
cross join lateral (values (0, 0, n / 2), (1, n / 2, n - 1), (2, n - 1, n / 2), (3, n / 2, 0)) as v(a, i, j);

-- stepping out of door (i, j, door) leads into the neighbouring room's opposite door
create table links as
select x.i, x.j, x.door, x.ni, x.nj, x.ndoor
from (select max(n) as n from rooms) as g,
     generate_series(0, g.n - 1) as i, generate_series(0, g.n - 1) as j,
     lateral (values (i, j, 0, i - 1, j, 2), (i, j, 1, i, j + 1, 3),
                     (i, j, 2, i + 1, j, 0), (i, j, 3, i, j - 1, 1)) as x(i, j, door, ni, nj, ndoor)
where x.ni between 0 and g.n - 1 and x.nj between 0 and g.n - 1;

-- Level 0: door-to-door distances inside each mundane room, by breadth-first search.
-- On a grid, the neighbours of distance-d cells are at d - 1 or d + 1, so the next
-- layer is the neighbours of this layer minus the previous layer.
create table d0 as
with recursive bfs(r, a, d, cur, prev) as (
        select m.r, dc.a, 0, array[dc.i * 100 + dc.j], array[]::int[]
        from (select distinct r from muncell) as m cross join doorcell dc
        union all
        select bfs.r, bfs.a, bfs.d + 1, nxt.cur, bfs.cur
        from bfs
        cross join lateral (
                select array(select nb.id
                             from unnest(bfs.cur) as u(id)
                             join muncell nb on nb.r = bfs.r
                                            and nb.id in (u.id - 100, u.id + 100, u.id - 1, u.id + 1)
                             except
                             select unnest(bfs.prev)) as cur
        ) as nxt
        where cardinality(bfs.cur) > 0
)
select bfs.r, bfs.a, dc.a as b, min(bfs.d)::bigint as d
from bfs join doorcell dc on dc.i * 100 + dc.j = any(bfs.cur)
group by bfs.r, bfs.a, dc.a;

\echo '===== Part 1 ====='
-- Level k: one row holding the 4 x 4 door-distance table of every room type, packed into
-- one array (null = not connected): dk[16 * room + 4 * from + to + 1].
-- Each round builds level k + 1: every room is an n x n grid of level-k rooms, so a
-- shortest-path search over that grid's doors gives its new 4 x 4 table. The same search
-- also finds the answer for k expansions (room T's grid, from the west side to the east).
create table levels as
with recursive lv(k, dk, ans) as (
        select 0,
               array(select d0.d
                     from generate_series(0, 16 * (select count(*) from rooms) - 1) as key
                     left join d0 on 16 * d0.r + 4 * d0.a + d0.b = key
                     order by key),
               null::bigint
        union all
        select lv.k + 1, nxt.dk, nxt.ans
        from lv
        cross join lateral (
                with recursive dt as materialized (
                        -- this level's door-to-door table as rows: room s, from door a to door b
                        select ((key - 1) / 16)::int as s, ((key - 1) / 4 % 4)::int as a, ((key - 1) % 4)::int as b, d
                        from unnest(lv.dk) with ordinality as u(d, key)
                        where d is not null
                ),
                edges as materialized (
                        -- every move from door (i, j, door) of search grid r, with its cost
                        select g.r, g.i, g.j, x.door, g.i as ni, g.j as nj, x.door as ndoor,
                               0::bigint as w, true as stay           -- stay put
                        from recgrid g cross join generate_series(0, 3) as x(door)
                        union all
                        select g.r, g.i, g.j, dt.a, g.i, g.j, dt.b, dt.d, false  -- cross the room
                        from recgrid g join dt on dt.s = g.s and dt.a <> dt.b
                        union all
                        select g.r, g.i, g.j, l.door, l.ni, l.nj, l.ndoor, 1, false  -- step next door
                        from recgrid g join links l on l.i = g.i and l.j = g.j
                ),
                -- Bellman-Ford: each round holds the best distance so far to every door
                -- (i, j, door) reached, for each search (r, a). Search (r, a) starts at room
                -- r's door a; search (T, 4) is the answer, starting at every west door.
                bf(r, a, i, j, door, d, changed) as (
                        select rooms.num, dc.a, dc.i, dc.j, dc.a, 0::bigint, true
                        from rooms cross join doorcell dc
                        union all
                        select (select num from rooms where room = 'T'), 4, i, 0, 3, 0::bigint, true
                        from generate_series(0, (select max(n) from rooms) - 1) as i
                        union all
                        select r, a, i, j, door, d, bool_or(improved) over ()
                        from (
                                select r, a, i, j, door, d,
                                       d < coalesce(max(old_d) over w, 9000000000000000000) as improved,
                                       row_number() over (w order by d) as rank
                                from (
                                        select bf.r, bf.a, e.ni as i, e.nj as j, e.ndoor as door,
                                               bf.d + e.w as d,
                                               case when e.stay then bf.d end as old_d
                                        from bf
                                        join edges e on (e.r, e.i, e.j, e.door) = (bf.r, bf.i, bf.j, bf.door)
                                        where bf.changed
                                ) as cand
                                window w as (partition by r, a, i, j, door)
                        ) as best
                        where rank = 1
                ),
                final as (
                        select * from bf where not changed
                )
                select array(select f.d
                             from generate_series(0, 16 * (select count(*) from rooms) - 1) as key
                             left join (final f join doorcell dc on (f.i, f.j, f.door) = (dc.i, dc.j, dc.a))
                                    on 16 * f.r + 4 * f.a + f.door = key and f.a < 4
                             order by key) as dk,
                       (select min(d) from final
                        where a = 4 and j = (select max(n) from rooms) - 1 and door = 1) as ans
        ) as nxt
        where lv.k < 9
)
select * from lv;

-- The check: the search above uses only the middle door of each side of a room. That is
-- exact if every other door on a room's edge is a dead end. It is, at every level, if each
-- room placed on the edge of a recursive grid, other than in the middle, has its outward
-- door sealed: connected to none of its other doors. Count the placements where it isn't.
select l.k as level,
       count(*) filter (where exists (
                select from generate_series(0, 3) as b
                where b <> e.side and l.dk[16 * g.s + 4 * e.side + b + 1] is not null)) as unsealed
from levels l
cross join recgrid g
cross join lateral (
        select side from (values
                (0, g.i = 0), (1, g.j = (select max(n) from rooms) - 1),
                (2, g.i = (select max(n) from rooms) - 1), (3, g.j = 0)) as v(side, on_edge)
        where on_edge
          and (case when side in (0, 2) then g.j else g.i end) <> (select max(n) from rooms) / 2
) as e
group by l.k
order by l.k;

-- levels.ans at row k + 1 is the answer for k expansions
select k - 1 as expansions, ans from levels where k >= 1 order by k;
select ans as answer from levels where k = 9;
