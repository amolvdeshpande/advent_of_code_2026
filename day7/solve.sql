drop table if exists t1, t2, t, rules, vars, eqs, terms;

create table t1 (s varchar);
create table t2 (s varchar);

-- lines contain commas, so load as plain text (one column per line) rather than CSV
\copy t1(s) from 'input_small.txt' with (format text);
\copy t2(s) from 'input_large.txt' with (format text);

-- switch between t1 (example) and t2 (real input)
create table t as select * from t2;

-- one row per instruction. regexp_match returns NULL when a line doesn't match, so
-- each branch keeps only its own lines.
create table rules as
select m[1] as name, 'at' as kind, m[2]::numeric as x, m[3]::numeric as y, null as a, null as b
from t, regexp_match(s, '^([A-Z]+) is at (-?\d+),(-?\d+)$') as m
where m is not null
union all
select m[1], 'offset', m[2]::numeric, m[3]::numeric, m[4], null
from t, regexp_match(s, '^([A-Z]+) is ([+-]\d+),([+-]\d+) from ([A-Z]+)$') as m
where m is not null
union all
select m[1], 'between', null, null, m[2], m[3]
from t, regexp_match(s, '^([A-Z]+) is between ([A-Z]+) and ([A-Z]+)$') as m
where m is not null;

------- Part 1
\echo '===== Part 1 ====='
-- Work top-down from SHOVEL. Every point is a weighted sum of absolute positions and
-- offsets, so expand one location at a time, tracking its weight w:
--   at       -> contributes w * (x, y), and stops
--   offset   -> contributes w * (dx, dy), and continues with the base location
--   between  -> continues with both locations, each at weight w / 2
with recursive terms(name, w, x, y) as (
        select 'SHOVEL'::text, 1::numeric, 0::numeric, 0::numeric
        union all
        select nxt.name, nxt.w, nxt.x, nxt.y
        from terms join rules r on r.name = terms.name
        cross join lateral (values
                (case r.kind when 'offset' then r.a when 'between' then r.a end,
                 case r.kind when 'at' then 0 when 'offset' then terms.w else terms.w / 2 end,
                 coalesce(terms.w * r.x, 0), coalesce(terms.w * r.y, 0)),
                (case r.kind when 'between' then r.b end,
                 terms.w / 2, 0, 0)
        ) as nxt(name, w, x, y)
        where nxt.name is not null or nxt.x <> 0 or nxt.y <> 0
)
select trim_scale(sum(x)) || ',' || trim_scale(sum(y)) as shovel,
       count(*) filter (where name is not null and name not in (select name from rules)) as unresolved
from terms;

------- Part 2
\echo '===== Part 2 ====='
-- X is never defined directly, and following instructions one at a time (in either
-- direction) never reaches it: it is pinned down only by solving many of them together.
-- Every instruction is a linear equation in the unknown positions (the same equation
-- for x and for y, with different constants):
--   Z is at (x, y)          Z            = (x, y)
--   Z is d from A           Z - A        = d
--   Z is between A and B    2Z - A - B   = (0, 0)
-- There are more unknowns than equations, but X has the same value in every solution,
-- so any solution will do. Conjugate gradient on the least-squares problem (CGLS) finds
-- one using only "multiply by the matrix" and "multiply by its transpose", which are
-- sums over the sparse table of terms below.
drop table if exists vars, eqs, terms;
create table eqs as
select row_number() over (order by name, kind, a, b, x, y) as eq, *
from rules;
create table vars as
select row_number() over (order by name) as var, name
from (select name from rules union select a from rules union select b from rules) as n
where name is not null;
create table terms as
select eq, var, sum(coef) as coef
from eqs
cross join lateral (values (eqs.name, case kind when 'between' then 2 else 1 end),
                           (eqs.a, -1),
                           (eqs.b, -1)) as t(loc, coef)
join vars on vars.name = t.loc
group by eq, var;

-- One row per round: the solution x, the residual r = b - A x, the search direction p
-- and g = |A^T r|^2, each separately for the x and y coordinates (suffixes _x, _y).
with recursive cgls(k, x_x, x_y, r_x, r_y, p_x, p_y, g_x, g_y) as (
        select 0,
               array_fill(0::float8, array[(select count(*) from vars)::int]),
               array_fill(0::float8, array[(select count(*) from vars)::int]),
               b.r_x, b.r_y, s.s_x, s.s_y, s.g_x, s.g_y
        from (select array_agg(coalesce(x, 0)::float8 order by eq) as r_x,
                     array_agg(coalesce(y, 0)::float8 order by eq) as r_y
              from eqs) as b
        cross join lateral (
                select array_agg(sx order by var) as s_x, array_agg(sy order by var) as s_y,
                       sum(sx * sx) as g_x, sum(sy * sy) as g_y
                from (select var, sum(coef * b.r_x[eq]) as sx, sum(coef * b.r_y[eq]) as sy
                      from terms group by var) as st
        ) as s
        union all
        select cgls.k + 1, nx.x_x, nx.x_y, nx.r_x, nx.r_y, np.p_x, np.p_y, ns.g_x, ns.g_y
        from cgls
        -- q = A p
        cross join lateral (
                select array_agg(qx order by eq) as q_x, array_agg(qy order by eq) as q_y,
                       sum(qx * qx) as qq_x, sum(qy * qy) as qq_y
                from (select eq, sum(coef * cgls.p_x[var]) as qx, sum(coef * cgls.p_y[var]) as qy
                      from terms group by eq) as aq
        ) as q
        -- step length
        cross join lateral (
                select coalesce(cgls.g_x / nullif(q.qq_x, 0), 0) as a_x,
                       coalesce(cgls.g_y / nullif(q.qq_y, 0), 0) as a_y
        ) as a
        -- x += a p,  r -= a q
        cross join lateral (
                select (select array_agg(xx + a.a_x * px order by i) from unnest(cgls.x_x, cgls.p_x) with ordinality as u(xx, px, i)) as x_x,
                       (select array_agg(xy + a.a_y * py order by i) from unnest(cgls.x_y, cgls.p_y) with ordinality as u(xy, py, i)) as x_y,
                       (select array_agg(rx - a.a_x * qx order by i) from unnest(cgls.r_x, q.q_x) with ordinality as u(rx, qx, i)) as r_x,
                       (select array_agg(ry - a.a_y * qy order by i) from unnest(cgls.r_y, q.q_y) with ordinality as u(ry, qy, i)) as r_y
        ) as nx
        -- s = A^T r
        cross join lateral (
                select array_agg(sx order by var) as s_x, array_agg(sy order by var) as s_y,
                       sum(sx * sx) as g_x, sum(sy * sy) as g_y
                from (select var, sum(coef * nx.r_x[eq]) as sx, sum(coef * nx.r_y[eq]) as sy
                      from terms group by var) as st
        ) as ns
        -- p = s + (g_new / g) p
        cross join lateral (
                select (select array_agg(sx + coalesce(ns.g_x / nullif(cgls.g_x, 0), 0) * px order by i)
                        from unnest(ns.s_x, cgls.p_x) with ordinality as u(sx, px, i)) as p_x,
                       (select array_agg(sy + coalesce(ns.g_y / nullif(cgls.g_y, 0), 0) * py order by i)
                        from unnest(ns.s_y, cgls.p_y) with ordinality as u(sy, py, i)) as p_y
        ) as np
        where cgls.k < 5000 and cgls.g_x + cgls.g_y > 1e-12
),
final as (
        select * from cgls order by k desc limit 1
)
select round(x_x[v.var]) || ',' || round(x_y[v.var]) as x,
       k as rounds,
       (select max(abs(r)) from unnest(r_x || r_y) as r) as max_residual,
       (select round(x_x[s.var]) || ',' || round(x_y[s.var]) from vars s where s.name = 'SHOVEL') as shovel
from final, vars v
where v.name = 'X';
