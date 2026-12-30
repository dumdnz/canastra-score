-- Compute manual scoreboard totals in PostgreSQL and reject client-side mismatches.
create or replace function public.canastra_manual_score_from_details(p_details jsonb)
returns integer
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_details jsonb := coalesce(p_details, '{}'::jsonb);
  v_limpa integer;
  v_suja integer;
  v_quinhentos integer;
  v_mil integer;
  v_batida boolean;
  v_morto integer;
  v_cartas integer;
  v_penalidades integer;
begin
  if jsonb_typeof(v_details) <> 'object' then
    raise exception 'Detalhes de pontuação inválidos';
  end if;

  begin
    v_limpa := coalesce(nullif(v_details->>'limpa', '')::integer, 0);
    v_suja := coalesce(nullif(v_details->>'suja', '')::integer, 0);
    v_quinhentos := coalesce(nullif(v_details->>'quinhentos', '')::integer, 0);
    v_mil := coalesce(nullif(v_details->>'mil', '')::integer, 0);
    v_batida := coalesce(nullif(v_details->>'batida', '')::boolean, false);
    v_morto := coalesce(nullif(v_details->>'morto', '')::integer, 0);
    v_cartas := coalesce(nullif(v_details->>'cartas', '')::integer, 0);
    v_penalidades := coalesce(nullif(v_details->>'penalidades', '')::integer, 0);
  exception when others then
    raise exception 'Detalhes de pontuação inválidos';
  end;

  if v_limpa < 0 or v_suja < 0 or v_quinhentos < 0 or v_mil < 0 then
    raise exception 'As quantidades de canastras não podem ser negativas';
  end if;
  if v_morto not in (0, -100) then
    raise exception 'A penalidade do morto deve ser 0 ou -100';
  end if;

  return v_limpa * 200
    + v_suja * 100
    + v_quinhentos * 500
    + v_mil * 1000
    + case when v_batida then 100 else 0 end
    + v_morto + v_cartas + v_penalidades;
end;
$function$;

create or replace function public.canastra_submit_player_round(
  p_game_id uuid,
  p_player_token text,
  p_score integer,
  p_details jsonb,
  p_note text default null,
  p_round_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_game canastra_private.games%rowtype;
  v_round canastra_private.rounds%rowtype;
  v_token_hash text;
  v_is_one boolean;
  v_calculated_score integer;
begin
  v_token_hash := encode(extensions.digest(convert_to(coalesce(p_player_token, ''), 'UTF8'), 'sha256'), 'hex');

  select * into v_game
  from canastra_private.games
  where id = p_game_id
    and (player_one_token_hash = v_token_hash or player_two_token_hash = v_token_hash)
  for update;

  if not found then
    raise exception 'Partida não encontrada ou acesso inválido';
  end if;

  v_is_one := v_game.player_one_token_hash = v_token_hash;

  v_calculated_score := public.canastra_manual_score_from_details(coalesce(p_details, '{}'::jsonb));
  if p_score <> v_calculated_score then
    raise exception 'A pontuação informada não corresponde aos detalhes (esperado %)', v_calculated_score;
  end if;
  if v_calculated_score not between -500 and 5000 then
    raise exception 'Pontuação fora do intervalo permitido';
  end if;

  if p_round_id is not null then
    select * into v_round
    from canastra_private.rounds
    where id = p_round_id and game_id = p_game_id
    for update;

    if not found then
      raise exception 'Rodada não encontrada';
    end if;
    if v_round.note in ('Jogo de cartas', 'Monte esgotado') then
      raise exception 'Rodadas encerradas do jogo de cartas não podem ser editadas manualmente';
    end if;
  else
    select * into v_round
    from canastra_private.rounds
    where game_id = p_game_id
      and (not player_one_submitted or not player_two_submitted)
    order by round_number desc
    limit 1
    for update;

    if not found then
      insert into canastra_private.rounds(
        game_id, round_number, player_one_score, player_two_score,
        player_one_submitted, player_two_submitted
      )
      select p_game_id, coalesce(max(round_number), 0) + 1, 0, 0, false, false
      from canastra_private.rounds
      where game_id = p_game_id
      returning * into v_round;
    end if;
  end if;

  if v_is_one then
    update canastra_private.rounds
    set player_one_score = v_calculated_score,
        player_one_submitted = true,
        player_one_details = coalesce(p_details, '{}'::jsonb),
        note = coalesce(nullif(trim(p_note), ''), note),
        updated_at = now()
    where id = v_round.id;
  else
    update canastra_private.rounds
    set player_two_score = v_calculated_score,
        player_two_submitted = true,
        player_two_details = coalesce(p_details, '{}'::jsonb),
        note = coalesce(nullif(trim(p_note), ''), note),
        updated_at = now()
    where id = v_round.id;
  end if;

  update canastra_private.games set updated_at = now() where id = p_game_id;
  return jsonb_build_object('round_id', v_round.id, 'round_number', v_round.round_number);
end;
$function$;

revoke all on function public.canastra_manual_score_from_details(jsonb) from public;
