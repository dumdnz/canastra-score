-- Regression checks for the Canastra scoring function.
-- Run with: psql -v ON_ERROR_STOP=1 -f supabase/tests/canastra_scoring.sql
do $$
declare
  v_score integer;
begin
  v_score := public.canastra_score_cards(
    '[{"id":"red-meld","cards":[{"id":"red-1","rank":"3","suit":"hearts","wild":false}]}]'::jsonb,
    '[]'::jsonb, true, false
  );
  if v_score <> 100 then
    raise exception 'Red three in meld: expected 100, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[]'::jsonb,
    '[{"id":"red-hand","rank":"3","suit":"diamonds","wild":false}]'::jsonb,
    true, false
  );
  if v_score <> -100 then
    raise exception 'Red three in hand: expected -100, received %', v_score;
  end if;

  v_score := public.canastra_score_cards(
    '[{"id":"clean","cards":[
      {"id":"a","rank":"8","suit":"clubs","wild":false},
      {"id":"b","rank":"8","suit":"diamonds","wild":false},
      {"id":"c","rank":"8","suit":"hearts","wild":false},
      {"id":"d","rank":"8","suit":"spades","wild":false},
      {"id":"e","rank":"9","suit":"clubs","wild":false},
      {"id":"f","rank":"9","suit":"diamonds","wild":false},
      {"id":"g","rank":"9","suit":"hearts","wild":false}
    ]}]'::jsonb,
    '[]'::jsonb, true, true
  );
  if v_score <> 670 then
    raise exception 'Clean canasta and going out: expected 670, received %', v_score;
  end if;
end
$$;
