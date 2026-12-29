-- The starting player alternates after each completed round.
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'alternating-round-regression-token';
  v_hash text;
  v_state jsonb;
  v_turn integer;
begin
  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Teste 1','Teste 2',v_hash,repeat('f',64),3000);
  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
  values(v_game,1,100,50,'Jogo de cartas',true,true);
  v_state:=public.canastra_start_card_game(v_game,v_token);
  select turn_player into v_turn from canastra_private.card_state where game_id=v_game;
  if v_turn<>2 then raise exception 'Expected player 2 to start round 2, got %',v_turn; end if;
end;
$test$;
