# Day 8: Word Pass

**Problem.** A seed string grows in steps: step `n` takes the `n` letters starting at
letter `n` and appends them in reverse. The password is a stretch of letters at a given
start and length. Part 1's start is about 1,300. Part 2 adds 100,000,000,000,000 to it.

For Part 1, a recursive CTE can simply build the string, appending
`reverse(substr(s, n, n))` at each step until it is long enough. That doesn't work for
Part 2, so this explains Part 2's approach, which never builds the string.

## Tracing a letter back to the seed

After step `n` the string has `L(n) = L0 + n(n+1)/2` letters, where `L0` is the length
of the seed. A position `p` beyond the seed was added by the step `n` with
`L(n-1) < p <= L(n)`. If it is the `o`-th letter of that step's block
(`o = p - L(n-1)`), it is a copy of the letter at position `2n - o`, because the block
is letters `n` to `2n - 1` reversed. So each letter can be traced back to an earlier
position, then to an earlier one, until it lands in the seed.

Since `L(n)` grows like `n²/2`, the earlier position `2n - o` is only about `√(8p)`.
Starting near 10¹⁴, the positions drop to about 3·10⁷, then 15,000, then a few hundred,
and reach the seed within a handful of jumps.

## Part 2

```sql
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
```

- `params` is a one-row table with the seed, start and length, picked out of the
  input lines by their labels.
- The recursion starts with one row per password letter `i`, at position `p`, and
  replaces `p` with its earlier position until `p` is within the seed. Each letter
  follows its own path back.
- The step `n` comes from solving `L0 + n(n+1)/2 >= p` with the quadratic formula.
  A floating-point square root could be off by one, so the query checks the integers
  around that estimate (`generate_series(n0 - 2, n0 + 2)`) and takes the smallest one
  that satisfies the inequality exactly.
- See [Day 2](../day2/README.md) for `LATERAL`. Here each `cross join lateral`
  computes a value from the current row, like a local variable.
- The rows where `p` has reached the seed hold the final positions, and
  `string_agg(... order by i)` reads the letters off the seed in password order.

Setting the offset to 0 makes this query give the same answer as building the string
in Part 1, which is a good check that the tracing is right.
