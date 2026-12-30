-- Automatic card-game rounds are immutable after closure; only manual scoreboard rounds may be edited or deleted.
create or replace function public.canastra_update_round(
  p_game_id uuid,
  p_player_token text,
  p_round_id uuid,
  p_player_one_score integer,
  p_player_two_score integer,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_token_hash text;
  v_game canastra_private.games%rowtype;
  v_round canastra_private.rounds%rowtype;
begin
  v_token_hash := encode(extensions.digest(convert_to(coalesce(p_player_token, ''), 'UTF8'), 'sha256'), 'hex');

  select * into v_game
  from canastra_private.games
  where id = p_game_id
    and (player_one_token_hash = v_token_hash or player_two_token_hash = v_token_hash)
  for update;
  if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;

  if p_player_one_score not between -500 and 5000
     or p_player_two_score not between -500 and 5000 then
    raise exception 'Pontuação fora do intervalo permitido';
  end if;

  select * into v_round
  from canastra_private.rounds
  where id = p_round_id and game_id = p_game_id
  for update;
  if not found then raise exception 'Rodada não encontrada'; end if;
  if v_round.note in ('Jogo de cartas', 'Monte esgotado') then
    raise exception 'Rodadas encerradas do jogo de cartas não podem ser alteradas manualmente';
  end if;

  update canastra_private.rounds
  set player_one_score = p_player_one_score,
      player_two_score = p_player_two_score,
      note = nullif(trim(p_note), ''),
      updated_at = now()
  where id = p_round_id and game_id = p_game_id;

  update canastra_private.games set updated_at = now() where id = p_game_id;
  return jsonb_build_object('success', true);
end;
$function$;

create or replace function public.canastra_delete_round(
  p_game_id uuid,
  p_player_token text,
  p_round_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_token_hash text;
  v_game canastra_private.games%rowtype;
  v_round canastra_private.rounds%rowtype;
begin
  v_token_hash := encode(extensions.digest(convert_to(coalesce(p_player_token, ''), 'UTF8'), 'sha256'), 'hex');

  select * into v_game
  from canastra_private.games
  where id = p_game_id
    and (player_one_token_hash = v_token_hash or player_two_token_hash = v_token_hash)
  for update;
  if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;

  select * into v_round
  from canastra_private.rounds
  where id = p_round_id and game_id = p_game_id
  for update;
  if not found then raise exception 'Rodada não encontrada'; end if;
  if v_round.note in ('Jogo de cartas', 'Monte esgotado') then
    raise exception 'Rodadas encerradas do jogo de cartas não podem ser excluídas';
  end if;

  delete from canastra_private.rounds
  where id = p_round_id and game_id = p_game_id;

  update canastra_private.rounds
  set round_number = -round_number
  where game_id = p_game_id;

  with numbered as (
    select id, row_number() over(order by -round_number) as new_number
    from canastra_private.rounds
    where game_id = p_game_id
  )
  update canastra_private.rounds r
  set round_number = n.new_number
  from numbered n
  where r.id = n.id;

  update canastra_private.games set updated_at = now() where id = p_game_id;
  return jsonb_build_object('success', true);
end;
$function$;
