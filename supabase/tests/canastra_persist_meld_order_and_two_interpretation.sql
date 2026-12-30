begin;
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token_one text := 'meld-order-one-' || gen_random_uuid()::text;
  v_token_two text := 'meld-order-two-' || gen_random_uuid()::text;
  v_hash_one text;
  v_hash_two text;
  v_melds jsonb;
  v_cards jsonb;
  v_state jsonb;
  v_score integer;
  v_dirty_cards jsonb;
  v_bad_order_rejected boolean := false;
begin
  v_hash_one := encode(extensions.digest(convert_to(v_token_one, 'UTF8'), 'sha256'), 'hex');
  v_hash_two := encode(extensions.digest(convert_to(v_token_two, 'UTF8'), 'sha256'), 'hex');

  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game,
    encode(extensions.digest(convert_to(v_game::text, 'UTF8'), 'sha256'), 'hex'),
    'Teste 1', 'Teste 2', v_hash_one, v_hash_two, 3000
  );

  v_cards := jsonb_build_array(
    jsonb_build_object('id','n2','rank','2','suit','hearts','wild',true),
    jsonb_build_object('id','n3','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','n4','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','n5','rank','5','suit','hearts','wild',false),
    jsonb_build_object('id','n6','rank','6','suit','hearts','wild',false),
    jsonb_build_object('id','n7','rank','7','suit','hearts','wild',false),
    jsonb_build_object('id','n8','rank','8','suit','hearts','wild',false)
  );
  v_melds := jsonb_build_array(
    jsonb_build_object('id','natural-two-meld','rank','SEQUENCE','suit','hearts','cards',v_cards),
    jsonb_build_object('id','wild-order-meld','rank','SEQUENCE','suit','clubs','cards',jsonb_build_array(
      jsonb_build_object('id','c4','rank','4','suit','clubs','wild',false),
      jsonb_build_object('id','c5','rank','5','suit','clubs','wild',false),
      jsonb_build_object('id','c6','rank','6','suit','clubs','wild',false),
      jsonb_build_object('id','joker','rank','JOKER','suit','joker','wild',true)
    ))
  );

  insert into canastra_private.card_state(
    game_id, status, turn_player, phase, hands, melds, dead_taken
  ) values (
    v_game, 'playing', 1, 'draw',
    jsonb_build_object('1','[]'::jsonb,'2','[]'::jsonb),
    jsonb_build_object('1',v_melds,'2','[]'::jsonb),
    '{"1":true,"2":true}'::jsonb
  );

  select value->'cards' into v_cards
  from canastra_private.card_state cs,
       jsonb_array_elements(cs.melds->'1') value
  where cs.game_id = v_game and value->>'id' = 'natural-two-meld';
  if v_cards->0->>'wild' <> 'false' then
    raise exception 'A two that completes 2-3-4 must be persisted as natural';
  end if;

  v_score := public.canastra_score_cards(
    jsonb_build_array(jsonb_build_object('id','clean','cards',v_cards)),
    '[]'::jsonb, true, false
  );
  if v_score <> 245 then
    raise exception 'Natural two should preserve clean canasta scoring (expected 245, got %)', v_score;
  end if;

  v_dirty_cards := jsonb_build_array(
    jsonb_build_object('id','w4','rank','4','suit','spades','wild',false),
    jsonb_build_object('id','w5','rank','5','suit','spades','wild',false),
    jsonb_build_object('id','w6','rank','6','suit','spades','wild',false),
    jsonb_build_object('id','w7','rank','7','suit','spades','wild',false),
    jsonb_build_object('id','w8','rank','8','suit','spades','wild',false),
    jsonb_build_object('id','w9','rank','9','suit','spades','wild',false),
    jsonb_build_object('id','w2','rank','2','suit','spades','wild',true)
  );
  v_score := public.canastra_score_cards(
    jsonb_build_array(jsonb_build_object('id','dirty','cards',v_dirty_cards)),
    '[]'::jsonb, true, false
  );
  if v_score <> 150 then
    raise exception 'A two that must remain wild should score as dirty (expected 150, got %)', v_score;
  end if;

  v_state := public.canastra_reorder_meld(
    v_game, v_token_one, 'wild-order-meld', '["joker","c4","c5","c6"]'::jsonb
  );
  if v_state->'my_melds'->1->>'ordered' <> 'true'
     or v_state->'my_melds'->1->'cards'->0->>'id' <> 'joker' then
    raise exception 'Manual order was not returned in the persisted state';
  end if;

  v_state := public.canastra_get_card_state(v_game, v_token_two);
  if v_state->'opponent_melds'->1->>'ordered' <> 'true'
     or v_state->'opponent_melds'->1->'cards'->0->>'id' <> 'joker' then
    raise exception 'Manual order was not synchronized to the other player';
  end if;

  begin
    perform public.canastra_reorder_meld(
      v_game, v_token_one, 'wild-order-meld', '["c4","c6","c5","joker"]'::jsonb
    );
    raise exception 'Invalid manual order was accepted';
  exception when others then
    if sqlerrm = 'Invalid manual order was accepted' then raise; end if;
    if position('ordem precisa respeitar' in lower(sqlerrm)) = 0 then raise; end if;
    v_bad_order_rejected := true;
  end;

  if not v_bad_order_rejected then
    raise exception 'Invalid manual order was not rejected';
  end if;

  v_state := public.canastra_get_card_state(v_game, v_token_one);
  if v_state->'my_melds'->1->'cards'->0->>'id' <> 'joker' then
    raise exception 'Rejected order changed the persisted sequence';
  end if;

  update canastra_private.card_state
  set phase = 'discard',
      hands = jsonb_build_object('1', jsonb_build_array(
        jsonb_build_object('id','c3','rank','3','suit','clubs','wild',false),
        jsonb_build_object('id','spare','rank','9','suit','diamonds','wild',false)
      ), '2', '[]'::jsonb)
  where game_id = v_game;

  v_state := public.canastra_add_to_meld(v_game, v_token_one, 'wild-order-meld', '["c3"]'::jsonb);
  if coalesce((v_state->'my_melds'->1->>'ordered')::boolean, false) then
    raise exception 'Appending a card in a non-sequential position kept a stale manual order';
  end if;
end;
$test$;
rollback;
