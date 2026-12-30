-- Resolve each two independently so one meld can contain a natural two and a wild two.
create or replace function public.canastra_sort_sequence_cards(p_cards jsonb)
returns jsonb
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_total integer;
  v_two_count integer;
  v_mask integer;
  v_two_pos integer;
  v_ace integer;
  v_card jsonb;
  v_is_wild boolean;
  v_naturals jsonb;
  v_wilds jsonb;
  v_sorted_naturals jsonb;
  v_n integer;
  v_w integer;
  v_suit_count integer;
  v_rank integer;
  v_min integer;
  v_max integer;
  v_gaps integer;
  v_extra integer;
  v_pre integer;
  v_post integer;
  v_prev integer;
  v_idx integer;
  v_used integer;
  v_result jsonb;
  v_candidate jsonb;
begin
  if jsonb_typeof(coalesce(p_cards, 'null'::jsonb)) <> 'array' then
    return null;
  end if;

  v_total := jsonb_array_length(p_cards);
  if v_total < 3 or v_total > 13 then
    return null;
  end if;

  select count(*) into v_two_count
  from jsonb_array_elements(p_cards) c
  where c->>'rank' = '2' and coalesce(c->>'wild', 'false') = 'true';

  -- Try the greatest number of natural twos first, but evaluate each two
  -- independently instead of forcing every two in a meld to share one mode.
  for v_mask in reverse ((1 << v_two_count) - 1)..0 loop
    v_two_pos := 0;
    v_naturals := '[]'::jsonb;
    v_wilds := '[]'::jsonb;

    for v_card in select value from jsonb_array_elements(p_cards) loop
      v_is_wild := v_card->>'rank' = 'JOKER'
        or coalesce(v_card->>'wild', 'false') = 'true';

      if v_card->>'rank' = '2' and coalesce(v_card->>'wild', 'false') = 'true' then
        v_two_pos := v_two_pos + 1;
        if (v_mask & (1 << (v_two_pos - 1))) <> 0 then
          v_is_wild := false;
        end if;
      end if;

      if v_is_wild then
        v_card := jsonb_set(v_card, '{wild}', 'true'::jsonb, true);
        if v_card->>'rank' = '2' then
          v_card := jsonb_set(v_card, '{interpretation}', '"wild"'::jsonb, true);
        end if;
        v_wilds := v_wilds || jsonb_build_array(v_card);
      else
        v_card := jsonb_set(v_card, '{wild}', 'false'::jsonb, true);
        if v_card->>'rank' = '2' then
          v_card := jsonb_set(v_card, '{interpretation}', '"natural"'::jsonb, true);
        end if;
        v_naturals := v_naturals || jsonb_build_array(v_card);
      end if;
    end loop;

    v_n := jsonb_array_length(v_naturals);
    v_w := jsonb_array_length(v_wilds);
    if v_n < 2 or v_w > 3 or v_w > v_n then
      continue;
    end if;

    select count(distinct c->>'suit') into v_suit_count
    from jsonb_array_elements(v_naturals) c;
    if v_suit_count <> 1 then
      continue;
    end if;

    if exists (
      select 1
      from (
        select c->>'rank' as rank
        from jsonb_array_elements(v_naturals) c
      ) q
      group by rank
      having count(*) > 1
    ) then
      continue;
    end if;

    foreach v_ace in array array[1, 14] loop
      select coalesce(jsonb_agg(c order by
        case c->>'rank'
          when 'A' then v_ace when '2' then 2 when '3' then 3
          when '4' then 4 when '5' then 5 when '6' then 6
          when '7' then 7 when '8' then 8 when '9' then 9
          when '10' then 10 when 'J' then 11 when 'Q' then 12
          when 'K' then 13 else 99
        end
      ), '[]'::jsonb)
      into v_sorted_naturals
      from jsonb_array_elements(v_naturals) c;

      select
        min(case value->>'rank'
          when 'A' then v_ace when '2' then 2 when '3' then 3
          when '4' then 4 when '5' then 5 when '6' then 6
          when '7' then 7 when '8' then 8 when '9' then 9
          when '10' then 10 when 'J' then 11 when 'Q' then 12
          when 'K' then 13
        end),
        max(case value->>'rank'
          when 'A' then v_ace when '2' then 2 when '3' then 3
          when '4' then 4 when '5' then 5 when '6' then 6
          when '7' then 7 when '8' then 8 when '9' then 9
          when '10' then 10 when 'J' then 11 when 'Q' then 12
          when 'K' then 13
        end)
      into v_min, v_max
      from jsonb_array_elements(v_sorted_naturals);

      v_gaps := v_max - v_min + 1 - v_n;
      if v_gaps < 0 or v_gaps > v_w then
        continue;
      end if;

      v_extra := v_w - v_gaps;
      v_pre := least(v_extra, v_min - 1);
      v_post := v_extra - v_pre;
      if v_max + v_post > 14 then
        continue;
      end if;

      v_result := '[]'::jsonb;
      v_used := 0;

      for v_idx in 1..v_pre loop
        v_result := v_result || jsonb_build_array(v_wilds->v_used);
        v_used := v_used + 1;
      end loop;

      v_prev := null;
      for v_card in select value from jsonb_array_elements(v_sorted_naturals) loop
        v_rank := case v_card->>'rank'
          when 'A' then v_ace when '2' then 2 when '3' then 3
          when '4' then 4 when '5' then 5 when '6' then 6
          when '7' then 7 when '8' then 8 when '9' then 9
          when '10' then 10 when 'J' then 11 when 'Q' then 12
          when 'K' then 13
        end;

        if v_prev is not null then
          while v_prev + 1 < v_rank loop
            v_result := v_result || jsonb_build_array(v_wilds->v_used);
            v_used := v_used + 1;
            v_prev := v_prev + 1;
          end loop;
        end if;

        v_result := v_result || jsonb_build_array(v_card);
        v_prev := v_rank;
      end loop;

      while v_used < v_w loop
        v_result := v_result || jsonb_build_array(v_wilds->v_used);
        v_used := v_used + 1;
      end loop;

      v_candidate := public.canastra_resolve_ordered_sequence(v_result);
      if v_candidate is not null then
        return v_candidate;
      end if;
    end loop;
  end loop;

  return null;
end;
$function$;

-- Re-run the normalizer through the active trigger chain so existing melds
-- receive the same mixed-two interpretation as newly created melds.
update canastra_private.card_state
set melds = melds
where melds is not null;
