-- Keep persisted manual ordering only while the stored card order remains valid.
create or replace function public.canastra_normalize_card_state_melds()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_player text;
  v_meld jsonb;
  v_cards jsonb;
  v_player_melds jsonb;
  v_normalized_melds jsonb;
  v_all_melds jsonb;
begin
  v_all_melds := coalesce(new.melds, '{}'::jsonb);

  foreach v_player in array array['1', '2'] loop
    v_player_melds := coalesce(v_all_melds->v_player, '[]'::jsonb);
    if jsonb_typeof(v_player_melds) = 'array' then
      v_normalized_melds := '[]'::jsonb;
      for v_meld in select value from jsonb_array_elements(v_player_melds) loop
        v_cards := public.canastra_normalize_sequence_cards(
          coalesce(v_meld->'cards', '[]'::jsonb)
        );
        v_meld := jsonb_set(v_meld, '{cards}', v_cards, true);

        -- Adding a card may make an old manually chosen order obsolete.
        -- Fall back to automatic sorting unless the stored order is still valid.
        if coalesce((v_meld->>'ordered')::boolean, false)
           and not public.canastra_is_valid_ordered_sequence(v_cards) then
          v_meld := v_meld - 'ordered';
        end if;

        v_normalized_melds := v_normalized_melds || jsonb_build_array(v_meld);
      end loop;
      v_all_melds := jsonb_set(v_all_melds, array[v_player], v_normalized_melds, true);
    end if;
  end loop;

  new.melds := v_all_melds;
  return new;
end;
$function$;
