create or replace function public.canastra_resolve_ordered_sequence(p_cards jsonb)
returns jsonb language plpgsql immutable set search_path=''
as $$
declare
  v_total int; v_two_count int; v_mask int; v_two_pos int;
  v_natural int; v_wild int; v_suit text; v_ace int; v_start int;
  v_rank int; v_expected int; v_valid boolean; v_card jsonb; v_ord bigint;
  v_is_wild boolean; v_card_suit text; v_result jsonb;
begin
  if jsonb_typeof(coalesce(p_cards,'null'::jsonb)) <> 'array' then return null; end if;
  v_total:=jsonb_array_length(p_cards);
  if v_total<3 or v_total>13 then return null; end if;
  select count(*) into v_two_count from jsonb_array_elements(p_cards) c
    where c->>'rank'='2' and coalesce(c->>'wild','false')='true';
  -- Prefer the natural interpretation whenever it produces a valid sequence.
  for v_mask in reverse ((1 << v_two_count)-1)..0 loop
    v_two_pos:=0; v_natural:=0; v_wild:=0; v_suit:=null; v_valid:=true;
    for v_card,v_ord in select c,ord from jsonb_array_elements(p_cards) with ordinality t(c,ord) order by ord loop
      v_is_wild:=coalesce(v_card->>'wild','false')='true';
      if v_card->>'rank'='2' and v_is_wild then
        v_two_pos:=v_two_pos+1;
        if (v_mask & (1 << (v_two_pos-1)))<>0 then v_is_wild:=false; end if;
      end if;
      if v_is_wild then v_wild:=v_wild+1;
      else
        v_natural:=v_natural+1; v_card_suit:=v_card->>'suit';
        if v_suit is null then v_suit:=v_card_suit;
        elsif v_suit is distinct from v_card_suit then v_valid:=false; exit; end if;
      end if;
    end loop;
    if not v_valid or v_natural<2 or v_wild>3 or v_wild>v_natural then continue; end if;
    foreach v_ace in array array[1,14] loop
      for v_start in 1..(14-v_total+1) loop
        v_valid:=true; v_two_pos:=0;
        for v_card,v_ord in select c,ord from jsonb_array_elements(p_cards) with ordinality t(c,ord) order by ord loop
          v_is_wild:=coalesce(v_card->>'wild','false')='true';
          if v_card->>'rank'='2' and v_is_wild then
            v_two_pos:=v_two_pos+1;
            if (v_mask & (1 << (v_two_pos-1)))<>0 then v_is_wild:=false; end if;
          end if;
          if not v_is_wild then
            v_rank:=case v_card->>'rank' when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5 when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9 when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13 else null end;
            v_expected:=v_start+v_ord::int-1;
            if v_rank is null or v_rank<>v_expected then v_valid:=false; exit; end if;
          end if;
        end loop;
        if v_valid then
          v_two_pos:=0; v_result:='[]'::jsonb;
          for v_card,v_ord in select c,ord from jsonb_array_elements(p_cards) with ordinality t(c,ord) order by ord loop
            v_is_wild:=coalesce(v_card->>'wild','false')='true';
            if v_card->>'rank'='2' and v_is_wild then
              v_two_pos:=v_two_pos+1;
              if (v_mask & (1 << (v_two_pos-1)))<>0 then v_is_wild:=false; end if;
            end if;
            v_card:=jsonb_set(v_card,'{wild}',to_jsonb(v_is_wild),true);
            if v_card->>'rank'='2' then
              v_card:=jsonb_set(v_card,'{interpretation}',to_jsonb(case when v_is_wild then 'wild' else 'natural' end),true);
            end if;
            v_result:=v_result||jsonb_build_array(v_card);
          end loop;
          return v_result;
        end if;
      end loop;
    end loop;
  end loop;
  return null;
end;
$$;

create or replace function public.canastra_score_cards(
 p_melds jsonb,p_hand jsonb,p_dead_taken boolean,p_went_out boolean
) returns integer language sql immutable set search_path=''
as $$
with meld_cards as (
 select m.value meld, c.value card
 from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) m
 cross join lateral jsonb_array_elements(coalesce(m.value->'cards','[]'::jsonb)) c
), meld_bonus as (
 select coalesce(sum(case when jsonb_array_length(m.value->'cards')>=7 then
   case when not exists(select 1 from jsonb_array_elements(m.value->'cards') x
      where x->>'rank'='JOKER' or (coalesce(x->>'wild','false')='true' and x->>'rank'<>'2'))
      and public.canastra_is_valid_sequence(
        (select coalesce(jsonb_agg(jsonb_set(x.value,'{wild}','false'::jsonb,true)),'[]'::jsonb)
         from jsonb_array_elements(m.value->'cards') x)
      )
     then 200 else 100 end else 0 end),0)::int bonus
 from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) m
), meld_points as (
 select coalesce(sum(case when card->>'rank'='JOKER' then 20 when card->>'rank'='A' then 15
   when card->>'rank'='2' then 10 when card->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int points
 from meld_cards
), hand_points as (
 select coalesce(sum(case when value->>'rank'='JOKER' then 20 when value->>'rank'='A' then 15
   when value->>'rank'='2' then 10 when value->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int points
 from jsonb_array_elements(coalesce(p_hand,'[]'::jsonb))
)
select meld_points.points+meld_bonus.bonus-hand_points.points
 - case when p_dead_taken then 0 else 100 end + case when p_went_out then 100 else 0 end
from meld_points,meld_bonus,hand_points;
$$;
grant execute on function public.canastra_resolve_ordered_sequence(jsonb) to anon,authenticated;
grant execute on function public.canastra_score_cards(jsonb,jsonb,boolean,boolean) to anon,authenticated;
