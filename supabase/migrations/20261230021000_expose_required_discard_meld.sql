create or replace function public.canastra_get_card_state(p_game_id uuid, p_player_token text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_hash text;
  v_player smallint;
  v_other smallint;
begin
  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash);
  if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
  v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
  v_other:=3-v_player;
  select * into v_state from canastra_private.card_state where game_id=p_game_id;
  if not found then return jsonb_build_object('started',false,'player',v_player,'status','waiting'); end if;
  return jsonb_build_object(
    'started',true,'status',v_state.status,'phase',v_state.phase,'turn_player',v_state.turn_player,
    'my_player',v_player,'my_hand',v_state.hands->v_player::text,
    'opponent_hand_count',jsonb_array_length(coalesce(v_state.hands->v_other::text,'[]'::jsonb)),
    'stock_count',jsonb_array_length(v_state.stock),'discard_pile',v_state.discard_pile,
    'my_melds',v_state.melds->v_player::text,'opponent_melds',v_state.melds->v_other::text,
    'my_dead_taken',(v_state.dead_taken->>v_player::text)::boolean,
    'my_dead_count',jsonb_array_length(coalesce(v_state.dead_piles->v_player::text,'[]'::jsonb)),
    'round_result',v_state.round_result,
    'required_meld_card_id',case when v_state.turn_player=v_player then v_state.required_meld_card_id else null end,
    'must_lay_discard_meld',v_state.turn_player=v_player and v_state.required_meld_card_id is not null
  );
end;
$$;