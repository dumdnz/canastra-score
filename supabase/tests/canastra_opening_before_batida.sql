begin;
do $test$
declare
  g uuid; token text; h text; hand jsonb; melds jsonb; caught boolean;
begin
  g:=gen_random_uuid(); token:='opening-batida-lay-'||g::text;
  h:=encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'P1','P2',h,repeat('d',64),3000);
  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,player_one_submitted,player_two_submitted)
  values(g,1,1500,0,true,true);
  melds:=jsonb_build_array(jsonb_build_object('id','m1','rank','SEQUENCE','suit','hearts','cards',jsonb_build_array(
    jsonb_build_object('id','3','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','4','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','5','rank','5','suit','hearts','wild',false),
    jsonb_build_object('id','6','rank','6','suit','hearts','wild',false),
    jsonb_build_object('id','7','rank','7','suit','hearts','wild',false),
    jsonb_build_object('id','8','rank','8','suit','hearts','wild',false),
    jsonb_build_object('id','9','rank','9','suit','hearts','wild',false))));
  hand:=jsonb_build_array(
    jsonb_build_object('id','10','rank','10','suit','hearts','wild',false),
    jsonb_build_object('id','J','rank','J','suit','hearts','wild',false),
    jsonb_build_object('id','Q','rank','Q','suit','hearts','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles,dead_taken,melds)
  values(g,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',hand,'2','[]'::jsonb),
    jsonb_build_object('1','[]'::jsonb,'2','[]'::jsonb),jsonb_build_object('1',true,'2',false),
    jsonb_build_object('1',melds,'2','[]'::jsonb));
  caught:=false;
  begin
    perform public.canastra_card_action(g,token,'lay_meld','["10","J","Q"]'::jsonb);
  exception when others then
    if position('abertura precisa somar 90 pontos antes da batida' in lower(sqlerrm))=0 then raise; end if;
    caught:=true;
  end;
  if not caught then raise exception 'Laying final meld bypassed opening requirement'; end if;

  g:=gen_random_uuid(); token:='opening-batida-add-'||g::text;
  h:=encode(extensions.digest(convert_to(token,'UTF8'),'sha256'),'hex');
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  values(g,encode(extensions.digest(convert_to(g::text,'UTF8'),'sha256'),'hex'),'P1','P2',h,repeat('e',64),3000);
  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,player_one_submitted,player_two_submitted)
  values(g,1,1500,0,true,true);
  hand:=jsonb_build_array(jsonb_build_object('id','10','rank','10','suit','hearts','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles,dead_taken,melds)
  values(g,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',hand,'2','[]'::jsonb),
    jsonb_build_object('1','[]'::jsonb,'2','[]'::jsonb),jsonb_build_object('1',true,'2',false),
    jsonb_build_object('1',melds,'2','[]'::jsonb));
  caught:=false;
  begin
    perform public.canastra_add_to_meld(g,token,'m1','["10"]'::jsonb);
  exception when others then
    if position('abertura precisa somar 90 pontos antes da batida' in lower(sqlerrm))=0 then raise; end if;
    caught:=true;
  end;
  if not caught then raise exception 'Adding to meld bypassed opening requirement'; end if;
end;
$test$;
rollback;