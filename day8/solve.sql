drop table if exists t1, t2, t, params;

create table t1 (line serial, s varchar);
create table t2 (line serial, s varchar);

\copy t1(s) from 'input_small.txt' with (format text);
\copy t2(s) from 'input_large.txt' with (format text);

-- switch between t1 (example) and t2 (real input)
create table t as select * from t2;

create table params as
select (select substring(s from '^Seed: (\S+)$') from t where s like 'Seed:%') as seed,
       (select substring(s from '(\d+)$')::int from t where s like 'Password start:%') as pstart,
       (select substring(s from '(\d+)$')::int from t where s like 'Password length:%') as plen;

------- Part 1
\echo '===== Part 1 ====='
-- Step n appends the n letters starting at letter n, reversed. Stop once the string
-- reaches the last letter of the password.
with recursive grow(n, s) as (
        select 0, seed from params
        union all
        select n + 1, s || reverse(substr(s, n + 1, n + 1))
        from grow, params
        where length(s) < pstart + plen - 1
)
select substr(s, pstart, plen) as password
from grow, params
order by n desc
limit 1;

------- Part 2
\echo '===== Part 2 ====='
-- The string is now far too long to build. Instead, trace each letter back to the seed.
-- After step n the string has L0 + n(n+1)/2 letters (L0 = seed length). A position p
-- past the seed was appended at the step n with L(n-1) < p <= L(n); if it is the o-th
-- letter of that step's block (o = p - L(n-1)), it is a copy of the letter at
-- position 2n - o. That is only about sqrt(8p), so a few jumps reach the seed.
with recursive trace(i, p) as (
        select i, (pstart + 100000000000000 + i)::numeric
        from params, generate_series(0, plen - 1) as i
        union all
        select i, 2 * n - (p - (l0 + (n - 1) * n / 2))
        from trace, params
        cross join lateral (select length(seed) as l0) as l
        -- smallest n with l0 + n(n+1)/2 >= p
        cross join lateral (select ceil((sqrt(8 * (p - l0) + 1) - 1) / 2) as n0) as est
        cross join lateral (
                select min(n) as n
                from generate_series(greatest(est.n0 - 2, 1), est.n0 + 2) as n
                where l0 + n * (n + 1) / 2 >= p
        ) as step
        where p > l0
)
select string_agg(substr(seed, p::int, 1), '' order by i) as password
from trace, params
where p <= length(seed);
