drop table if exists t1, t2, t;

create table t1 (id integer);
create table t2 (id integer);

\copy t1 from 'input_small.txt' with (format csv);
\copy t2 from 'input_large.txt' with (format csv);

-- switch between t1 (example) and t2 (real input)
create table t as select row_number() over () as n, id from t2;

------- Part 1
\echo '===== Part 1 ====='
with temp1 as (
        select id, count(*) as c
        from t
        group by id
),
temp2 as (
        select id
        from temp1
        order by c desc
        limit 3
),
temp3 as (
        select array_agg(id::bigint) as ids
        from temp2
)
select ids[1] * ids[2] * ids[3]
from temp3;

------- Part 2
\echo '===== Part 2 ====='
with temp1 as (
        select id, count(*) as c
        from t
        group by id
),
temp2 as (
        select id
        from temp1
        order by c asc
        limit 3
),
temp3 as (
        select array_agg(id::bigint) as ids
        from temp2
)
select ids[1] * ids[2] * ids[3]
from temp3;
