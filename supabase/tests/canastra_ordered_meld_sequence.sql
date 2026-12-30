do $$
begin
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"4","suit":"hearts","wild":false},{"rank":"5","suit":"hearts","wild":false},{"rank":"6","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Natural ascending sequence should be valid';
  end if;
  if public.canastra_is_valid_ordered_sequence('[{"rank":"6","suit":"hearts","wild":false},{"rank":"4","suit":"hearts","wild":false},{"rank":"5","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Out-of-order natural cards should be rejected';
  end if;
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"4","suit":"hearts","wild":false},{"rank":"JOKER","suit":"joker","wild":true},{"rank":"6","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Joker in a sequence gap should be valid';
  end if;
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"2","suit":"hearts","wild":true},{"rank":"3","suit":"hearts","wild":false},{"rank":"4","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Two as natural should be valid';
  end if;
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"3","suit":"hearts","wild":false},{"rank":"2","suit":"hearts","wild":true},{"rank":"5","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Two as wild should be valid';
  end if;
  if public.canastra_is_valid_ordered_sequence('[{"rank":"4","suit":"hearts","wild":false},{"rank":"5","suit":"clubs","wild":false},{"rank":"6","suit":"hearts","wild":false}]'::jsonb) then
    raise exception 'Mixed suits should be rejected';
  end if;
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"Q","suit":"spades","wild":false},{"rank":"K","suit":"spades","wild":false},{"rank":"A","suit":"spades","wild":false}]'::jsonb) then
    raise exception 'Ace high should be valid';
  end if;
  if not public.canastra_is_valid_ordered_sequence('[{"rank":"A","suit":"spades","wild":false},{"rank":"2","suit":"spades","wild":false},{"rank":"3","suit":"spades","wild":false}]'::jsonb) then
    raise exception 'Ace low should be valid';
  end if;
end;
$$;