-- Regression checks for the Canastra scoring function.
-- Run with: psql -v ON_ERROR_STOP=1 -f supabase/tests/canastra_scoring.sql
do $$
declare
  v_score integer;
begin
  v_score := public.canastra_score_cards(
    '[{"id":"red-meld","cards":[{"id":"red-1","rank":"3","suit":"hearts","wild":false}]}]'::jsonb,
    '[]'::jsonb, true, false
  );
  if v_score <> 5 then
    raise exception 'Three in meld: expected normal 5 points, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[]'::jsonb,
    '[{"id":"red-hand","rank":"3","suit":"diamonds","wild":false}]'::jsonb,
    true, false
  );
  if v_score <> -5 then
    raise exception 'Three in hand: expected normal -5 points, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[{"id":"clean","cards":[
      {"id":"a","rank":"8","suit":"clubs","wild":false},
      {"id":"b","rank":"8","suit":"diamonds","wild":false},
      {"id":"c","rank":"8","suit":"hearts","wild":false},
      {"id":"d","rank":"8","suit":"spades","wild":false},
      {"id":"e","rank":"9","suit":"clubs","wild":false},
      {"id":"f","rank":"9","suit":"diamonds","wild":false},
      {"id":"g","rank":"9","suit":"hearts","wild":false}
    ]}]'::jsonb,
    '[]'::jsonb, true, true
  );
  if v_score <> 370 then
    raise exception 'Clean canasta and going out: expected 370, received %', v_score;
  end if;
end
$$;

-- Extending an existing meld with the last card must take the dead pile.
do $test$
declare
  v_game uuid;
  v_token text := 'canastra-regression-token';
  v_hash text;
  v_state jsonb;
  v_meld jsonb;
  v_hand jsonb;
  v_dead jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  v_game:=gen_random_uuid();
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash)
  values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Teste 1','Teste 2',v_hash,repeat('b',64));
  v_meld:=jsonb_build_array(jsonb_build_object('id','meld-a','rank','SEQUENCE','suit','clubs','cards',jsonb_build_array(
    jsonb_build_object('id','m0','rank','3','suit','clubs','wild',false),
    jsonb_build_object('id','m1','rank','4','suit','clubs','wild',false),
    jsonb_build_object('id','m2','rank','5','suit','clubs','wild',false)
  )));
  v_hand:=jsonb_build_array(jsonb_build_object('id','h1','rank','6','suit','clubs','wild',false));
  v_dead:='[{"id":"d1","rank":"4","suit":"clubs","wild":false},{"id":"d2","rank":"5","suit":"clubs","wild":false},{"id":"d3","rank":"6","suit":"clubs","wild":false},{"id":"d4","rank":"7","suit":"clubs","wild":false},{"id":"d5","rank":"8","suit":"clubs","wild":false},{"id":"d6","rank":"9","suit":"clubs","wild":false},{"id":"d7","rank":"10","suit":"clubs","wild":false},{"id":"d8","rank":"J","suit":"clubs","wild":false},{"id":"d9","rank":"Q","suit":"clubs","wild":false},{"id":"d10","rank":"K","suit":"clubs","wild":false},{"id":"d11","rank":"A","suit":"clubs","wild":false}]'::jsonb;
  insert into canastra_private.card_state(game_id,status,turn_player,phase,hands,dead_piles,melds)
  values(v_game,'playing',1,'discard',jsonb_build_object('1',v_hand,'2','[]'::jsonb),jsonb_build_object('1',v_dead,'2','[]'::jsonb),jsonb_build_object('1',v_meld,'2','[]'::jsonb));
  v_state:=public.canastra_add_to_meld(v_game,v_token,'meld-a','["h1"]'::jsonb);
  if jsonb_array_length(v_state->'my_hand')<>11 or (v_state->>'my_dead_taken')::boolean is not true then
    raise exception 'Meld extension did not transfer the dead pile correctly: %',v_state;
  end if;
end;
$test$;

-- Extending a six-card meld with the last card after taking the dead must finish the round.
do $test$
declare
  v_game uuid;
  v_token text := 'canastra-regression-token';
  v_hash text;
  v_state jsonb;
  v_meld jsonb;
  v_hand jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  v_game:=gen_random_uuid();
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash)
  values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Teste 1','Teste 2',v_hash,repeat('c',64));
  v_meld:=jsonb_build_array(jsonb_build_object('id','meld-b','rank','SEQUENCE','suit','hearts','cards',jsonb_build_array(
    jsonb_build_object('id','m1','rank','8','suit','hearts','wild',false),
    jsonb_build_object('id','m2','rank','9','suit','hearts','wild',false),
    jsonb_build_object('id','m3','rank','10','suit','hearts','wild',false),
    jsonb_build_object('id','m4','rank','J','suit','hearts','wild',false),
    jsonb_build_object('id','m5','rank','Q','suit','hearts','wild',false),
    jsonb_build_object('id','m6','rank','K','suit','hearts','wild',false)
  )));
  v_hand:=jsonb_build_array(jsonb_build_object('id','h2','rank','A','suit','hearts','wild',false));
  insert into canastra_private.card_state(game_id,status,turn_player,phase,hands,dead_taken,melds)
  values(v_game,'playing',1,'discard',jsonb_build_object('1',v_hand,'2','[]'::jsonb),'{"1":true,"2":false}'::jsonb,jsonb_build_object('1',v_meld,'2','[]'::jsonb));
  v_state:=public.canastra_add_to_meld(v_game,v_token,'meld-b','["h2"]'::jsonb);
  if v_state->>'status'<>'finished' or v_state->'round_result'->>'player_one_total'<>'375' then
    raise exception 'Final meld extension did not finish and score the round correctly: %',v_state;
  end if;
end;
$test$;

-- Empty stock ends the round only when the current player cannot legally take the discard pile.
do $test$
declare
  v_game uuid;
  v_token text := 'empty-stock-regression-token';
  v_hash text;
  v_state jsonb;
  v_hand jsonb;
  v_discard jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  v_game:=gen_random_uuid();
  insert into canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash)
  values(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Teste 1','Teste 2',v_hash,repeat('d',64));
  v_hand:='[
    {"id":"a","rank":"A","suit":"clubs","wild":false},{"id":"b","rank":"4","suit":"clubs","wild":false},
    {"id":"c","rank":"5","suit":"clubs","wild":false},{"id":"d","rank":"6","suit":"clubs","wild":false},
    {"id":"e","rank":"8","suit":"clubs","wild":false},{"id":"f","rank":"9","suit":"clubs","wild":false},
    {"id":"g","rank":"10","suit":"clubs","wild":false},{"id":"h","rank":"J","suit":"clubs","wild":false},
    {"id":"i","rank":"Q","suit":"clubs","wild":false},{"id":"j","rank":"K","suit":"clubs","wild":false},
    {"id":"k","rank":"A","suit":"diamonds","wild":false}
  ]'::jsonb;
  v_discard:='[{"id":"top","rank":"7","suit":"spades","wild":false}]'::jsonb;
  insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,discard_pile,hands)
  values(v_game,'playing',1,'draw','[]'::jsonb,v_discard,jsonb_build_object('1',v_hand,'2','[]'::jsonb));
  v_state:=public.canastra_end_empty_stock(v_game,v_token);
  if v_state->>'status'<>'finished' or v_state->'round_result'->>'reason'<>'stock_empty' then
    raise exception 'Empty stock did not end the round: %',v_state;
  end if;
end;
$test$;

-- Card values and canasta bonuses follow the agreed scoring table.
do $$
declare
  v_score integer;
begin
  v_score := public.canastra_score_cards(
    '[{"id":"m","cards":[
      {"id":"three","rank":"3","suit":"hearts","wild":false},
      {"id":"seven","rank":"7","suit":"hearts","wild":false},
      {"id":"eight","rank":"8","suit":"hearts","wild":false},
      {"id":"ace","rank":"A","suit":"hearts","wild":false},
      {"id":"two","rank":"2","suit":"hearts","wild":true},
      {"id":"joker","rank":"JOKER","suit":"joker","wild":true}
    ]}]'::jsonb,
    '[]'::jsonb, true, false
  );
  if v_score <> 65 then
    raise exception 'Expected card values 5+5+10+15+10+20=65, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[{"id":"clean","cards":[
      {"id":"1","rank":"3","suit":"hearts","wild":false},
      {"id":"2","rank":"4","suit":"hearts","wild":false},
      {"id":"3","rank":"5","suit":"hearts","wild":false},
      {"id":"4","rank":"6","suit":"hearts","wild":false},
      {"id":"5","rank":"7","suit":"hearts","wild":false},
      {"id":"6","rank":"8","suit":"hearts","wild":false},
      {"id":"7","rank":"9","suit":"hearts","wild":false}
    ]}]'::jsonb,
    '[]'::jsonb, true, false
  );
  if v_score <> 245 then
    raise exception 'Clean canasta expected 45 card points + 200 bonus = 245, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[{"id":"dirty","cards":[
      {"id":"1","rank":"3","suit":"hearts","wild":false},
      {"id":"2","rank":"4","suit":"hearts","wild":false},
      {"id":"3","rank":"5","suit":"hearts","wild":false},
      {"id":"4","rank":"6","suit":"hearts","wild":false},
      {"id":"5","rank":"7","suit":"hearts","wild":false},
      {"id":"6","rank":"8","suit":"hearts","wild":false},
      {"id":"7","rank":"JOKER","suit":"joker","wild":true}
    ]}]'::jsonb,
    '[]'::jsonb, true, false
  );
  if v_score <> 155 then
    raise exception 'Dirty canasta expected 55 card points + 100 bonus = 155, received %', v_score;
  end if;
end
$$;
