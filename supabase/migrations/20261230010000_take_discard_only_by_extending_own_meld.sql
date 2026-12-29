-- The discard pile can only be taken by extending one of the current
-- player's own table sequences with its top card. The hand is never used
-- to justify taking the pile.
create or replace function public.canastra_can_take_discard(
  p_hand jsonb,
  p_discard jsonb,
  p_melds jsonb
)
returns boolean
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_top jsonb;
  v_meld jsonb;
begin
  if jsonb_typeof(coalesce(p_discard, '[]'::jsonb)) <> 'array'
     or jsonb_array_length(coalesce(p_discard, '[]'::jsonb)) = 0 then
    return false;
  end if;

  v_top := p_discard->(jsonb_array_length(p_discard) - 1);

  if coalesce(v_top->>'wild', 'false') = 'true'
     or v_top->>'rank' in ('3', 'JOKER') then
    return false;
  end if;

  for v_meld in
    select value
    from jsonb_array_elements(coalesce(p_melds, '[]'::jsonb))
  loop
    if public.canastra_is_valid_sequence(
      coalesce(v_meld->'cards', '[]'::jsonb) || jsonb_build_array(v_top)
    ) then
      return true;
    end if;
  end loop;

  return false;
end;
$function$;
