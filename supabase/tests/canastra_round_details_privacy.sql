begin;
do $test$
declare
  g uuid:=gen_random_uuid();
  token1 text:='stage3-player-one-'||gen_random_uuid()::text;
  token2 text:='stage3-player-two-'||gen_random_uuid()::text;
  hash1 text; hash2 text;
  one_state jsonb; two_state jsonb;
begin
  hash1:=encode(extensions.digest(convert_to(token1,'UTF8'),'sha256'),'hex');
  hash2:=encode(extensions.digest(convert_to(token2,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'Jogador 1','Jogador 2',hash1,hash2,3000);
  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,player_one_details,player_two_details)
  values(g,1,120,80,'{"cartas":120,"anotacao":"privado jogador 1"}'::jsonb,'{"cartas":80,"anotacao":"privado jogador 2"}'::jsonb);
  one_state:=public.canastra_get_game(g,token1);
  two_state:=public.canastra_get_game(g,token2);
  if one_state->'rounds'->0->'player_one_details'->>'anotacao'<>'privado jogador 1' then
    raise exception 'Player one must read their own round details';
  end if;
  if one_state->'rounds'->0->'player_two_details'<>'null'::jsonb then
    raise exception 'Player one must not read player two details';
  end if;
  if two_state->'rounds'->0->'player_two_details'->>'anotacao'<>'privado jogador 2' then
    raise exception 'Player two must read their own round details';
  end if;
  if two_state->'rounds'->0->'player_one_details'<>'null'::jsonb then
    raise exception 'Player two must not read player one details';
  end if;
end;
$test$;
rollback;