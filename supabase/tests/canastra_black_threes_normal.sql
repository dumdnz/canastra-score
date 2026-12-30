-- Regression: black threes are ordinary cards, not a special meld.
begin;

do $$
declare
  v_game uuid := gen_random_uuid();
  v_token text := 'black-three-regression-token';
  v_hash text;
  v_meld jsonb;
begin
  v_hash := encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex');

  insert into canastra_private.games(
    id, invite_code_hash, player_one_name, player_two_name,
    player_one_token_hash, player_two_token_hash
  ) values (
    v_game,
    encode(extensions.digest(convert_to(v_game::text,'UTF8'),'sha256'),'hex'),
    'Teste 1','Teste 2',v_hash,repeat('f',64)
  );

  insert into canastra_private.card_state(
    game_id,status,turn_player,phase,hands,dead_piles,melds
  ) values (
    v_game,'playing',1,'discard',
    '{"1":[],"2":[]}'::jsonb,
    '{"1":[],"2":[]}'::jsonb,
    '{"1":[],"2":[]}'::jsonb
  );

  v_meld := jsonb_build_array(jsonb_build_object(
    'id','invalid-black-threes',
    'cards',jsonb_build_array(
      jsonb_build_object('id','3c','rank','3','suit','clubs','wild',false),
      jsonb_build_object('id','3s','rank','3','suit','spades','wild',false),
      jsonb_build_object('id','3c2','rank','3','suit','clubs','wild',false)
    )
  ));

  begin
    update canastra_private.card_state
    set melds = jsonb_build_object('1',v_meld,'2','[]'::jsonb)
    where game_id = v_game;
    raise exception 'Black threes were incorrectly accepted as a meld';
  exception when others then
    if sqlerrm = 'Black threes were incorrectly accepted as a meld' then
      raise;
    end if;
    if position('três pretos não formam' in lower(sqlerrm)) = 0 then
      raise;
    end if;
  end;

  update canastra_private.card_state
  set melds = jsonb_build_object('1',jsonb_build_array(jsonb_build_object(
    'id','valid-sequence',
    'cards',jsonb_build_array(
      jsonb_build_object('id','3c','rank','3','suit','clubs','wild',false),
      jsonb_build_object('id','4c','rank','4','suit','clubs','wild',false),
      jsonb_build_object('id','5c','rank','5','suit','clubs','wild',false)
    )
  )),'2','[]'::jsonb)
  where game_id = v_game;

  delete from canastra_private.card_state where game_id = v_game;
  delete from canastra_private.games where id = v_game;
end;
$$;

rollback;
