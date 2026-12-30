begin;
do $test$
declare
 v_game uuid:=gen_random_uuid(); v_token text:='manual-score-validation-'||gen_random_uuid()::text;
 v_hash text; v_details jsonb; v_expected int; v_rejected boolean:=false; v_result jsonb;
begin
 v_details:='{"limpa":1,"suja":1,"quinhentos":1,"mil":1,"batida":true,"morto":-100,"cartas":-30,"penalidades":-10}'::jsonb;
 v_expected:=public.canastra_manual_score_from_details(v_details);
 if v_expected<>1760 then raise exception 'Manual score table mismatch: expected 1760, got %',v_expected; end if;
 begin
  perform public.canastra_manual_score_from_details('{"limpa":-1}'::jsonb);
  raise exception 'Negative canasta count was accepted';
 exception when others then
  if sqlerrm='Negative canasta count was accepted' then raise; end if;
 end;
 v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
 insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash)
 values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'A','B',v_hash,repeat('a',64));
 begin
  perform public.canastra_submit_player_round(v_game,v_token,v_expected+1,v_details,null,null);
  raise exception 'Mismatched client score was accepted';
 exception when others then
  if sqlerrm='Mismatched client score was accepted' then raise; end if;
  if position('não corresponde aos detalhes' in lower(sqlerrm))=0 then raise; end if;
  v_rejected:=true;
 end;
 if not v_rejected then raise exception 'Mismatched score was not rejected'; end if;
 v_result:=public.canastra_submit_player_round(v_game,v_token,v_expected,v_details,null,null);
 if v_result->>'round_id' is null then raise exception 'Valid manual score was not saved'; end if;
end;
$test$;
rollback;
