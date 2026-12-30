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
   if coalesce((v_meld->>'ordered')::boolean,false) then
     v_sorted:=public.canastra_resolve_ordered_sequence(v_original);
   else
     v_sorted:=null;
   end if;
   if v_sorted is null then v_sorted:=public.canastra_sort_sequence_cards(v_original); end if;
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
