drop table if exists t1, t2, t;

create table t1 (s varchar);
create table t2 (s varchar);

\copy t1 from 'input_small.txt' with (format csv);
\copy t2 from 'input_large.txt' with (format csv);

-- switch between t1 (examples, one program per line) and t2 (real input)
create table t as select row_number() over () as n, s from t2;

------- Part 1
\echo '===== Part 1 ====='
-- Waypoints cycle r,o,y,g,b,v. Give each color its index 0..5; the distance
-- from color a to the next waypoint of color b is ((b - a - 1) mod 6) + 1,
-- which is 6 when a = b. The robot starts on red (index 0).
with temp1 as (
        select n, pos, strpos('roygbv', c) - 1 as k
        from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, pos) on true
),
temp2 as (
        select n, k, lag(k, 1, 0) over (partition by n order by pos) as prev
        from temp1
)
select n, sum(mod(k - prev + 5, 6) + 1) as distance
from temp2
group by n
order by n;

------- Part 2
\echo '===== Part 2 ====='
-- Greedy always takes the current color while any is left (distance 6), and
-- otherwise steps to the nearest remaining color *behind* it in the cycle.
-- So the robot drains whole colors in the order r, v, b, g, y, o (skipping
-- missing ones), never revisiting one. Every move is 6 except a switch, which
-- loses one unit for each step backward. The steps backward add up to how far
-- back the last color is from red: (6 - k) mod 6, with k from 0 to 5. So the answer is
--   6 * (program length) - max over present colors of ((6 - k) mod 6).
with temp1 as (
        select n, strpos('roygbv', c) - 1 as k
        from t join lateral regexp_split_to_table(s, '') as t1(c) on true
)
select n, 6 * count(*) - max(mod(6 - k, 6)) as distance
from temp1
group by n
order by n;
