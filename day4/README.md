# Day 4: Perilous Pier

**Problem.** Each barcode is a string of colors (`roygbv`), with `?` for colors that
can't be read. A printer repeats a list of instructions until the barcode is full, so a
list of length `p` prints a barcode where position `k` has the color of instruction
`k mod p`. Part 1 asks, for each barcode, for the shortest list that could have printed
it, and sums the lengths. Part 2 joins all the lines into one barcode, 20,000 positions
long, and asks the same question.

The setup numbers groups of lines separated by blank lines, as on
[Day 3](../day3/README.md), so that the Part 1 and Part 2 examples can share one file.

## Part 1

A length `p` works if, within each class of positions with the same `k mod p`, all the
readable colors are the same. The barcodes are short, so the query simply tries every
`p`:

```sql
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
```

- `chars` has one row per character, with its 0-based position `k` (see
  [Day 2](../day2/README.md) for `LATERAL` and `with ordinality`).
- `generate_series(1, len)` in `FROM` produces the candidate lengths for each barcode;
  it can use `len` from the earlier item in the same `FROM`.
- `conflicts` groups the readable characters by barcode, length, and class
  `k % p`. A class with two different colors (`having count(distinct c) > 1`) rules
  out that length.
- `left join ... where conflicts.n is null` keeps the candidates with no match in
  `conflicts` (an *anti-join*), and `min(p)` picks the shortest.

## Part 2

Trying every length the same way would take about 20,000 × 20,000 steps. Instead, turn
it around: two readable positions at distance `d` with different colors rule out every
`p` that divides `d`, since they would fall in the same class.

```sql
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
```

- `string_agg(s, '' order by n)` concatenates the lines in file order.
- `bad` pairs up the readable positions (about 6,600 of them, so about 22 million
  pairs) and keeps the distinct distances between different colors.
- `multiples` lists every length `p` with each of its multiples `d`. The third argument
  of `generate_series` is the step. For a length `L` this is only about `L ln L` rows
  (around 200,000).
- Joining `multiples` with `bad` gives the ruled-out lengths, and the answer is the
  smallest length that isn't one of them.

The whole file runs in about 7.5 seconds. A first version wrote the last step as a
`not exists` subquery for each `p`, which apparently made Postgres scan `bad` once per
length; it was still running after 10 minutes. Writing it as a single join of
`multiples` with `bad` fixed that.
