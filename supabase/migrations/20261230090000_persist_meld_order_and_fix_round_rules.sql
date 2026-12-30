drop trigger if exists canastra_reject_special_black_three_meld on canastra_private.card_state;
drop function if exists canastra_private.reject_special_black_three_meld();

create or replace function public.canastra_resolve_ordered_sequence(p_cards jsonb)
returns jsonb
language plpgsql immutable set search_path=''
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
  for v_mask in 0..((1 << v_two_count)-1) loop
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

create or replace function public.canastra_reorder_meld(
  p_game_id uuid,p_player_token text,p_meld_id text,p_card_ids jsonb
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare
  v_hash text; v_player text; v_state canastra_private.card_state%rowtype;
  v_melds jsonb; v_meld jsonb; v_i int; v_cards jsonb; v_resolved jsonb;
  v_ids text[]; v_existing text[]; v_updated jsonb;
begin
  if jsonb_typeof(coalesce(p_card_ids,'null'::jsonb))<>'array' or jsonb_array_length(p_card_ids)<3 then
    raise exception 'Ordem de cartas inválida';
  end if;
  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select case when player_one_token_hash=v_hash then '1' else '2' end into v_player
    from canastra_private.games where id=p_game_id
      and (player_one_token_hash=v_hash or player_two_token_hash=v_hash) for update;
  if not found then raise exception 'Partida ou acesso inválido'; end if;
  select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
  if not found or v_state.status<>'playing' then raise exception 'Partida de cartas encerrada'; end if;
  v_melds:=coalesce(v_state.melds->v_player,'[]'::jsonb);
  select ord-1,value into v_i,v_meld from jsonb_array_elements(v_melds) with ordinality t(value,ord)
    where value->>'id'=p_meld_id;
  if v_meld is null then raise exception 'Jogo não encontrado'; end if;
  select array_agg(value order by ord) into v_existing
    from jsonb_array_elements_text(v_meld->'cards') with ordinality t(value,ord);
  select array_agg(value order by ord) into v_ids
    from jsonb_array_elements_text(p_card_ids) with ordinality t(value,ord);
  if cardinality(v_ids)<>cardinality(v_existing)
    or (select count(distinct x) from unnest(v_ids) x)<>cardinality(v_ids)
    or not (v_ids @> v_existing and v_existing @> v_ids) then
    raise exception 'A organização precisa manter exatamente as cartas do jogo';
  end if;
  select coalesce(jsonb_agg(c.value order by requested.ord),'[]'::jsonb) into v_cards
    from unnest(v_ids) with ordinality requested(id,ord)
    join jsonb_array_elements(v_meld->'cards') c(value) on c.value->>'id'=requested.id;
  v_resolved:=public.canastra_resolve_ordered_sequence(v_cards);
  if v_resolved is null then raise exception 'A ordem precisa respeitar uma sequência válida do mesmo naipe'; end if;
  v_meld:=jsonb_set(v_meld,'{cards}',v_resolved,true);
  v_updated:=jsonb_set(v_melds,array[v_i::text],v_meld,true);
  update canastra_private.card_state set melds=jsonb_set(melds,array[v_player],v_updated,true),updated_at=now()
    where game_id=p_game_id;
  perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
  return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$$;

create or replace function public.canastra_score_cards(
 p_melds jsonb,p_hand jsonb,p_dead_taken boolean,p_went_out boolean
) returns integer language sql immutable set search_path=''
as $$
with normalized as (
 select case when public.canastra_resolve_ordered_sequence(m.value->'cards') is not null
   then jsonb_set(m.value,'{cards}',public.canastra_resolve_ordered_sequence(m.value->'cards'),true)
   else m.value end as meld
 from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) m
), meld_cards as (
 select c.value card from normalized m cross join lateral jsonb_array_elements(m.meld->'cards') c
), meld_bonus as (
 select coalesce(sum(case when jsonb_array_length(meld->'cards')>=7 then
   case when not exists(select 1 from jsonb_array_elements(meld->'cards') x
     where coalesce(x->>'wild','false')='true') then 200 else 100 end else 0 end),0)::int bonus
 from normalized
), hand_points as (
 select coalesce(sum(case when value->>'rank'='JOKER' then 20 when value->>'rank'='A' then 15
   when value->>'rank'='2' then 10 when value->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int points
 from jsonb_array_elements(coalesce(p_hand,'[]'::jsonb))
), meld_points as (
 select coalesce(sum(case when card->>'rank'='JOKER' then 20 when card->>'rank'='A' then 15
   when card->>'rank'='2' then 10 when card->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int points
 from meld_cards
)
select meld_points.points+meld_bonus.bonus-hand_points.points
 - case when p_dead_taken then 0 else 100 end + case when p_went_out then 100 else 0 end
from meld_points,meld_bonus,hand_points;
$$;

create or replace function public.canastra_start_next_card_round(p_game_id uuid,p_player_token text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_hash text; v_game canastra_private.games%rowtype; v_state canastra_private.card_state%rowtype; v_totals record;
begin
 v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games where id=p_game_id
  and (player_one_token_hash=v_hash or player_two_token_hash=v_hash) for update;
 if not found then raise exception 'Partida ou acesso inválido'; end if;
 select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
 if not found or v_state.status<>'finished' then raise exception 'A rodada atual ainda não terminou'; end if;
 select coalesce(sum(player_one_score),0) one_total,coalesce(sum(player_two_score),0) two_total
 into v_totals from canastra_private.rounds where game_id=p_game_id;
 if (v_totals.one_total>=v_game.target_score or v_totals.two_total>=v_game.target_score)
    and v_totals.one_total<>v_totals.two_total then
   raise exception 'A partida chegou aos 3.000 pontos';
 end if;
 delete from canastra_private.card_state where game_id=p_game_id;
 return public.canastra_start_card_game(p_game_id,p_player_token);
end;
$$;

grant execute on function public.canastra_resolve_ordered_sequence(jsonb) to anon,authenticated;
grant execute on function public.canastra_reorder_meld(uuid,text,text,jsonb) to anon,authenticated;
grant execute on function public.canastra_score_cards(jsonb,jsonb,boolean,boolean) to anon,authenticated;
grant execute on function public.canastra_start_next_card_round(uuid,text) to anon,authenticated;
