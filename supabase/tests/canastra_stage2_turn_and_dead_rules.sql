begin;
do $test$
declare
  g uuid; token text; h text; dead jsonb; hand jsonb; p1 integer; state jsonb;
begin
  -- Indirect pickup ends the current turn.
  g:=gen_random_uuid(); token:='stage2-indirect-'||g::text;
  h:=encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'P1','P2',h,repeat('a',64),3000);
  dead:=jsonb_build_array(jsonb_build_object('id','d1','rank','4','suit','hearts','wild',false),jsonb_build_object('id','d2','rank','5','suit','hearts','wild',false));
  hand:=jsonb_build_array(jsonb_build_object('id','last','rank','7','suit','clubs','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  values(g,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',hand,'2','[]'::jsonb),jsonb_build_object('1',dead,'2','[]'::jsonb));
  perform public.canastra_card_action(g,token,'discard','["last"]'::jsonb);
  if not exists(select 1 from canastra_private.card_state where game_id=g and turn_player=2 and phase='draw') then raise exception 'Indirect pickup must pass turn'; end if;
  if (select hands->'1' from canastra_private.card_state where game_id=g)<>dead then raise exception 'Indirect pickup must transfer dead'; end if;

  -- Direct pickup keeps the turn.
  g:=gen_random_uuid(); token:='stage2-direct-'||g::text;
  h:=encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'P1','P2',h,repeat('b',64),3000);
  hand:=jsonb_build_array(
    jsonb_build_object('id','a3','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','a4','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','a5','rank','5','suit','hearts','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  values(g,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',hand,'2','[]'::jsonb),jsonb_build_object('1',dead,'2','[]'::jsonb));
  perform public.canastra_card_action(g,token,'lay_meld','["a3","a4","a5"]'::jsonb);
  if not exists(select 1 from canastra_private.card_state where game_id=g and turn_player=1 and phase='discard') then raise exception 'Direct pickup must keep turn'; end if;
  if (select hands->'1' from canastra_private.card_state where game_id=g)<>dead then raise exception 'Direct pickup must transfer dead'; end if;

  -- Red threes are ordinary cards and no longer auto-replaced.
  g:=gen_random_uuid(); token:='stage2-red-three-'||g::text;
  h:=encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'P1','P2',h,repeat('c',64),3000);
  hand:=jsonb_build_array(
    jsonb_build_object('id','red3','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','red4','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','red5','rank','5','suit','hearts','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  values(g,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',hand,'2','[]'::jsonb),jsonb_build_object('1',dead,'2','[]'::jsonb));
  state:=public.canastra_get_card_state(g,token);
  if jsonb_array_length(state->'my_hand')<>3 or jsonb_array_length(state->'my_melds')<>0 then raise exception 'Red three must remain ordinary in hand'; end if;
  perform public.canastra_card_action(g,token,'lay_meld','["red3","red4","red5"]'::jsonb);
  if (select jsonb_array_length(melds->'1') from canastra_private.card_state where game_id=g)<>1 then raise exception '3-4-5 sequence must be accepted'; end if;

  p1:=public.canastra_score_cards('[{"id":"m","cards":[{"id":"a","rank":"A","suit":"hearts","wild":false},{"id":"2","rank":"2","suit":"hearts","wild":true},{"id":"j","rank":"JOKER","suit":"joker","wild":true}]}]'::jsonb,'[]'::jsonb,true,false);
  if p1<>45 then raise exception 'Expected A 15 + 2 10 + Joker 20 = 45, received %',p1; end if;
end;
$test$;
rollback;