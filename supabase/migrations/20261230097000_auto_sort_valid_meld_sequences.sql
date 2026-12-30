create or replace function public.canastra_sort_sequence_cards(p_cards jsonb)
returns jsonb language plpgsql immutable set search_path=''
as $$
declare
 v_mode int; v_ace int; v_naturals jsonb; v_wilds jsonb; v_card jsonb;
 v_total int; v_n int; v_w int; v_min int; v_max int; v_gaps int; v_extra int;
 v_pre int; v_post int; v_prev int; v_rank int; v_idx int; v_used int;
 v_suit_count int; v_result jsonb; v_candidate jsonb;
begin
 if jsonb_typeof(coalesce(p_cards,'null'::jsonb))<>'array' then return null; end if;
 v_total:=jsonb_array_length(p_cards);
 if v_total<3 or v_total>13 then return null; end if;
 for v_mode in 0..1 loop
  foreach v_ace in array array[1,14] loop
   select coalesce(jsonb_agg(
      case when c->>'rank'='2' and v_mode=0 then jsonb_set(jsonb_set(c,'{wild}','false'::jsonb,true),'{interpretation}','"natural"'::jsonb,true)
      else c end
      order by case c->>'rank' when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5 when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9 when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13 else 99 end
   ),'[]'::jsonb),
   coalesce(jsonb_agg(c order by ord),'[]'::jsonb),
   count(*),
   count(distinct c->>'suit')
   into v_naturals,v_candidate,v_n,v_suit_count
   from jsonb_array_elements(p_cards) with ordinality t(c,ord)
   where c->>'rank'<>'JOKER'
     and (coalesce(c->>'wild','false')<>'true' or (v_mode=0 and c->>'rank'='2'));
   if v_n<2 or v_suit_count<>1 then continue; end if;
   select coalesce(jsonb_agg(
     case when c->>'rank'='2' then jsonb_set(jsonb_set(c,'{wild}','true'::jsonb,true),'{interpretation}','"wild"'::jsonb,true)
     else jsonb_set(c,'{wild}','true'::jsonb,true) end order by ord
   ),'[]'::jsonb),count(*) into v_wilds,v_w
   from jsonb_array_elements(p_cards) with ordinality t(c,ord)
   where c->>'rank'='JOKER' or (coalesce(c->>'wild','false')='true' and not (v_mode=0 and c->>'rank'='2'));
   if v_w>3 or v_w>v_n then continue; end if;
   if exists(select 1 from (select c->>'rank' rank from jsonb_array_elements(v_naturals) c) q group by rank having count(*)>1) then continue; end if;
   select min(case value->>'rank' when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5 when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9 when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13 end),
          max(case value->>'rank' when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5 when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9 when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13 end)
   into v_min,v_max from jsonb_array_elements(v_naturals);
   v_gaps:=v_max-v_min+1-v_n;
   if v_gaps<0 or v_gaps>v_w then continue; end if;
   v_extra:=v_w-v_gaps; v_pre:=least(v_extra,v_min-1); v_post:=v_extra-v_pre;
   if v_max+v_post>14 then continue; end if;
   v_result:='[]'::jsonb; v_used:=0;
   for v_idx in 0..v_pre-1 loop
    v_card:=v_wilds->v_used; v_result:=v_result||jsonb_build_array(v_card); v_used:=v_used+1;
   end loop;
   v_prev:=null;
   for v_card in select value from jsonb_array_elements(v_naturals) loop
    v_rank:=case v_card->>'rank' when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5 when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9 when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13 end;
    if v_prev is not null then
     while v_prev+1<v_rank loop
      v_card:=v_wilds->v_used; v_result:=v_result||jsonb_build_array(v_card); v_used:=v_used+1; v_prev:=v_prev+1;
     end loop;
    end if;
    v_result:=v_result||jsonb_build_array(v_card); v_prev:=v_rank;
   end loop;
   while v_used<v_w loop
    v_card:=v_wilds->v_used; v_result:=v_result||jsonb_build_array(v_card); v_used:=v_used+1;
   end loop;
   v_candidate:=public.canastra_resolve_ordered_sequence(v_result);
   if v_candidate is not null then return v_candidate; end if;
  end loop;
 end loop;
 return null;
end;
$$;

create or replace function canastra_private.enforce_valid_meld_sequences()
returns trigger language plpgsql set search_path=''
as $$
declare
 v_player text; v_meld jsonb; v_sorted jsonb; v_melds jsonb; v_index int; v_original jsonb;
begin
 v_melds:=coalesce(new.melds,'{}'::jsonb);
 foreach v_player in array array['1','2'] loop
  v_index:=0;
  for v_meld in select value from jsonb_array_elements(coalesce(v_melds->v_player,'[]'::jsonb)) loop
   v_original:=coalesce(v_meld->'cards','[]'::jsonb);
   v_sorted:=public.canastra_sort_sequence_cards(v_original);
   if v_sorted is null then
    if tg_op='UPDATE' then raise exception 'O jogo baixado precisa ser uma sequência válida do mesmo naipe'; end if;
   else
    v_meld:=jsonb_set(v_meld,'{cards}',v_sorted,true);
    if v_sorted is distinct from v_original then v_meld:=jsonb_set(v_meld,'{ordered}','false'::jsonb,true); end if;
    v_melds:=jsonb_set(v_melds,array[v_player,v_index::text],v_meld,true);
   end if;
   v_index:=v_index+1;
  end loop;
 end loop;
 new.melds:=v_melds;
 return new;
end;
$$;
grant execute on function public.canastra_sort_sequence_cards(jsonb) to anon,authenticated;
