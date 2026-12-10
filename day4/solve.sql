drop table if exists t1, t2, t;

-- line keeps the file order; blank lines separate the Part 1 and Part 2 examples
create table t1 (line serial, s varchar);
create table t2 (line serial, s varchar);

\copy t1(s) from 'input_small.txt' with (format csv);
\copy t2(s) from 'input_large.txt' with (format csv);

-- switch between t1 (examples) and t2 (real input)
-- g = which group of lines (count of blank lines seen so far); the real input is g = 0
create table t as
with temp1 as (
        select line, s, count(*) filter (where s is null) over (order by line) as g
        from t2
)
select g, line as n, s
from temp1
where s is not null;

------- Part 1
\echo '===== Part 1 ====='
-- An instruction list of length p prints a barcode where position k has the color of
-- instruction k mod p. So p works iff, for every k mod p, the readable (non-'?')
-- colors at those positions are all the same. Find the smallest p that works.
with chars as (
        select g, n, length(s) as len, pos - 1 as k, c
        from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, pos) on true
),
candidates as (
        select distinct g, n, p
        from chars, generate_series(1, len) as p
),
conflicts as (
        select distinct cand.n, cand.p
        from candidates cand join chars on chars.n = cand.n
        where chars.c <> '?'
        group by cand.n, cand.p, chars.k % cand.p
        having count(distinct chars.c) > 1
),
best as (
        select cand.g, cand.n, min(cand.p) as p
        from candidates cand left join conflicts on conflicts.n = cand.n and conflicts.p = cand.p
        where conflicts.n is null
        group by cand.g, cand.n
)
select g, sum(p) as total_instructions from best group by g order by g;

------- Part 2
\echo '===== Part 2 ====='
-- One long barcode per group. Two readable positions at distance d with different
-- colors rule out every length p that divides d. Collect those distances, then find
-- the smallest p that divides none of them.
with barcode as (
        select g, string_agg(s, '' order by n) as s
        from t
        group by g
),
chars as (
        select g, pos - 1 as k, c
        from barcode join lateral regexp_split_to_table(s, '') with ordinality as t1(c, pos) on true
        where c <> '?'
),
bad as (
        select distinct x.g, y.k - x.k as d
        from chars x join chars y on y.g = x.g and y.k > x.k and y.c <> x.c
),
-- every (p, multiple of p) pair: about L ln L rows
multiples as (
        select g, p, d
        from barcode, generate_series(1, length(s)) as p, generate_series(p, length(s) - 1, p) as d
),
ruled_out as (
        select distinct m.g, m.p
        from multiples m join bad on bad.g = m.g and bad.d = m.d
)
select barcode.g, min(p) as instructions
from barcode cross join generate_series(1, length(s)) as p
where (barcode.g, p) not in (select g, p from ruled_out)
group by barcode.g
order by barcode.g;
