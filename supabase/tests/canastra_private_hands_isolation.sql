begin;
do $test$
declare
  g uuid:=gen_random_uuid();
  token1 text:='stage3-hidden-hand-one-'||gen_random_uuid()::text;
  token2 text:='stage3-hidden-hand-two-'||gen_random_uuid()::text;
  hash1 text; hash2 text; state1 jsonb; state2 jsonb;
  h1 jsonb; h2 jsonb;
begin
  hash1:=encode(extensions.digest(convert_to(token1,'UTF8'),'sha256'),'hex');
  hash2:=encode(extensions.digest(convert_to(token2,'UTF8'),'sha256'),'hex');
  h1:=jsonb_build_array(jsonb_build_object('id','secret-one','rank','A','suit','hearts','wild',false));
  h2:=jsonb_build_array(jsonb_build_object('id','secret-two','rank','K','suit','spades','wild',false));
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'Jogador 1','Jogador 2',hash1,hash2,3000);
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  values(g,'playing',1,'draw','[]'::jsonb,jsonb_build_object('1',h1,'2',h2),
    jsonb_build_object('1','[]'::jsonb,'2','[]'::jsonb));
  state1:=public.canastra_get_card_state(g,token1);
  state2:=public.canastra_get_card_state(g,token2);
  if state1->'my_hand'<>h1 or state2->'my_hand'<>h2 then raise exception 'Each player must see only their own hand'; end if;
  if state1 ? 'opponent_hand' or state2 ? 'opponent_hand' then raise exception 'Opponent hand content must never be returned'; end if;
  if state1->>'opponent_hand_count'<>'1' or state2->>'opponent_hand_count'<>'1' then raise exception 'Opponent hand count should remain visible'; end if;
  begin
    perform public.canastra_get_card_state(g,'invalid-token');
    raise exception 'Invalid token unexpectedly received card state';
  exception when others then
    if position('Partida não encontrada ou acesso inválido' in sqlerrm)=0 then raise; end if;
  end;
end;
$test$;
rollback;