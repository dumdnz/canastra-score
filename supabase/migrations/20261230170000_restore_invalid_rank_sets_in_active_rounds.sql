-- Remove legacy rank-set melds from active rounds and return every card to its owner's hand.
-- This enforces the agreed same-suit-sequences-only rules without discarding cards.
do $migration$
declare
  v_row record;
  v_player text;
  v_other_player text;
  v_meld jsonb;
  v_player_melds jsonb;
  v_kept_melds jsonb;
  v_return_cards jsonb;
  v_melds jsonb;
  v_hands jsonb;
  v_safe boolean;
  v_returned integer;
  v_updated integer := 0;
begin
  for v_row in
    select cs.*
    from canastra_private.card_state cs
    where cs.status = 'playing'
      and exists (
        select 1
        from jsonb_array_elements(
          coalesce(cs.melds->'1', '[]'::jsonb) ||
          coalesce(cs.melds->'2', '[]'::jsonb)
        ) m
        where not public.canastra_is_valid_sequence(coalesce(m->'cards','[]'::jsonb))
          and jsonb_array_length(coalesce(m->'cards','[]'::jsonb)) >= 3
          and (
            select count(distinct c->>'rank')
            from jsonb_array_elements(coalesce(m->'cards','[]'::jsonb)) c
          ) = 1
      )
      and not exists (
        select 1
        from jsonb_array_elements(
          coalesce(cs.melds->'1', '[]'::jsonb) ||
          coalesce(cs.melds->'2', '[]'::jsonb)
        ) m
        where not public.canastra_is_valid_sequence(coalesce(m->'cards','[]'::jsonb))
          and not (
            jsonb_array_length(coalesce(m->'cards','[]'::jsonb)) >= 3
            and (
              select count(distinct c->>'rank')
              from jsonb_array_elements(coalesce(m->'cards','[]'::jsonb)) c
            ) = 1
          )
      )
    for update
  loop
    v_melds := coalesce(v_row.melds, '{}'::jsonb);
    v_hands := coalesce(v_row.hands, '{}'::jsonb);
    v_safe := true;
    v_returned := 0;

    foreach v_player in array array['1', '2'] loop
      v_other_player := case when v_player = '1' then '2' else '1' end;
      v_player_melds := coalesce(v_melds->v_player, '[]'::jsonb);
      v_kept_melds := '[]'::jsonb;
      v_return_cards := '[]'::jsonb;

      for v_meld in select value from jsonb_array_elements(v_player_melds) loop
        if not public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb))
           and jsonb_array_length(coalesce(v_meld->'cards','[]'::jsonb)) >= 3
           and (
             select count(distinct c->>'rank')
             from jsonb_array_elements(coalesce(v_meld->'cards','[]'::jsonb)) c
           ) = 1 then
          v_return_cards := v_return_cards || coalesce(v_meld->'cards','[]'::jsonb);
        else
          v_kept_melds := v_kept_melds || jsonb_build_array(v_meld);
        end if;
      end loop;

      if jsonb_array_length(v_return_cards) > 0 then
        if exists (
          select 1
          from jsonb_array_elements(v_return_cards) returned
          where
            exists (select 1 from jsonb_array_elements(coalesce(v_hands->'1','[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (select 1 from jsonb_array_elements(coalesce(v_hands->'2','[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (select 1 from jsonb_array_elements(coalesce(v_row.stock,'[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (select 1 from jsonb_array_elements(coalesce(v_row.discard_pile,'[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (select 1 from jsonb_array_elements(coalesce(v_row.dead_piles->'1','[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (select 1 from jsonb_array_elements(coalesce(v_row.dead_piles->'2','[]'::jsonb)) c where c->>'id'=returned->>'id')
            or exists (
              select 1 from jsonb_array_elements(v_kept_melds) m
              cross join lateral jsonb_array_elements(coalesce(m->'cards','[]'::jsonb)) c
              where c->>'id'=returned->>'id'
            )
            or exists (
              select 1 from jsonb_array_elements(coalesce(v_melds->v_other_player,'[]'::jsonb)) m
              cross join lateral jsonb_array_elements(coalesce(m->'cards','[]'::jsonb)) c
              where c->>'id'=returned->>'id'
            )
        ) then
          v_safe := false;
          exit;
        end if;

        v_hands := jsonb_set(
          v_hands,
          array[v_player],
          coalesce(v_hands->v_player, '[]'::jsonb) || v_return_cards,
          true
        );
        v_melds := jsonb_set(v_melds, array[v_player], v_kept_melds, true);
        v_returned := v_returned + jsonb_array_length(v_return_cards);
      end if;
    end loop;

    if v_safe and v_returned > 0 then
      update canastra_private.card_state
      set hands = v_hands, melds = v_melds, updated_at = now()
      where game_id = v_row.game_id;

      perform realtime.send(
        jsonb_build_object('changed_at', now()),
        'game_updated',
        'canastra:' || v_row.game_id::text,
        false
      );
      v_updated := v_updated + 1;
    end if;
  end loop;

  raise notice 'Active rounds migrated from legacy rank-set melds: %', v_updated;
end;
$migration$;
