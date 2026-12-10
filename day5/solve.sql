drop table if exists t1, t2, t;

create table t1 (s varchar);
create table t2 (s varchar);

\copy t1(s) from 'input_small.txt' with (format csv);
\copy t2(s) from 'input_large.txt' with (format csv);

-- switch between t1 (example) and t2 (real input)
-- one row per button, without the brackets
create table t as
select substr(b, 2, length(b) - 2) as b
from t2 join lateral regexp_split_to_table(s, ' ') as x(b) on true;

------- Part 1
\echo '===== Part 1 ====='
-- Breadth-first search over (display value, presses so far). UNION (not UNION ALL)
-- drops repeated states, so each value is expanded once per press count.
with recursive reach(v, presses) as (
        select 0::numeric, 0
        union
        select case
                 when b ~ '^\d+$'      then case when v = 0 then b::numeric else (v::text || b)::numeric end
                 when b ~ '^\*\d+$'    then v * substr(b, 2)::numeric
                 when b ~ '^/\d+$'     then div(v, substr(b, 2)::numeric)
                 when b ~ '^\d->\d$'   then translate(v::text, substr(b, 1, 1), substr(b, 4, 1))::numeric
                 when b = 'oct'        then (
                        -- octal digit k is (v / 8^k) mod 8; keep k while 8^k <= v
                        select coalesce(string_agg(mod(div(v, 8::numeric ^ k), 8)::text, '' order by k desc), '0')::numeric
                        from generate_series(0, 2 * length(v::text)) as k
                        where div(v, 8::numeric ^ k) > 0)
                 when b = 'bksp'       then case when v < 10 then 0 else div(v, 10) end
               end,
               presses + 1
        from reach, t
        where presses < 3
)
select sum(distinct v) as total from reach;

------- Part 2
\echo '===== Part 2 ====='
-- The display holds at most four digits, so there are only 10,000 possible values.
-- Precompute what every button does to every value (a button that would go past
-- 9999 does nothing), then find everything reachable from 0.
with recursive moves as (
        select v, case when nv > 9999 then v else nv end as nv
        from generate_series(0, 9999) as g(v0)
        cross join lateral (select v0::numeric as v) as x
        cross join t
        cross join lateral (
                select case
                         when b ~ '^\d+$'      then case when v = 0 then b::numeric else (v::text || b)::numeric end
                         when b ~ '^\*\d+$'    then v * substr(b, 2)::numeric
                         when b ~ '^/\d+$'     then div(v, substr(b, 2)::numeric)
                         when b ~ '^\d->\d$'   then translate(v::text, substr(b, 1, 1), substr(b, 4, 1))::numeric
                         when b = 'oct'        then (
                                select coalesce(string_agg(mod(div(v, 8::numeric ^ k), 8)::text, '' order by k desc), '0')::numeric
                                from generate_series(0, 2 * length(v::text)) as k
                                where div(v, 8::numeric ^ k) > 0)
                         when b = 'bksp'       then case when v < 10 then 0 else div(v, 10) end
                       end as nv
        ) as y
),
-- UNION keeps only values not seen before, so the recursion stops once nothing new
-- is reachable.
reach(v) as (
        select 0::numeric
        union
        select moves.nv
        from reach join moves on moves.v = reach.v
)
select sum(v) as total from reach;
