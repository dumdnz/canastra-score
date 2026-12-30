begin;

do $$
declare
  v_hand jsonb;
  v_discard jsonb;
  v_melds jsonb;
begin
  -- Top card extends the player's own sequence: allowed.
  v_hand := '[]'::jsonb;
  v_discard := '[{"id":"d10","rank":"10","suit":"hearts","wild":false}]'::jsonb;
  v_melds := '[{"id":"m1","rank":"SEQUENCE","cards":[
    {"id":"j","rank":"J","suit":"hearts","wild":false},
    {"id":"q","rank":"Q","suit":"hearts","wild":false},
    {"id":"joker","rank":"JOKER","suit":"hearts","wild":true},
    {"id":"a","rank":"A","suit":"hearts","wild":false}
  ]}]'::jsonb;
  if not public.canastra_can_take_discard(v_hand, v_discard, v_melds) then
    raise exception 'FAIL: top card should extend own meld';
  end if;

  -- A valid sequence formed with the top card and cards from hand allows taking the pile.
  v_hand := '[
    {"id":"8","rank":"8","suit":"clubs","wild":false},
    {"id":"9","rank":"9","suit":"clubs","wild":false}
  ]'::jsonb;
  v_discard := '[{"id":"10","rank":"10","suit":"clubs","wild":false}]'::jsonb;
  v_melds := '[]'::jsonb;
  if not public.canastra_can_take_discard(v_hand, v_discard, v_melds) then
    raise exception 'FAIL: hand-formed sequence should allow taking the pile';
  end if;

  -- Opponent sequences are never passed as own melds; unrelated own meld fails.
  v_hand := '[]'::jsonb;
  v_discard := '[{"id":"10","rank":"10","suit":"hearts","wild":false}]'::jsonb;
  v_melds := '[{"id":"m2","rank":"SEQUENCE","cards":[
    {"id":"8c","rank":"8","suit":"clubs","wild":false},
    {"id":"9c","rank":"9","suit":"clubs","wild":false},
    {"id":"10c","rank":"10","suit":"clubs","wild":false}
  ]}]'::jsonb;
  if public.canastra_can_take_discard(v_hand, v_discard, v_melds) then
    raise exception 'FAIL: unrelated suit must not allow taking the pile';
  end if;

  -- A wild card deeper in the discard pile does not change the meld check.
  v_discard := '[
    {"id":"wild-below","rank":"JOKER","suit":"spades","wild":true},
    {"id":"10h","rank":"10","suit":"hearts","wild":false}
  ]'::jsonb;
  if public.canastra_can_take_discard(v_hand, v_discard, v_melds || '[{"id":"m3","rank":"SEQUENCE","cards":[
    {"id":"jh","rank":"J","suit":"hearts","wild":false},
    {"id":"qh","rank":"Q","suit":"hearts","wild":false},
    {"id":"kh","rank":"K","suit":"hearts","wild":false}
  ]}]'::jsonb) then
    raise exception 'FAIL: buried wild card should freeze meld-only pickup';
  end if;

  -- Wild / red three on top are never eligible.
  v_discard := '[{"id":"joker-top","rank":"JOKER","suit":"spades","wild":true}]'::jsonb;
  if public.canastra_can_take_discard(v_hand, v_discard, v_melds) then
    raise exception 'FAIL: wild top card must not allow taking the pile';
  end if;
end;
$$;

rollback;
