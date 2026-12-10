# Day 5: Rhythmic Factory

**Problem.** A microwave display starts at 0, and each button changes it: `[7]` appends
a digit (replacing a lone 0), `[*5]` multiplies, `[/2]` divides rounding down, `[1->9]`
replaces every digit 1 with 9, `[oct]` rewrites the number in octal, and `[bksp]` drops
the last digit. Part 1 sums every number reachable in at most three presses. Part 2
sums every number reachable in any number of presses, when a button that would make
the display longer than four digits does nothing.

The input is a single line of buttons. The setup splits it on spaces and strips the
brackets, giving a table `t` with one button per row.

## Applying a button

Both parts use the same `case` expression to apply button `b` to value `v`:

```sql
case
  when b ~ '^\d+$'    then case when v = 0 then b::numeric else (v::text || b)::numeric end
  when b ~ '^\*\d+$'  then v * substr(b, 2)::numeric
  when b ~ '^/\d+$'   then div(v, substr(b, 2)::numeric)
  when b ~ '^\d->\d$' then translate(v::text, substr(b, 1, 1), substr(b, 4, 1))::numeric
  when b = 'oct'      then (
          select coalesce(string_agg(mod(div(v, 8::numeric ^ k), 8)::text, '' order by k desc), '0')::numeric
          from generate_series(0, 2 * length(v::text)) as k
          where div(v, 8::numeric ^ k) > 0)
  when b = 'bksp'     then case when v < 10 then 0 else div(v, 10) end
end
```

- `~` is a regular-expression match, used here to tell the button types apart.
- `translate(s, 'a', 'b')` replaces every character `a` in `s` with `b`.
- PostgreSQL 16 has no octal-formatting function, so `[oct]` builds the digits
  itself: octal digit `k` is `(v / 8^k) mod 8`, and `string_agg(... order by k desc)`
  glues them together, most significant first.
- Values are `numeric`, which has no size limit.

## Part 1

```sql
with recursive reach(v, presses) as (
        select 0::numeric, 0
        union
        select <apply b to v>, presses + 1
        from reach, t
        where presses < 3
)
select sum(distinct v) as total from reach;
```

A *recursive CTE* starts with the rows of its first `select` (here, value 0 after 0
presses), then repeatedly runs the second `select` on the rows added in the previous
round, until a round adds nothing. Joining with `t` tries every button on every value,
which makes this a breadth-first search. `union`, unlike `union all`, discards rows
already produced, so each (value, presses) pair is expanded only once.

## Part 2

With at most four digits there are only 10,000 possible values. So the query first
works out what every button does to every value, and then searches that table:

```sql
with recursive moves as (
        select v, case when nv > 9999 then v else nv end as nv
        from generate_series(0, 9999) as g(v0)
        cross join lateral (select v0::numeric as v) as x
        cross join t
        cross join lateral (select <apply b to v> as nv) as y
),
reach(v) as (
        select 0::numeric
        union
        select moves.nv
        from reach join moves on moves.v = reach.v
)
select sum(v) as total from reach;
```

- `moves` has about 90,000 rows: one for each (value, button) pair. A result past
  9999 is replaced by the old value, because that button does nothing.
- `reach` no longer counts presses. Because `union` discards values already seen, each
  round adds only new values, and the recursion stops once nothing new is reachable.
- Only `reach` is recursive, but `with recursive` applies to the whole `with` list.

Part 1 doesn't use `moves`, because three presses can go past 9999 there.
