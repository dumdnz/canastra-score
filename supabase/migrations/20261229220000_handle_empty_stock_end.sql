create or replace function public.canastra_end_empty_stock(p_game_id uuid,p_player_token text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_hash text;
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_player smallint;
  v_hand jsonb;
  v_discard jsonb;
  v_melds jsonb;
  v_top jsonb;
  v_rank text;
  v_natural_count int;
  v_wild_count int;
  v_can_take boolean := false;
  v_p1_score int;
  v_p2_score int;
  v_result jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash)
  for update;
  if not found then raise exception 'Partida ou acesso inválido'; end if;
  v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;

  select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
  if not found or v_state.status<>'playing' then raise exception 'A rodada de cartas não está ativa'; end if;
  if v_state.turn_player<>v_player or v_state.phase<>'draw' then raise exception 'Aguarde sua vez de comprar'; end if;
  if jsonb_array_length(coalesce(v_state.stock,'[]'::jsonb))>0 then raise exception 'Ainda existem cartas no monte'; end if;

  v_hand:=coalesce(v_state.hands->v_player::text,'[]'::jsonb);
  v_discard:=coalesce(v_state.discard_pile,'[]'::jsonb);
  v_melds:=coalesce(v_state.melds->v_player::text,'[]'::jsonb);

  if jsonb_array_length(v_discard)>0 then
    v_top:=v_discard->(jsonb_array_length(v_discard)-1);
    v_rank:=v_top->>'rank';
    if coalesce(v_top->>'wild','false')<>'true' and v_rank not in ('3','JOKER') then
      select count(*) filter(where c->>'rank'=v_rank and coalesce(c->>'wild','false')<>'true'),
             count(*) filter(where coalesce(c->>'wild','false')='true')
      into v_natural_count,v_wild_count
      from jsonb_array_elements(v_hand) c;

      if exists(select 1 from jsonb_array_elements(v_discard) c where coalesce(c->>'wild','false')='true') then
        v_can_take:=v_natural_count>=2;
      else
        v_can_take:=v_natural_count>=2
          or (v_natural_count>=1 and v_wild_count>=1)
          or exists(select 1 from jsonb_array_elements(v_melds) m where m->>'rank'=v_rank);
      end if;
    end if;
  end if;

  if v_can_take then raise exception 'O monte acabou, mas você ainda pode recolher o lixo'; end if;

  v_p1_score:=public.canastra_score_cards(v_state.melds->'1',v_state.hands->'1',coalesce((v_state.dead_taken->>'1')::boolean,false),false);
  v_p2_score:=public.canastra_score_cards(v_state.melds->'2',v_state.hands->'2',coalesce((v_state.dead_taken->>'2')::boolean,false),false);
  v_result:=jsonb_build_object(
    'reason','stock_empty',
    'player_one_total',v_p1_score,
    'player_two_total',v_p2_score
  );

  insert into canastra_private.rounds(
    game_id,round_number,player_one_score,player_two_score,note,
    player_one_submitted,player_two_submitted
  )
  select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,
         'Monte esgotado',true,true
  from canastra_private.rounds where game_id=p_game_id;

  update canastra_private.card_state
  set status='finished',phase='finished',round_result=v_result,updated_at=now()
  where game_id=p_game_id;

  perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
  return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$function$;

grant execute on function public.canastra_end_empty_stock(uuid,text) to anon,authenticated;
