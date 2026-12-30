create or replace function public.canastra_reorder_meld(
 p_game_id uuid,p_player_token text,p_meld_id text,p_card_ids jsonb
) returns jsonb language plpgsql security definer set search_path=''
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
 or (select array_agg(x order by x) from unnest(v_ids) x)
    is distinct from (select array_agg(x order by x) from unnest(v_existing) x) then
   raise exception 'A organização precisa manter exatamente as cartas do jogo';
 end if;
 select coalesce(jsonb_agg(c.value order by requested.ord),'[]'::jsonb) into v_cards
 from unnest(v_ids) with ordinality requested(id,ord)
 join jsonb_array_elements(v_meld->'cards') c(value) on c.value->>'id'=requested.id;
 v_resolved:=public.canastra_resolve_ordered_sequence(v_cards);
 if v_resolved is null then raise exception 'A ordem precisa respeitar uma sequência válida do mesmo naipe'; end if;
 v_meld:=jsonb_set(v_meld,'{cards}',v_resolved,true);
 v_meld:=jsonb_set(v_meld,'{ordered}','true'::jsonb,true);
 v_updated:=jsonb_set(v_melds,array[v_i::text],v_meld,true);
 update canastra_private.card_state set melds=jsonb_set(melds,array[v_player],v_updated,true),updated_at=now()
 where game_id=p_game_id;
 perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
 return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$$;
