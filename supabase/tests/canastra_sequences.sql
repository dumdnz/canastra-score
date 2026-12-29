-- Regression tests for traditional Canastra sequences.
BEGIN;
DO $test$
DECLARE
  v_game uuid := gen_random_uuid();
  v_token text := 'sequence-regression-token';
  v_hash text;
  v_state jsonb;
  v_meld_id text;
  v_meld_count integer;
  v_cards jsonb;
BEGIN
  IF NOT public.canastra_is_valid_sequence(jsonb_build_array(
    '{"id":"a","rank":"4","suit":"spades","wild":false}'::jsonb,
    '{"id":"b","rank":"5","suit":"spades","wild":false}'::jsonb,
    '{"id":"c","rank":"6","suit":"spades","wild":false}'::jsonb
  )) THEN RAISE EXCEPTION '4-5-6 of spades should be a valid sequence'; END IF;

  IF public.canastra_is_valid_sequence(jsonb_build_array(
    '{"id":"a","rank":"K","suit":"spades","wild":false}'::jsonb,
    '{"id":"b","rank":"K","suit":"hearts","wild":false}'::jsonb,
    '{"id":"c","rank":"K","suit":"clubs","wild":false}'::jsonb
  )) THEN RAISE EXCEPTION 'Same-rank cards must not form a sequence'; END IF;

  IF NOT public.canastra_is_valid_sequence(jsonb_build_array(
    '{"id":"a","rank":"4","suit":"spades","wild":false}'::jsonb,
    '{"id":"b","rank":"6","suit":"spades","wild":false}'::jsonb,
    '{"id":"w","rank":"2","suit":"clubs","wild":true}'::jsonb
  )) THEN RAISE EXCEPTION 'A wild card should fill a missing sequence rank'; END IF;

  IF public.canastra_is_valid_sequence(jsonb_build_array(
    '{"id":"a","rank":"4","suit":"spades","wild":false}'::jsonb,
    '{"id":"b","rank":"7","suit":"spades","wild":false}'::jsonb,
    '{"id":"w","rank":"2","suit":"clubs","wild":true}'::jsonb
  )) THEN RAISE EXCEPTION 'One wild card must not fill two missing ranks'; END IF;

  IF public.canastra_is_valid_sequence(jsonb_build_array(
    '{"id":"a","rank":"4","suit":"spades","wild":false}'::jsonb,
    '{"id":"b","rank":"5","suit":"hearts","wild":false}'::jsonb,
    '{"id":"c","rank":"6","suit":"spades","wild":false}'::jsonb
  )) THEN RAISE EXCEPTION 'Mixed suits must not form a sequence'; END IF;

  IF NOT public.canastra_can_take_discard(
    '[{"id":"4","rank":"4","suit":"spades","wild":false},{"id":"6","rank":"6","suit":"spades","wild":false}]'::jsonb,
    '[{"id":"5","rank":"5","suit":"spades","wild":false}]'::jsonb,
    '[]'::jsonb
  ) THEN RAISE EXCEPTION 'A natural sequence should allow taking the discard pile'; END IF;

  v_hash:=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');
  INSERT INTO canastra_private.games(id,invite_code_hash,player_one_name,player_two_name,player_one_token_hash,player_two_token_hash,target_score)
  VALUES(v_game,encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),'Sequência 1','Sequência 2',v_hash,repeat('f',64),3000);

  v_cards:=jsonb_build_array(
    jsonb_build_object('id','s4','rank','4','suit','spades','wild',false),
    jsonb_build_object('id','s5','rank','5','suit','spades','wild',false),
    jsonb_build_object('id','s6','rank','6','suit','spades','wild',false),
    jsonb_build_object('id','s7','rank','7','suit','spades','wild',false),
    jsonb_build_object('id','discard-me','rank','Q','suit','hearts','wild',false)
  );
  INSERT INTO canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
  VALUES(v_game,'playing',1,'discard','[]'::jsonb,jsonb_build_object('1',v_cards,'2','[]'::jsonb),
    jsonb_build_object('1','[]'::jsonb,'2','[]'::jsonb));

  v_state:=public.canastra_card_action(v_game,v_token,'lay_meld','["s4","s5","s6"]'::jsonb);
  IF v_state->>'status'<>'playing' THEN RAISE EXCEPTION 'Sequence meld should be accepted'; END IF;
  SELECT value->>'id' INTO v_meld_id
  FROM canastra_private.card_state cs, jsonb_array_elements(cs.melds->'1') value
  WHERE cs.game_id=v_game;
  IF v_meld_id IS NULL THEN RAISE EXCEPTION 'Sequence meld was not stored'; END IF;

  v_state:=public.canastra_add_to_meld(v_game,v_token,v_meld_id,'["s7"]'::jsonb);
  SELECT jsonb_array_length(value->'cards') INTO v_meld_count
  FROM canastra_private.card_state cs, jsonb_array_elements(cs.melds->'1') value
  WHERE cs.game_id=v_game AND value->>'id'=v_meld_id;
  IF v_meld_count<>4 THEN RAISE EXCEPTION 'Adding the next sequential card should extend the meld'; END IF;

  BEGIN
    PERFORM public.canastra_add_to_meld(v_game,v_token,v_meld_id,'["discard-me"]'::jsonb);
    RAISE EXCEPTION 'A card of another suit/rank should not extend the sequence';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='A card of another suit/rank should not extend the sequence' THEN RAISE; END IF;
    IF position('sequência válida' in lower(SQLERRM))=0 THEN RAISE; END IF;
  END;
END;
$test$;
ROLLBACK;
