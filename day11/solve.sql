-- Day 11: Sprawling Warehouse
drop table if exists t1, t2, t;
create table t1 (s text);
create table t2 (s text);
\copy t1 from 'input_small.txt'
\copy t2 from 'input_large.txt'

-- One row per instruction, numbered, parsed into: op ('+' or '-'), constant x,
-- and an optional condition (cmp, y).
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

\echo '===== Part 1 ====='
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

\echo '===== Part 2 ====='
-- State: disjoint ranges [lo, hi] of acc values, each with m = how many starting
-- values lead to every acc in that range. Start: every integer, once each.
-- (+-10^18 stands in for infinity.)
with recursive run(n, lo, hi, m) as (
        select 0::bigint, -1000000000000000000::bigint, 1000000000000000000::bigint, 1::bigint
        union all
        select n, k, nextk - 1, cnt
        from (
                select distinct n, k,
                       sum(delta) over (order by k)::bigint as cnt,
                       min(k) over (order by k range between 1 following and unbounded following) as nextk
                from (
                        -- apply instruction n to each range: split at the condition, move the part it applies to
                        select t.n, moved.a, moved.b, run.m
                        from run
                        join t on t.n = run.n + 1
                        cross join lateral (values
                                (run.lo, case t.cmp when '<' then least(run.hi, t.y - 1)
                                                    when '>' then least(run.hi, t.y)
                                                    else run.hi end,
                                 t.cmp is distinct from '>'),
                                (case t.cmp when '<' then greatest(run.lo, t.y)
                                            when '>' then greatest(run.lo, t.y + 1) end,
                                 run.hi,
                                 t.cmp = '>')
                        ) as part(a, b, applies)
                        cross join lateral (
                                select case when not part.applies then part.a
                                            when t.is_add then part.a + t.x
                                            else t.x - part.b end,
                                       case when not part.applies then part.b
                                            when t.is_add then part.b + t.x
                                            else t.x - part.a end
                        ) as moved(a, b)
                        where part.a <= part.b
                ) as pieces
                -- each range becomes a +m at its start and a -m just past its end
                cross join lateral (values (a, m), (b + 1, -m)) as ev(k, delta)
        ) as merged
        where cnt <> 0 and nextk is not null
)
select sum(m) as answer
from run
where n = (select max(n) from t) and 2026 between lo and hi;
