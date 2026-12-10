drop table if exists t1, t2, t;

-- line keeps the file order; blank lines separate the examples
create table t1 (line serial, s varchar);
create table t2 (line serial, s varchar);

\copy t1(s) from 'input_small.txt' with (format csv);
\copy t2(s) from 'input_large.txt' with (format csv);

-- switch between t1 (examples) and t2 (real input)
-- g = which board (count of blank lines seen so far); the real input is g = 0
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
-- Same deduction as the string version below, but each round turns the board into a
-- table of cells (r, c, ch) and finds each cell's neighbours with joins. A cell's side
-- is 'y' if the neighbour connects back to it, 'n' if it can't (edge of the board, '#',
-- or a shape pointing elsewhere), and '?' if the neighbour is still '.'. A cell is
-- forced when two sides are 'y' (those are its two connections) or two sides are 'n'
-- (the other two are). Repeat until nothing changes.
with recursive boards as (
        select g, max(length(s)) as w, string_agg(s, '' order by n) as grid
        from t
        group by g
),
deduce(g, w, grid, changed) as (
        select g, w, grid, true from boards
        union all
        select d.g, d.w, nxt.grid, nxt.grid <> d.grid
        from deduce d
        cross join lateral (
                -- a recursive CTE may be mentioned only once, so expand this round's
                -- board into a local table of cells, and join that to itself
                with cells as (
                        select (k - 1) / d.w as r, (k - 1) % d.w as c, k, ch
                        from regexp_split_to_table(d.grid, '') with ordinality as x(ch, k)
                )
                select string_agg(coalesce(shape, cell.ch), '' order by cell.k) as grid
                from cells cell
                left join cells up on cell.ch = '.' and up.r = cell.r - 1 and up.c = cell.c
                left join cells dn on cell.ch = '.' and dn.r = cell.r + 1 and dn.c = cell.c
                left join cells lf on cell.ch = '.' and lf.r = cell.r and lf.c = cell.c - 1
                left join cells rt on cell.ch = '.' and rt.r = cell.r and rt.c = cell.c + 1
                -- 'y' if the neighbour connects back, '?' if unknown, else 'n'
                -- (a missing neighbour is null, which falls through to 'n')
                cross join lateral (select
                        case when up.ch = '.' then '?' when strpos('|7F', up.ch) > 0 then 'y' else 'n' end ||
                        case when dn.ch = '.' then '?' when strpos('|LJ', dn.ch) > 0 then 'y' else 'n' end ||
                        case when lf.ch = '.' then '?' when strpos('-FL', lf.ch) > 0 then 'y' else 'n' end ||
                        case when rt.ch = '.' then '?' when strpos('-7J', rt.ch) > 0 then 'y' else 'n' end
                        as s) as sides
                -- which two sides connect: the two 'y' sides, or the two that aren't 'n'
                cross join lateral (select case
                        when length(replace(s, 'y', '')) = 2 then translate(s, 'yn?', '100')
                        when length(replace(s, 'n', '')) = 2 then translate(s, 'y?n', '110')
                        end as bits) as b
                cross join lateral (select case when cell.ch <> '.' then null
                        else case bits
                                when '1100' then '|' when '0011' then '-'
                                when '0101' then 'F' when '0110' then '7'
                                when '1001' then 'L' when '1010' then 'J'
                        end end as shape) as sh
        ) as nxt
        where d.changed
)
select sum(case ch
                when '|' then 2 when '-' then 3 when 'F' then 5
                when '7' then 7 when 'L' then 11 when 'J' then 13 else 0 end
           * (1 + (k - 1) / w + 1000 * ((k - 1) % w))) as total
from deduce
cross join lateral regexp_split_to_table(grid, '') with ordinality as x(ch, k)
where not changed
group by g
order by g;

------- Part 2
\echo '===== Part 2 ====='
-- Every trace must lie on one closed loop. The state is now the connections between
-- neighbouring cells: hs holds each cell's connection to the right, vs its connection
-- down, each 'y', 'n' or '?'. Each round applies two rules:
--   1. Degree: a trace has exactly two connections (the Part 1 rule, per connection).
--   2. No early loop: chains of 'y' connections are labelled, and an unknown connection
--      between two cells of the same chain would close a loop that misses the other
--      cells, so it becomes 'n'.
-- Chain labels: every cell starts as its own label (its index k). Each step a cell takes
-- the smallest label among itself and its connected neighbours, then jumps to that
-- label's own label. Chains only grow, so each round starts from the previous labels.
with recursive cells0 as (
        select g, max(length(s)) over (partition by g) as w, n, s
        from t
),
boards as (
        select g, w, string_agg(s, '' order by n) as grid
        from cells0
        group by g, w
),
chars as (
        -- (no grid column here: carrying the whole board on every row makes sorts huge)
        select g, w, k, ch
        from boards, regexp_split_to_table(grid, '') with ordinality as x(ch, k)
),
start as (
        -- known connections come from the undamaged shapes, the board edge and '#'
        select c.g, c.w, (select grid from boards b where b.g = c.g) as grid,
               string_agg(case when c.ch = '#' or (c.k - 1) % c.w = c.w - 1 or rt.ch = '#' then 'n'
                               when c.ch <> '.' then case when strpos('-FL', c.ch) > 0 then 'y' else 'n' end
                               when rt.ch <> '.' then case when strpos('-7J', rt.ch) > 0 then 'y' else 'n' end
                               else '?' end, '' order by c.k) as hs,
               string_agg(case when c.ch = '#' or dn.ch is null or dn.ch = '#' then 'n'
                               when c.ch <> '.' then case when strpos('|7F', c.ch) > 0 then 'y' else 'n' end
                               when dn.ch <> '.' then case when strpos('|LJ', dn.ch) > 0 then 'y' else 'n' end
                               else '?' end, '' order by c.k) as vs,
               array_agg(c.k::int order by c.k) as lab
        from chars c
        left join chars rt on rt.g = c.g and rt.k = c.k + 1
        left join chars dn on dn.g = c.g and dn.k = c.k + c.w
        group by c.g, c.w
),
deduce(g, w, grid, hs, vs, lab, changed) as (
        select g, w, grid, hs, vs, lab, true from start
        union all
        select d.g, d.w, d.grid, nxt.hs, nxt.vs, nxt.lab, nxt.hs <> d.hs or nxt.vs <> d.vs
        from deduce d
        cross join lateral (
                with recursive cells as (
                        select k::int as k, ch, h, v
                        from unnest(regexp_split_to_array(d.grid, ''),
                                    regexp_split_to_array(d.hs, ''),
                                    regexp_split_to_array(d.vs, '')) with ordinality as x(ch, h, v, k)
                ),
                -- rule 1: sides in the order up, down, left, right
                sides as (
                        select c.k, c.ch, coalesce(up.v, 'n') || c.v || coalesce(lf.h, 'n') || c.h as s
                        from cells c
                        left join cells up on up.k = c.k - d.w
                        left join cells lf on lf.k = c.k - 1 and (c.k - 1) % d.w > 0
                ),
                degree as (
                        select k, case
                                when ch = '#' then s
                                when length(s) - length(replace(s, 'y', '')) = 2 then replace(s, '?', 'n')
                                when length(replace(s, 'n', '')) = 2 then replace(s, '?', 'y')
                                else s end as s
                        from sides
                ),
                -- rule 2: label the chains, starting from last round's labels
                links as (
                        select k, k + 1 as nb from cells where h = 'y'
                        union all select k + 1, k from cells where h = 'y'
                        union all select k, k + d.w from cells where v = 'y'
                        union all select k + d.w, k from cells where v = 'y'
                ),
                labels(lab, done) as (
                        select d.lab, false
                        union all
                        select nl.lab, nl.lab = l.lab
                        from labels l
                        cross join lateral (
                                select array_agg(least(m, l.lab[m]) order by k) as lab
                                from (select c.k, least(l.lab[c.k], min(l.lab[li.nb])) as m
                                      from cells c left join links li on li.k = c.k
                                      group by c.k) as x
                        ) as nl
                        where not l.done
                ),
                final as (select lab from labels where done),
                -- one row per cell; joining on these is much cheaper than reading the
                -- array once per row
                labelled as (
                        select k::int as k, label
                        from final, unnest(final.lab) with ordinality as u(label, k)
                ),
                sizes as (
                        select l.label, count(*) as size
                        from labelled l join cells c on c.k = l.k
                        where c.ch <> '#'
                        group by l.label
                ),
                -- does a connection close a loop that doesn't hold every trace?
                closes as (
                        select a.k, a.label = rt.label as h_closes, a.label = dn.label as v_closes,
                               s.size < (select count(*) from cells where ch <> '#') as partial
                        from labelled a
                        join sizes s on s.label = a.label
                        left join labelled rt on rt.k = a.k + 1
                        left join labelled dn on dn.k = a.k + d.w
                )
                select string_agg(case when substr(me.s, 4, 1) <> '?' then substr(me.s, 4, 1)
                                       when substr(rt.s, 3, 1) <> '?' then substr(rt.s, 3, 1)
                                       when cl.h_closes and cl.partial then 'n'
                                       else '?' end, '' order by me.k) as hs,
                       string_agg(case when substr(me.s, 2, 1) <> '?' then substr(me.s, 2, 1)
                                       when substr(dn.s, 1, 1) <> '?' then substr(dn.s, 1, 1)
                                       when cl.v_closes and cl.partial then 'n'
                                       else '?' end, '' order by me.k) as vs,
                       (select lab from final) as lab
                from degree me
                left join degree rt on rt.k = me.k + 1
                left join degree dn on dn.k = me.k + d.w
                left join closes cl on cl.k = me.k
        ) as nxt
        where d.changed
),
solved as (
        select d.g, d.w, x.k, x.ch,
               coalesce(up.v, 'n') || x.v || coalesce(lf.h, 'n') || x.h as s
        from deduce d
        cross join lateral unnest(regexp_split_to_array(d.grid, ''),
                                  regexp_split_to_array(d.hs, ''),
                                  regexp_split_to_array(d.vs, '')) with ordinality as x(ch, h, v, k)
        left join lateral (select substr(d.vs, (x.k - d.w)::int, 1) as v where x.k > d.w) as up on true
        left join lateral (select substr(d.hs, (x.k - 1)::int, 1) as h where (x.k - 1) % d.w > 0) as lf on true
        where not d.changed
)
select g, sum(case translate(s, 'yn?', '100')
                when '1100' then 2 when '0011' then 3 when '0101' then 5
                when '0110' then 7 when '1001' then 11 when '1010' then 13 else 0 end
           * (1 + (k - 1) / w + 1000 * ((k - 1) % w))) as total,
       count(*) filter (where ch <> '#' and s ~ '[?]') as undecided
from solved
group by g
order by g;

------- Part 1, first version: the board as one string
\echo '===== Part 1, string version (slow, ~1 minute) ====='
-- The board is kept as one string, row after row. Each round looks at every '.' cell
-- and its four sides: a side is 'y' if the neighbour connects back to this cell, 'n'
-- if it can't (edge of the board, '#', or a shape pointing elsewhere), and '?' if the
-- neighbour is still '.'. A cell is forced when two sides are 'y' (those are its two
-- connections) or two sides are 'n' (the other two are). Repeat until nothing changes.
-- Slow: in a UTF-8 database substr(grid, k, 1) reads the string from the start to find
-- character k, so every round costs N^2 for N cells.
with recursive boards as (
        select g, max(length(s)) as w, count(*) as h, string_agg(s, '' order by n) as grid
        from t
        group by g
),
deduce(g, w, h, grid, changed) as (
        select g, w, h, grid, true from boards
        union all
        select d.g, d.w, d.h, nxt.grid, nxt.grid <> d.grid
        from deduce d
        cross join lateral (
                select string_agg(coalesce(shape, ch), '' order by k) as grid
                from generate_series(0, d.w * d.h - 1) as k
                cross join lateral (select k / d.w as r, k % d.w as c,
                                           substr(d.grid, k::int + 1, 1) as ch) as cell
                cross join lateral (select
                        case when r = 0 then 'n' else
                             case substr(d.grid, (k - d.w)::int + 1, 1) when '.' then '?'
                                  when '|' then 'y' when '7' then 'y' when 'F' then 'y' else 'n' end
                        end as u,
                        case when r = d.h - 1 then 'n' else
                             case substr(d.grid, (k + d.w)::int + 1, 1) when '.' then '?'
                                  when '|' then 'y' when 'L' then 'y' when 'J' then 'y' else 'n' end
                        end as dn,
                        case when c = 0 then 'n' else
                             case substr(d.grid, k::int, 1) when '.' then '?'
                                  when '-' then 'y' when 'F' then 'y' when 'L' then 'y' else 'n' end
                        end as l,
                        case when c = d.w - 1 then 'n' else
                             case substr(d.grid, k::int + 2, 1) when '.' then '?'
                                  when '-' then 'y' when '7' then 'y' when 'J' then 'y' else 'n' end
                        end as rt
                ) as sides
                cross join lateral (select u || dn || l || rt as s) as s4
                -- which two sides connect: the two 'y' sides, or the two that aren't 'n'
                cross join lateral (select case
                        when length(replace(s, 'y', '')) = 2 then translate(s, 'yn?', '100')
                        when length(replace(s, 'n', '')) = 2 then translate(s, 'y?n', '110')
                        end as bits) as b
                cross join lateral (select case when ch <> '.' then null
                        else case bits
                                when '1100' then '|' when '0011' then '-'
                                when '0101' then 'F' when '0110' then '7'
                                when '1001' then 'L' when '1010' then 'J'
                        end end as shape) as sh
        ) as nxt
        where d.changed
)
select sum(case substr(grid, k::int + 1, 1)
                when '|' then 2 when '-' then 3 when 'F' then 5
                when '7' then 7 when 'L' then 11 when 'J' then 13 else 0 end
           * (1 + k / w + 1000 * (k % w))) as total
from deduce, generate_series(0, w * h - 1) as k
where not changed
group by g
order by g;
