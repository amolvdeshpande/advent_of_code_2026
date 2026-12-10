drop table if exists t1, t2, t;

-- line keeps the file order; blank lines separate maps (only in the examples)
create table t1 (line serial, s varchar);
create table t2 (line serial, s varchar);

\copy t1(s) from 'input_small.txt' with (format csv);
\copy t2(s) from 'input_large.txt' with (format csv);

-- switch between t1 (examples, several maps) and t2 (real input, one map)
-- g = which map (count of blank lines seen so far), i = row within that map
create table t as
with temp1 as (
        select line, s, count(*) filter (where s is null) over (order by line) as g
        from t2
)
select g, row_number() over (partition by g order by line) as i, s
from temp1
where s is not null;

------- Part 1
\echo '===== Part 1 ====='
-- A square is two trees in the same row, (i, j) and (i, j + d), plus the two
-- trees d rows below them, at (i + d, j) and (i + d, j + d).
with temp1 as (
        select g, i, j
        from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, j) on true
        where c = '#'
)
select a.g, count(*) as squares
from temp1 a
join temp1 b on b.g = a.g and b.i = a.i and b.j > a.j
join temp1 c on c.g = a.g and c.i = a.i + (b.j - a.j) and c.j = a.j
join temp1 d on d.g = a.g and d.i = c.i and d.j = b.j
group by a.g
order by a.g;

------- Part 2
\echo '===== Part 2 ====='
-- Walk around a square counterclockwise: its four edges are v, rot(v),
-- rot(rot(v)), rot(rot(rot(v))), where rot turns (di, dj) into (-dj, di). Exactly
-- one of those four edges has dj > 0 and di >= 0, so counting only that edge
-- counts each square once. Corners (in (row, col) coordinates):
--   a = (i, j),  b = a + v,  c = b + rot(v),  d = a + rot(v)
-- Grid-aligned squares from Part 1 are the case di = 0.
with temp1 as (
        select g, i, j
        from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, j) on true
        where c = '#'
)
select a.g, count(*) as squares
from temp1 a
join temp1 b on b.g = a.g and b.i >= a.i and b.j > a.j
join temp1 c on c.g = a.g and c.i = b.i - (b.j - a.j) and c.j = b.j + (b.i - a.i)
join temp1 d on d.g = a.g and d.i = a.i - (b.j - a.j) and d.j = a.j + (b.i - a.i)
group by a.g
order by a.g;

------- Part 2 (alternative: row bitsets)
\echo '===== Part 2 (row bitsets) ====='
-- Same corners as above, but instead of pairing individual trees, fix the side
-- vector v = (di, dj) and work on whole rows at once. Store each row as a bit
-- string (bit 1 = column 1), and keep each map's rows in an array r. For a
-- starting row i, the corners sit in rows
--   a: i,   b: i + di,   c: i + di - dj,   d: i - dj
-- at column offsets 0, dj, dj + di, di from column j. Shifting a row left by k
-- lines up column j + k with column j (columns past the edge become 0), so
--   bit_count(r[a] & (r[b] << dj) & (r[c] << (dj + di)) & (r[d] << di))
-- counts every square with side vector v whose corner a is in row i.
-- The square spans di + dj rows and columns, so di + dj < min(h, w), and row i
-- must leave room for d (i - dj >= 1) and b (i + di <= h).
-- This is about n^3 bit-string ANDs instead of T^2 tree pairs, and its cost
-- does not depend on how dense the map is.
with grids as (
        select g, count(*)::int as h, max(length(s)) as w,
               array_agg(replace(replace(s, '#', '1'), '.', '0')::varbit order by i) as r
        from t
        group by g
)
select g, sum(bit_count(r[i] & (r[i + di] << dj) & (r[i + di - dj] << (dj + di)) & (r[i - dj] << di))) as squares
from grids,
     generate_series(0, least(h, w) - 2) as di,
     generate_series(1, least(h, w) - 1 - di) as dj,
     generate_series(dj + 1, h - di) as i
group by g
order by g;
