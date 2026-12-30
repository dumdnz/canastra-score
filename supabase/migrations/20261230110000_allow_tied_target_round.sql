-- Allow a normal tie-break round only when both players have reached the target with equal totals.
create or replace function public.canastra_start_next_card_round(p_game_id uuid, p_player_token text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_hash text;
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_totals record;
begin
  v_hash := encode(extensions.digest(convert_to(coalesce(p_player_token, ''), 'UTF8'), 'sha256'), 'hex');

  select * into v_game
  from canastra_private.games
  where id = p_game_id
    and (player_one_token_hash = v_hash or player_two_token_hash = v_hash)
  for update;

  if not found then
    raise exception 'Partida ou acesso inválido';
  end if;

  select * into v_state
  from canastra_private.card_state
  where game_id = p_game_id
  for update;

  if not found or v_state.status <> 'finished' then
    raise exception 'A rodada atual ainda não terminou';
  end if;

  select coalesce(sum(player_one_score), 0) as one_total,
         coalesce(sum(player_two_score), 0) as two_total
  into v_totals
  from canastra_private.rounds
  where game_id = p_game_id;

  if (v_totals.one_total >= v_game.target_score or v_totals.two_total >= v_game.target_score)
     and v_totals.one_total <> v_totals.two_total then
    raise exception 'A partida chegou aos 3.000 pontos';
  end if;

  -- Equal totals at or above the target continue into a tie-break round.
  delete from canastra_private.card_state where game_id = p_game_id;
  return public.canastra_start_card_game(p_game_id, p_player_token);
end;
$function$;
