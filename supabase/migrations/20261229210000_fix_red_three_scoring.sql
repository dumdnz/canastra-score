create or replace function public.canastra_score_cards(
  p_melds jsonb,
  p_hand jsonb,
  p_dead_taken boolean,
  p_went_out boolean
)
returns integer
language sql
immutable
set search_path to ''
as $function$
with meld_cards as (
  select c.value as card
  from jsonb_array_elements(coalesce(p_melds, '[]'::jsonb)) m
  cross join lateral jsonb_array_elements(coalesce(m.value->'cards', '[]'::jsonb)) c
),
meld_bonus as (
  select coalesce(sum(
    case when jsonb_array_length(value->'cards') >= 7 then
      case when not exists (
        select 1 from jsonb_array_elements(value->'cards') x
        where coalesce(x->>'wild', 'false') = 'true'
      ) then 500 else 300 end
    else 0 end
  ), 0)::int as bonus
  from jsonb_array_elements(coalesce(p_melds, '[]'::jsonb))
),
hand_cards as (
  select value as card from jsonb_array_elements(coalesce(p_hand, '[]'::jsonb))
),
meld_points as (
  select
    coalesce(sum(case
      when card->>'rank' = '3' and card->>'suit' in ('hearts','diamonds') then 0
      when card->>'rank' = 'JOKER' then 50
      when card->>'rank' in ('A','2') then 20
      when card->>'rank' in ('8','9','10','J','Q','K') then 10
      else 5 end), 0)::int as points,
    count(*) filter (
      where card->>'rank' = '3' and card->>'suit' in ('hearts','diamonds')
    )::int as red3
  from meld_cards
),
hand_points as (
  select
    coalesce(sum(case
      when card->>'rank' = '3' and card->>'suit' in ('hearts','diamonds') then 0
      when card->>'rank' = 'JOKER' then 50
      when card->>'rank' in ('A','2') then 20
      when card->>'rank' in ('8','9','10','J','Q','K') then 10
      else 5 end), 0)::int as points,
    count(*) filter (
      where card->>'rank' = '3' and card->>'suit' in ('hearts','diamonds')
    )::int as red3
  from hand_cards
)
select meld_points.points + meld_bonus.bonus + meld_points.red3 * 100
       - hand_points.points - hand_points.red3 * 100
       - case when p_dead_taken then 0 else 100 end
       + case when p_went_out then 100 else 0 end
from meld_points, hand_points, meld_bonus;
$function$;