# Day 2: Fulminating Farmland

**Problem.** A robot moves along an endless track of waypoints colored
`roygbvroygbv...` and starts on a red one. Its program is a string of colors, and each
instruction sends it to the *next* waypoint of that color: a distance from 1 to 6,
where 6 means the same color again, a full lap. Part 1 asks for the total distance the
program covers. Part 2 asks for the largest total possible if the program's letters are
reordered greedily: at each step, take the instruction that travels furthest.

## Splitting a string into rows

Both parts start by turning the program string into one row per character:

```sql
select n, pos, c
from t join lateral regexp_split_to_table(s, '') with ordinality as t1(c, pos) on true
```

- `regexp_split_to_table(s, '')` is a *set-returning function*: for a single string it
  returns a whole table, one row per character.
- `LATERAL` lets something in the `FROM` clause refer to tables listed before it; here
  the function reads `t.s`. Think of it as a loop: for each row of `t`, call the
  function on that row's string and join its output to that row. Without `LATERAL`,
  items in `FROM` can't see each other.
- `with ordinality` adds a column numbering the output rows 1, 2, 3, ..., which gives
  each character its position.

## Part 1

```sql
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
```

- `strpos('roygbv', c) - 1` numbers the colors 0 to 5.
- `lag(k, 1, 0) over (...)` is a window function: it reads `k` from the previous row of
  the same program (`partition by n`, in `pos` order). For the first instruction there
  is no previous row, so it returns the default 0, which is red, the starting color.
- Going from color `prev` to the next waypoint of color `k` takes
  `mod(k - prev + 5, 6) + 1` steps, which is 6 when `k = prev`.

## Part 2

There's no need to simulate the greedy rearrangement. The robot gains the most by
repeating its current color (6 per step), so it uses up all of one color before moving.
When a color runs out, the furthest move is to the color just behind it in the cycle.
So the robot uses up the colors in the order r, v, b, g, y, o, skipping any that are
missing, and never returns to one. Every move is worth 6, except that each switch
loses one unit for every color it steps back. Those losses add up to how far back from
red the last color is: `(6 - k) mod 6` for the present color that is furthest back.

```sql
with temp1 as (
        select n, strpos('roygbv', c) - 1 as k
        from t join lateral regexp_split_to_table(s, '') as t1(c) on true
)
select n, 6 * count(*) - max(mod(6 - k, 6)) as distance
from temp1
group by n
order by n;
```

For example, `rybryb` gives `6 * 6 - 4 = 32`: the last color used is y, 4 steps back
from red.
