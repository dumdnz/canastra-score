begin;
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'manual-score-' || gen_random_uuid()::text;
  v_hash text;
  v_details jsonb := jsonb_build_object(
    'limpa', 1, 'suja', 1, 'quinhentos', 1, 'mil', 1,
    'batida', true, 'morto', -100, 'cartas', -30, 'penalidades', -10
  );
  v_score integer;
  v_result jsonb;
  v_rejected boolean := false;
begin
  v_score := public.canastra_manual_score_from_details(v_details);
  if v_score <> 1760 then
    raise exception 'Manual score formula mismatch (expected 1760, got %)', v_score;
  end if;

  v_hash := encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game,
    encode(extensions.digest(convert_to(v_game::text, 'UTF8'), 'sha256'), 'hex'),
    'Manual 1', 'Manual 2', v_hash, repeat('e', 64), 3000
  );

  v_result := public.canastra_submit_player_round(v_game, v_token, v_score, v_details, 'Teste');
  if not exists (
    select 1 from canastra_private.rounds
    where id = (v_result->>'round_id')::uuid
      and player_one_score = 1760
      and player_one_details->>'quinhentos' = '1'
      and player_one_details->>'mil' = '1'
  ) then
    raise exception 'Manual 500/1000 categories were not saved consistently';
  end if;

  begin
    perform public.canastra_submit_player_round(v_game, v_token, v_score + 1, v_details, 'Mismatch');
    raise exception 'Inconsistent manual score was accepted';
  exception when others then
    if sqlerrm = 'Inconsistent manual score was accepted' then raise; end if;
    if position('não corresponde aos detalhes' in lower(sqlerrm)) = 0 then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'Manual score mismatch was not rejected'; end if;
end;
$test$;
rollback;
