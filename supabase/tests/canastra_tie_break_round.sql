begin;
do $test$
declare
 v_game uuid:=gen_random_uuid();
 v_game2 uuid:=gen_random_uuid();
 v_token text:='tie-round-token-'||gen_random_uuid()::text;
 v_hash text;
 v_state jsonb;
 v_rejected boolean:=false;
begin
 v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
 insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
 values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'A','B',v_hash,repeat('a',64),3000);
 insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
 values(v_game,1,3000,3000,'Jogo de cartas',true,true);
 insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles,melds,round_result)
 values(v_game,'finished',1,'finished','[]'::jsonb,'{"1":[],"2":[]}'::jsonb,'{"1":[],"2":[]}'::jsonb,'{"1":[],"2":[]}'::jsonb,'{}'::jsonb);
 v_state:=public.canastra_start_next_card_round(v_game,v_token);
 if v_state->>'status'<>'playing' then raise exception 'A partida empatada não iniciou o desempate'; end if;
 insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
 values(v_game2,encode(extensions.digest(convert_to(v_game2::text,'UTF8'),'sha256'),'hex'),'A','B',v_hash,repeat('b',64),3000);
 insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
 values(v_game2,1,3001,2999,'Jogo de cartas',true,true);
 insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles,melds,round_result)
 values(v_game2,'finished',1,'finished','[]'::jsonb,'{"1":[],"2":[]}'::jsonb,'{"1":[],"2":[]}'::jsonb,'{"1":[],"2":[]}'::jsonb,'{}'::jsonb);
 begin
  perform public.canastra_start_next_card_round(v_game2,v_token);
  raise exception 'Uma partida com vencedor iniciou outra rodada';
 exception when others then
  if sqlerrm='Uma partida com vencedor iniciou outra rodada' then raise; end if;
  if position('3.000 pontos' in sqlerrm)=0 then raise; end if;
  v_rejected:=true;
 end;
 if not v_rejected then raise exception 'O encerramento por meta não foi aplicado'; end if;
end;
$test$;
rollback;
