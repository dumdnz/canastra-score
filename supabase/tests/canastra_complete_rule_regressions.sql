begin;
do $test$
declare
  v_game_open uuid := gen_random_uuid();
  v_game_discard uuid := gen_random_uuid();
  v_game_extend uuid := gen_random_uuid();
  v_game_deck uuid := gen_random_uuid();
  v_token_open text := 'opening-15-' || gen_random_uuid()::text;
  v_token_discard text := 'discard-required-' || gen_random_uuid()::text;
  v_token_extend text := 'discard-extend-' || gen_random_uuid()::text;
  v_token_deck text := 'deck-distribution-' || gen_random_uuid()::text;
  v_hash text;
  v_state jsonb;
  v_hand jsonb;
  v_dead jsonb;
  v_melds jsonb;
  v_required text;
  v_rejected boolean := false;
  v_total_cards integer;
  v_jokers integer;
  v_twos integer;
begin
  -- Opening threshold below 1,500 is exactly 15 points.
  v_hash := encode(extensions.digest(convert_to(v_token_open, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game_open,
    encode(extensions.digest(convert_to(v_game_open::text, 'UTF8'), 'sha256'), 'hex'),
    'P1', 'P2', v_hash, repeat('a', 64), 3000
  );
  insert into canastra_private.rounds(
    game_id, round_number, player_one_score, player_two_score,
    player_one_submitted, player_two_submitted
  ) values (v_game_open, 1, 1499, 0, true, true);

  v_hand := jsonb_build_array(
    jsonb_build_object('id','open-3','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','open-4','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','open-5','rank','5','suit','hearts','wild',false),
    jsonb_build_object('id','open-discard','rank','Q','suit','clubs','wild',false)
  );
  v_dead := jsonb_build_array(
    jsonb_build_object('id','dead-1','rank','3','suit','clubs','wild',false),
    jsonb_build_object('id','dead-2','rank','4','suit','clubs','wild',false),
    jsonb_build_object('id','dead-3','rank','5','suit','clubs','wild',false),
    jsonb_build_object('id','dead-4','rank','6','suit','clubs','wild',false),
    jsonb_build_object('id','dead-5','rank','7','suit','clubs','wild',false),
    jsonb_build_object('id','dead-6','rank','8','suit','clubs','wild',false),
    jsonb_build_object('id','dead-7','rank','9','suit','clubs','wild',false),
    jsonb_build_object('id','dead-8','rank','10','suit','clubs','wild',false),
    jsonb_build_object('id','dead-9','rank','J','suit','clubs','wild',false),
    jsonb_build_object('id','dead-10','rank','Q','suit','clubs','wild',false),
    jsonb_build_object('id','dead-11','rank','K','suit','clubs','wild',false)
  );
  insert into canastra_private.card_state(game_id,status,turn_player,phase,hands,dead_piles)
  values(
    v_game_open, 'playing', 1, 'discard',
    jsonb_build_object('1',v_hand,'2','[]'::jsonb),
    jsonb_build_object('1',v_dead,'2','[]'::jsonb)
  );
  perform public.canastra_card_action(v_game_open, v_token_open, 'lay_meld', '["open-3","open-4","open-5"]'::jsonb);
  v_state := public.canastra_card_action(v_game_open, v_token_open, 'discard', '["open-discard"]'::jsonb);
  if v_state->>'turn_player' <> '2'
     or v_state->>'phase' <> 'draw'
     or v_state->>'my_dead_taken' <> 'true'
     or jsonb_array_length(v_state->'my_hand') <> 11 then
    raise exception 'Opening at exactly 15 points (1,499 total) or indirect dead pickup failed';
  end if;

  -- Hand fallback collects the whole pile and forces the top card into a meld.
  v_hash := encode(extensions.digest(convert_to(v_token_discard, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game_discard,
    encode(extensions.digest(convert_to(v_game_discard::text, 'UTF8'), 'sha256'), 'hex'),
    'P1', 'P2', v_hash, repeat('b', 64), 3000
  );
  v_hand := jsonb_build_array(
    jsonb_build_object('id','hand-8','rank','8','suit','hearts','wild',false),
    jsonb_build_object('id','hand-9','rank','9','suit','hearts','wild',false)
  );
  v_dead := jsonb_build_array(
    jsonb_build_object('id','dead-a','rank','4','suit','clubs','wild',false)
  );
  insert into canastra_private.card_state(
    game_id,status,turn_player,phase,stock,discard_pile,hands,dead_piles
  ) values (
    v_game_discard, 'playing', 1, 'draw', '[]'::jsonb,
    jsonb_build_array(
      jsonb_build_object('id','buried-joker','rank','JOKER','suit','joker','wild',true),
      jsonb_build_object('id','top-10','rank','10','suit','hearts','wild',false)
    ),
    jsonb_build_object('1',v_hand,'2','[]'::jsonb),
    jsonb_build_object('1',v_dead,'2','[]'::jsonb)
  );

  v_state := public.canastra_card_action(v_game_discard, v_token_discard, 'take_discard', '[]'::jsonb);
  if jsonb_array_length(v_state->'discard_pile') <> 0
     or jsonb_array_length(v_state->'my_hand') <> 4
     or v_state->>'required_meld_card_id' <> 'top-10'
     or v_state->>'must_lay_discard_meld' <> 'true' then
    raise exception 'Hand fallback did not collect the pile and require the top card';
  end if;

  begin
    perform public.canastra_card_action(v_game_discard, v_token_discard, 'discard', '["hand-8"]'::jsonb);
    raise exception 'Player discarded before melding the required top card';
  exception when others then
    if sqlerrm = 'Player discarded before melding the required top card' then raise; end if;
    if position('Você precisa baixar uma sequência válida' in sqlerrm) = 0 then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'Required top-card obligation was not enforced'; end if;

  v_state := public.canastra_card_action(
    v_game_discard, v_token_discard, 'lay_meld', '["hand-8","hand-9","top-10"]'::jsonb
  );
  if v_state->>'must_lay_discard_meld' <> 'false'
     or jsonb_array_length(v_state->'my_melds') <> 1 then
    raise exception 'Melding the top card did not clear the mandatory action';
  end if;

  -- Extension of an existing own meld is checked before a hand fallback.
  v_hash := encode(extensions.digest(convert_to(v_token_extend, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game_extend,
    encode(extensions.digest(convert_to(v_game_extend::text, 'UTF8'), 'sha256'), 'hex'),
    'P1', 'P2', v_hash, repeat('c', 64), 3000
  );
  v_melds := jsonb_build_array(jsonb_build_object(
    'id','own-8-10','rank','SEQUENCE','suit','hearts',
    'cards',jsonb_build_array(
      jsonb_build_object('id','own-8','rank','8','suit','hearts','wild',false),
      jsonb_build_object('id','own-9','rank','9','suit','hearts','wild',false),
      jsonb_build_object('id','own-10','rank','10','suit','hearts','wild',false)
    )
  ));
  v_hand := jsonb_build_array(
    jsonb_build_object('id','unrelated','rank','Q','suit','diamonds','wild',false)
  );
  insert into canastra_private.card_state(
    game_id,status,turn_player,phase,stock,discard_pile,hands,melds
  ) values (
    v_game_extend, 'playing', 1, 'draw', '[]'::jsonb,
    jsonb_build_array(
      jsonb_build_object('id','below-4','rank','4','suit','clubs','wild',false),
      jsonb_build_object('id','top-7','rank','7','suit','hearts','wild',false)
    ),
    jsonb_build_object('1',v_hand,'2','[]'::jsonb),
    jsonb_build_object('1',v_melds,'2','[]'::jsonb)
  );
  v_state := public.canastra_card_action(v_game_extend, v_token_extend, 'take_discard', '[]'::jsonb);
  if v_state->>'must_lay_discard_meld' <> 'false'
     or jsonb_array_length(v_state->'my_hand') <> 3
     or jsonb_array_length(v_state->'discard_pile') <> 0 then
    raise exception 'Existing meld extension did not take priority or collect the full pile';
  end if;

  -- Two complete decks plus four Jokers: 108 cards, 8 twos, 4 Jokers.
  v_hash := encode(extensions.digest(convert_to(v_token_deck, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game_deck,
    encode(extensions.digest(convert_to(v_game_deck::text, 'UTF8'), 'sha256'), 'hex'),
    'P1', 'P2', v_hash, repeat('d', 64), 3000
  );
  v_state := public.canastra_start_card_game(v_game_deck, v_token_deck);
  if jsonb_array_length(v_state->'my_hand') <> 11
     or (v_state->>'opponent_hand_count')::integer <> 11
     or (v_state->>'my_dead_count')::integer <> 11
     or (v_state->>'stock_count')::integer <> 64 then
    raise exception 'Initial deck distribution is not 11/11 + two dead piles of 11 + 64 stock';
  end if;

  select
    jsonb_array_length(stock)
    + jsonb_array_length(hands->'1') + jsonb_array_length(hands->'2')
    + jsonb_array_length(dead_piles->'1') + jsonb_array_length(dead_piles->'2')
    + jsonb_array_length(discard_pile),
    count(*) filter (where card->>'rank' = 'JOKER'),
    count(*) filter (where card->>'rank' = '2')
  into v_total_cards, v_jokers, v_twos
  from canastra_private.card_state cs
  cross join lateral (
    select value as card from jsonb_array_elements(cs.stock)
    union all select value from jsonb_array_elements(cs.hands->'1')
    union all select value from jsonb_array_elements(cs.hands->'2')
    union all select value from jsonb_array_elements(cs.dead_piles->'1')
    union all select value from jsonb_array_elements(cs.dead_piles->'2')
    union all select value from jsonb_array_elements(cs.discard_pile)
  ) cards
  where cs.game_id = v_game_deck
  group by stock, hands, dead_piles, discard_pile;

  if v_total_cards <> 108 or v_jokers <> 4 or v_twos <> 8 then
    raise exception 'Deck composition is incorrect: cards %, Jokers %, twos %', v_total_cards, v_jokers, v_twos;
  end if;
end;
$test$;
rollback;
