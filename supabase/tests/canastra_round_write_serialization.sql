begin;
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'round-lock-' || gen_random_uuid()::text;
  v_hash text;
  v_round_one uuid;
  v_round_two uuid;
  v_result jsonb;
begin
  v_hash := encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game,
    encode(extensions.digest(convert_to(v_game::text, 'UTF8'), 'sha256'), 'hex'),
    'A', 'B', v_hash, repeat('f', 64), 3000
  );

  v_result := public.canastra_add_round(v_game, v_token, 10, 20, 'Primeira');
  v_round_one := (v_result->>'round_id')::uuid;
  v_result := public.canastra_add_round(v_game, v_token, 30, 40, 'Segunda');
  v_round_two := (v_result->>'round_id')::uuid;

  perform public.canastra_update_round(v_game, v_token, v_round_one, 15, 25, 'Atualizada');
  if not exists (
    select 1 from canastra_private.rounds
    where id = v_round_one and player_one_score = 15 and player_two_score = 25
  ) then
    raise exception 'Round update was not persisted';
  end if;

  perform public.canastra_delete_round(v_game, v_token, v_round_one);
  if exists (select 1 from canastra_private.rounds where id = v_round_one) then
    raise exception 'Deleted round still exists';
  end if;
  if not exists (
    select 1 from canastra_private.rounds
    where id = v_round_two and round_number = 1
  ) then
    raise exception 'Remaining rounds were not renumbered';
  end if;
end;
$test$;
rollback;
