# Day 1: Dusty Shed

**Problem.** The input is a list of integer IDs, one per line. Part 1 asks for the
product of the three most common IDs, and Part 2 for the product of the three least
common ones.

## Setup (same pattern every day)

```sql
create table t1 (id integer);   -- examples from the puzzle text
create table t2 (id integer);   -- the real input
\copy t1 from 'input_small.txt' with (format csv);
\copy t2 from 'input_large.txt' with (format csv);
create table t as select row_number() over () as n, id from t2;
```

`\copy` is a psql command that loads a client-side file into a table. Each solution
then reads only from `t`, so switching `t2` to `t1` runs the same queries on the
examples.

## Part 1

```sql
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
```

- `temp1` counts how often each ID appears, and `temp2` keeps the three most frequent.
- SQL has `sum` but no aggregate for a product, so `temp3` collects the three IDs into
  an array with `array_agg`, and the final line multiplies the elements. The `bigint`
  cast keeps the product from overflowing.
- `limit 3` picks arbitrarily if two IDs tie for third place. Neither input has such a
  tie, but that is worth checking whenever `limit` is applied to counts.

## Part 2

The same query, sorted with `order by c asc`.
