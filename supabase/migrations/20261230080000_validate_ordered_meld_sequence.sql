create or replace function public.canastra_is_valid_ordered_sequence(p_cards jsonb)
returns boolean
language plpgsql
immutable
set search_path to ''
as $$
declare
  v_total integer;
  v_two_count integer;
  v_mask integer;
  v_two_pos integer;
  v_natural integer;
  v_wild integer;
  v_suit text;
  v_ace integer;
  v_start integer;
  v_rank_value integer;
  v_expected integer;
  v_valid boolean;
  v_card jsonb;
  v_ord bigint;
  v_is_wild boolean;
  v_card_suit text;
begin
  if jsonb_typeof(coalesce(p_cards, 'null'::jsonb)) <> 'array' then return false; end if;
  v_total := jsonb_array_length(p_cards);
  if v_total < 3 or v_total > 13 then return false; end if;

  select count(*) into v_two_count
  from jsonb_array_elements(p_cards) c
  where c->>'rank' = '2' and coalesce(c->>'wild', 'false') = 'true';

  for v_mask in 0..((1 << v_two_count) - 1) loop
    v_two_pos := 0;
    v_natural := 0;
    v_wild := 0;
    v_suit := null;
    v_valid := true;

    for v_card, v_ord in
      select c, ord
      from jsonb_array_elements(p_cards) with ordinality as t(c, ord)
      order by ord
    loop
      v_is_wild := coalesce(v_card->>'wild', 'false') = 'true';
      if v_card->>'rank' = '2' and v_is_wild then
        v_two_pos := v_two_pos + 1;
        if (v_mask & (1 << (v_two_pos - 1))) <> 0 then
          v_is_wild := false;
        end if;
      end if;

      if v_is_wild then
        v_wild := v_wild + 1;
      else
        v_natural := v_natural + 1;
        v_card_suit := v_card->>'suit';
        if v_suit is null then
          v_suit := v_card_suit;
        elsif v_suit is distinct from v_card_suit then
          v_valid := false;
          exit;
        end if;
      end if;
    end loop;

    if not v_valid or v_natural < 2 or v_wild > 3 or v_wild > v_natural then
      continue;
    end if;

    foreach v_ace in array array[1, 14] loop
      for v_start in 1..(14 - v_total + 1) loop
        v_valid := true;
        v_two_pos := 0;

        for v_card, v_ord in
          select c, ord
          from jsonb_array_elements(p_cards) with ordinality as t(c, ord)
          order by ord
        loop
          v_is_wild := coalesce(v_card->>'wild', 'false') = 'true';
          if v_card->>'rank' = '2' and v_is_wild then
            v_two_pos := v_two_pos + 1;
            if (v_mask & (1 << (v_two_pos - 1))) <> 0 then
              v_is_wild := false;
            end if;
          end if;

          if not v_is_wild then
            v_rank_value := case v_card->>'rank'
              when 'A' then v_ace
              when '2' then 2
              when '3' then 3
              when '4' then 4
              when '5' then 5
              when '6' then 6
              when '7' then 7
              when '8' then 8
              when '9' then 9
              when '10' then 10
              when 'J' then 11
              when 'Q' then 12
              when 'K' then 13
              else null
            end;
            v_expected := v_start + v_ord::integer - 1;
            if v_rank_value is null or v_rank_value <> v_expected then
              v_valid := false;
              exit;
            end if;
          end if;
        end loop;

        if v_valid then return true; end if;
      end loop;
    end loop;
  end loop;

  return false;
end;
$$;

grant execute on function public.canastra_is_valid_ordered_sequence(jsonb) to anon, authenticated;