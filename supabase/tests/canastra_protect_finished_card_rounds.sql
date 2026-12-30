begin;
do $test$
declare
 v_game uuid:=gen_random_uuid(); v_round uuid; v_token text:='protect-card-round-'||gen_random_uuid()::text;
 v_hash text; v_rejected int:=0;
begin
 v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
 insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash)
 values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'A','B',v_hash,repeat('a',64));
 insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
 values(v_game,1,100,50,'Jogo de cartas',true,true) returning id into v_round;
 begin
  perform public.canastra_submit_player_round(v_game,v_token,200,'{}'::jsonb,null,v_round);
  raise exception 'Card round submit edit was accepted';
 exception when others then
  if sqlerrm='Card round submit edit was accepted' then raise; end if;
  if position('não podem ser editadas' in lower(sqlerrm))=0 then raise; end if;
  v_rejected:=v_rejected+1;
 end;
 begin
  perform public.canastra_update_round(v_game,v_token,v_round,200,100,'changed');
  raise exception 'Card round update was accepted';
 exception when others then
  if sqlerrm='Card round update was accepted' then raise; end if;
  if position('não podem ser editadas' in lower(sqlerrm))=0 then raise; end if;
  v_rejected:=v_rejected+1;
 end;
 begin
  perform public.canastra_delete_round(v_game,v_token,v_round);
  raise exception 'Card round delete was accepted';
 exception when others then
  if sqlerrm='Card round delete was accepted' then raise; end if;
  if position('não podem ser editadas' in lower(sqlerrm))=0 then raise; end if;
  v_rejected:=v_rejected+1;
 end;
 if v_rejected<>3 then raise exception 'Not all manual edits were rejected'; end if;
end;
$test$;
rollback;
