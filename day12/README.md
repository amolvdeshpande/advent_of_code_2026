# Day 12: Unfathomable Workshop

**Problem.** The input defines 36 room types, each with two 19×19 grids. The
**recursive** grid names a room type for each cell. The **mundane** grid is walls (`#`)
and floor (`.`), with one door in the middle of each side. The workshop starts as room
`T`'s recursive grid. Each expansion replaces every room name with that room's recursive
grid. After eight expansions, every room is laid out as its mundane grid, and the
question is the fewest steps from the left edge to the right edge.

That final map is 19¹⁰ cells on a side, about 4 × 10²⁵ cells in all, so a direct search
is out.

## The key fact: only middle doors matter

A path can leave a room only through a door. So if we know a room's door-to-door
distances, we can treat the whole room as a node with 4 doors. A room that has been
expanded k times is a 19×19 grid of rooms expanded k − 1 times. So its distances
follow from those of its subrooms.

The catch is that an expanded room has many doors on each side, not just one: 19ᵏ
of them. But this input is built so that only the middle one is ever usable:

> Every room type placed on the edge of a recursive grid, other than in the middle,
> has its outward door **sealed**: that door connects to none of the room's other doors.

By induction, every off-middle door on the edge of an expanded room is then a dead end.
Such a door is either:

- the outward door of a non-middle edge subroom, which is sealed; or
- an off-middle door of the middle edge subroom, which is a dead end one level down.

So every room type, at every level, is fully described by a **4×4 table** of distances
between its four middle doors. Level k + 1's tables come from level k's by a
shortest-path search over each 19×19 recursive grid. The solution checks the sealed-door
fact in SQL at every level: the count of unsealed placements is 0 throughout. (The
puzzle's example doesn't have this property, but the method still gives the right
answer for it, 19472200.)

## Level 0: mundane rooms

Open cells get an `id` of `100 × row + column`. A breadth-first search from each door
finds the distances to the others. It uses the same trick as
[Day 10](../day10/README.md): on a grid, the next layer is the neighbours of this
layer minus the previous layer.

## Levels 1 to 9: one row per level

The outer recursive query has one row per level. The row holds every room type's 4×4
table, packed into one array: `dk[16 × room + 4 × from + to + 1]`, with `null` for doors
that aren't connected. Packing it into one row lets each round see the *whole* previous
level, which a recursive query otherwise can't do. Each round builds the next level
inside a `LATERAL` subquery, which can use the current row's columns:

```sql
with recursive lv(k, dk, ans) as (
        select 0, <level-0 tables as an array>, null::bigint
        union all
        select lv.k + 1, nxt.dk, nxt.ans
        from lv
        cross join lateral (<shortest paths over every recursive grid, using lv.dk>) as nxt
        where lv.k < 9
)
```

**The moves.** Inside the subquery, `edges` lists every move from a door `(i, j, door)`
of a room's grid, with its cost:

- **stay put** (cost 0): keeps the current distance in the next round;
- **cross the room** at `(i, j)` to another of its doors, at the cost in this level's
  table;
- **step through the door** into the neighbouring room's opposite door (cost 1).

**The search** is Bellman-Ford. Each round holds the best known distance to every door
reached, for each search: one per room type and starting door, plus one for the answer,
which starts at every west door of `T`'s grid. PostgreSQL doesn't allow `min ... group
by` in a recursive query, so each round joins its rows with `edges` and keeps the best
candidate per door using **window functions**, which compute values over groups of rows
without collapsing them:

```sql
select r, a, i, j, door, d, bool_or(improved) over ()
from (
        select r, a, i, j, door, d,
               d < coalesce(max(old_d) over w, 9000000000000000000) as improved,
               row_number() over (w order by d) as rank
        from (
                select bf.r, bf.a, e.ni as i, e.nj as j, e.ndoor as door,
                       bf.d + e.w as d,
                       case when e.stay then bf.d end as old_d
                from bf
                join edges e on (e.r, e.i, e.j, e.door) = (bf.r, bf.i, bf.j, bf.door)
                where bf.changed
        ) as cand
        window w as (partition by r, a, i, j, door)
) as best
where rank = 1
```

- `row_number() ... = 1` keeps the shortest candidate for each door.
- `improved` says whether that beats the door's previous distance (`old_d`, carried by
  the stay-put move), or whether the door is new.
- `bool_or(improved) over ()` is true if anything improved this round. The next round
  only runs if it did (`where bf.changed`), so the last round is the final table.

The final round's distances between middle doors become the next level's array. Its
distance to any east door of `T`'s grid is the answer for that many expansions.
Each level takes at most 90 rounds.

**Speed.** A first version computed the moves inside a `LATERAL` subquery for each row
in each round, looking up the subroom's type and the array entry each time. That took
5.5 minutes per level. Building `edges` once per level and joining it with each round
brought that down to about 15 seconds, and the whole solution runs in just over 2 minutes.
