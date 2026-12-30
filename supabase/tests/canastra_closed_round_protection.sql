begin;
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'closed-round-' || gen_random_uuid()::text;
  v_hash text;
  v_manual uuid;
  v_automatic uuid;
  v_rejected boolean;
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

  insert into canastra_private.rounds(
    game_id, round_number, player_one_score, player_two_score,
    player_one_submitted, player_two_submitted, note
  ) values (v_game,1,100,50,true,true,'Manual') returning id into v_manual;

  insert into canastra_private.rounds(
    game_id, round_number, player_one_score, player_two_score,
    player_one_submitted, player_two_submitted, note
  ) values (v_game,2,200,100,true,true,'Jogo de cartas') returning id into v_automatic;

  perform public.canastra_update_round(v_game,v_token,v_manual,110,60,'Manual corrigida');
  perform public.canastra_delete_round(v_game,v_token,v_manual);

  v_rejected := false;
  begin
    perform public.canastra_update_round(v_game,v_token,v_automatic,200,100,'Alteração');
    raise exception 'Closed card round update was accepted';
  exception when others then
    if sqlerrm = 'Closed card round update was accepted' then raise; end if;
    if position('não podem ser alteradas' in lower(sqlerrm)) = 0 then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'Closed card round update was not blocked'; end if;

  v_rejected := false;
  begin
    perform public.canastra_delete_round(v_game,v_token,v_automatic);
    raise exception 'Closed card round delete was accepted';
  exception when others then
    if sqlerrm = 'Closed card round delete was accepted' then raise; end if;
    if position('não podem ser excluídas' in lower(sqlerrm)) = 0 then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'Closed card round delete was not blocked'; end if;
end;
$test$;
rollback;
