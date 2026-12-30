begin;
do $test$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'mixed-two-' || gen_random_uuid()::text;
  v_hash text;
  v_cards jsonb;
  v_sorted jsonb;
  v_natural_twos integer;
  v_wild_twos integer;
  v_score integer;
begin
  v_cards := jsonb_build_array(
    jsonb_build_object('id','two-wild','rank','2','suit','hearts','wild',true),
    jsonb_build_object('id','five','rank','5','suit','hearts','wild',false),
    jsonb_build_object('id','three','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','six','rank','6','suit','hearts','wild',false),
    jsonb_build_object('id','two-natural','rank','2','suit','hearts','wild',true),
    jsonb_build_object('id','four','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','seven','rank','7','suit','hearts','wild',false),
    jsonb_build_object('id','eight','rank','8','suit','hearts','wild',false)
  );

  v_sorted := public.canastra_sort_sequence_cards(v_cards);
  if v_sorted is null then
    raise exception 'A sequence with one natural two and one wild two was rejected';
  end if;

  select
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='natural' and c->>'wild'='false'),
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='wild' and c->>'wild'='true')
  into v_natural_twos, v_wild_twos
  from jsonb_array_elements(v_sorted) c;

  if v_natural_twos <> 1 or v_wild_twos <> 1 then
    raise exception 'Mixed two interpretation was not preserved (natural %, wild %)', v_natural_twos, v_wild_twos;
  end if;

  v_score := public.canastra_score_cards(
    jsonb_build_array(jsonb_build_object('id','mixed-two-meld','cards',v_cards)),
    '[]'::jsonb, true, false
  );
  if v_score <> 155 then
    raise exception 'Mixed two canasta should be dirty (expected 155, got %)', v_score;
  end if;

  v_hash := encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex');
  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash, target_score
  ) values (
    v_game,
    encode(extensions.digest(convert_to(v_game::text, 'UTF8'), 'sha256'), 'hex'),
    'Mixed 1', 'Mixed 2', v_hash, repeat('f', 64), 3000
  );
  insert into canastra_private.card_state(game_id,status,turn_player,phase,hands,melds)
  values (
    v_game, 'playing', 1, 'draw',
    '{"1":[],"2":[]}'::jsonb,
    jsonb_build_object('1',jsonb_build_array(jsonb_build_object(
      'id','mixed-two-meld','rank','SEQUENCE','suit','hearts','cards',v_cards
    )), '2','[]'::jsonb)
  );

  select value->'cards' into v_sorted
  from canastra_private.card_state cs,
       jsonb_array_elements(cs.melds->'1') value
  where cs.game_id = v_game;

  select
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='natural' and c->>'wild'='false'),
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='wild' and c->>'wild'='true')
  into v_natural_twos, v_wild_twos
  from jsonb_array_elements(v_sorted) c;
  if v_natural_twos <> 1 or v_wild_twos <> 1 then
    raise exception 'The card_state trigger did not persist mixed two interpretation';
  end if;
end;
$test$;
rollback;
