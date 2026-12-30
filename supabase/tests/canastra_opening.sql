-- Multi-meld opening regression: at 1,500 points, two melds may combine to reach 90.
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'multi-opening-regression-token';
  v_hash text;
  v_state jsonb;
  v_hand jsonb;
  v_first_ids jsonb;
  v_second_ids jsonb;
  v_discard_id jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Teste 1','Teste 2',v_hash,repeat('e',64),3000);

  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,player_one_submitted,player_two_submitted)
  values(v_game,1,1500,0,true,true);

  v_hand:=jsonb_build_array(
    jsonb_build_object('id','h8','rank','8','suit','hearts','wild',false),
    jsonb_build_object('id','h9','rank','9','suit','hearts','wild',false),
    jsonb_build_object('id','h10','rank','10','suit','hearts','wild',false),
    jsonb_build_object('id','hj','rank','J','suit','hearts','wild',false),
    jsonb_build_object('id','hq','rank','Q','suit','hearts','wild',false),
    jsonb_build_object('id','hk','rank','K','suit','hearts','wild',false),
    jsonb_build_object('id','ha','rank','A','suit','hearts','wild',false),
    jsonb_build_object('id','c4','rank','4','suit','clubs','wild',false),
    jsonb_build_object('id','c5','rank','5','suit','clubs','wild',false),
    jsonb_build_object('id','c6','rank','6','suit','clubs','wild',false),
    jsonb_build_object('id','discard-me','rank','7','suit','diamonds','wild',false)
  );
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  values(v_game,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',v_hand,'2','[]'::jsonb),
    jsonb_build_object('1',jsonb_build_array(jsonb_build_object('id','dead-card','rank','4','suit','clubs','wild',false)),'2','[]'::jsonb));

  v_first_ids:='["h8","h9","h10","hj","hq","hk","ha"]'::jsonb;
  v_state:=public.canastra_card_action(v_game,v_token,'lay_meld',v_first_ids);
  if v_state->>'status'<>'playing' then
    raise exception 'First meld should remain in the same turn while opening is incomplete';
  end if;

  begin
    perform public.canastra_card_action(v_game,v_token,'discard','["discard-me"]'::jsonb);
    raise exception 'Discard should be blocked before the opening reaches 90 points';
  exception when others then
    if sqlerrm='Discard should be blocked before the opening reaches 90 points' then raise; end if;
    if position('abertura precisa somar 90 pontos' in lower(sqlerrm))=0 then raise; end if;
  end;

  v_second_ids:='["c4","c5","c6"]'::jsonb;
  v_state:=public.canastra_card_action(v_game,v_token,'lay_meld',v_second_ids);
  perform public.canastra_card_action(v_game,v_token,'discard','["discard-me"]'::jsonb);

  if v_state->>'status'<>'playing' then
    raise exception 'Second meld should complete the opening and keep the round active';
  end if;
end;
$test$;
