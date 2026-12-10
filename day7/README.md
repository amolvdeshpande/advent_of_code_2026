# Day 7: Lava Flows

**Problem.** Each line places a named location in the plane in one of three ways:
`A is at 10606,13707`, `B is +17,-161 from A`, or `D is between E and B` (the
midpoint). Lines can refer to locations defined later. Part 1 asks where the `SHOVEL`
is. Part 2 asks where `X` is, but `X` is never placed directly.

## Parsing

```sql
create table rules as
select m[1] as name, 'at' as kind, m[2]::numeric as x, m[3]::numeric as y, null as a, null as b
from t, regexp_match(s, '^([A-Z]+) is at (-?\d+),(-?\d+)$') as m
where m is not null
union all
select m[1], 'offset', m[2]::numeric, m[3]::numeric, m[4], null
from t, regexp_match(s, '^([A-Z]+) is ([+-]\d+),([+-]\d+) from ([A-Z]+)$') as m
where m is not null
union all
select m[1], 'between', null, null, m[2], m[3]
from t, regexp_match(s, '^([A-Z]+) is between ([A-Z]+) and ([A-Z]+)$') as m
where m is not null;
```

`regexp_match` returns the parts of the line matched by each `(...)` group, as an
array, or `NULL` if the line doesn't match. Each branch therefore keeps only its own
kind of line.

## Part 1

Work backwards from the `SHOVEL`. Its position is a weighted sum of absolute
positions and offsets: following a midpoint halves the weight of each side, and
following an offset adds that offset. So a recursive CTE expands one location at a
time, tracking a weight `w`:

```sql
with recursive terms(name, w, x, y) as (
        select 'SHOVEL'::text, 1::numeric, 0::numeric, 0::numeric
        union all
        select nxt.name, nxt.w, nxt.x, nxt.y
        from terms join rules r on r.name = terms.name
        cross join lateral (values
                (case r.kind when 'offset' then r.a when 'between' then r.a end,
                 case r.kind when 'at' then 0 when 'offset' then terms.w else terms.w / 2 end,
                 coalesce(terms.w * r.x, 0), coalesce(terms.w * r.y, 0)),
                (case r.kind when 'between' then r.b end,
                 terms.w / 2, 0, 0)
        ) as nxt(name, w, x, y)
        where nxt.name is not null or nxt.x <> 0 or nxt.y <> 0
)
select trim_scale(sum(x)) || ',' || trim_scale(sum(y)) as shovel
from terms;
```

- An absolute position contributes `w × (x, y)` and stops. An offset contributes
  `w × (dx, dy)` and continues with its base location. A midpoint continues with both
  of its locations, at weight `w / 2` each.
- The `values` list makes up to two new rows from each expanded location; rows with
  nothing to continue with and nothing to add are filtered out.
- The answer is the sum of all contributions. `trim_scale` drops trailing zeros from
  the `numeric` result.

Some locations are defined more than once in the input, which would make this count
them twice, but none of the locations that the `SHOVEL` depends on are.

## Part 2

`X` appears only once, in `DPKR is +323,-99 from X`, and following instructions one
at a time never reaches it, even using them backwards (if `B` is `d` from `A`, then
`A` is `-d` from `B`). It is fixed only by many instructions taken together. Each
instruction is a linear equation in the unknown positions:

| Instruction | Equation |
|---|---|
| `Z is at (x, y)` | `Z = (x, y)` |
| `Z is d from A` | `Z - A = d` |
| `Z is between A and B` | `2Z - A - B = 0` |

There are 825 equations and 926 unknowns, so many locations can't be determined, but
`X` has the same value in every solution. So any solution will do, and the query finds
one with *conjugate gradient for least squares* (CGLS). Each step needs only two
operations: multiplying the matrix by a vector, and multiplying its transpose by a
vector. With the matrix stored as a sparse table `terms(eq, var, coef)`, these are
plain aggregations:

```sql
-- A p: one value per equation
select eq, sum(coef * p[var]) from terms group by eq
-- A^T r: one value per location
select var, sum(coef * r[eq]) from terms group by var
```

The recursive CTE keeps one row per round, holding the current solution, the residual
and the search direction as `float8[]` arrays (separately for x and y), and builds the
next round's arrays with `unnest(...) with ordinality` and `array_agg(... order by i)`.
It stops when the residual is essentially zero, which takes about 1,100 rounds and
4 seconds. The answer is the solution's value for `X`, rounded to whole numbers.
