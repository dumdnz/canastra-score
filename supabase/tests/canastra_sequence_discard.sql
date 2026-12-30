-- Exhaustive regression coverage for same-suit sequences and discard pickup.
-- Run with: psql -v ON_ERROR_STOP=1 -f supabase/tests/canastra_sequence_discard.sql

do $test$
declare
  v_failed integer;
  v_total integer;
  v_suit text;
  v_hand jsonb;
  v_discard jsonb;
  v_melds jsonb;
begin
  -- Exhaustively compare every natural-rank subset (A, 4-K), 0-3 wildcards,
  -- both ace interpretations, and all four suits against the interval rule.
  with recursive ranks(v) as (
    values (1),(4),(5),(6),(7),(8),(9),(10),(11),(12),(13)
  ), subsets(vals,last_v) as (
    select array[]::int[],0
    union all
    select s.vals||r.v,r.v from subsets s join ranks r on r.v>s.last_v
    where cardinality(s.vals)<11
  ), suits(s) as (values('clubs'),('diamonds'),('hearts'),('spades')),
  variants as (
    select vals,w,s from subsets cross join generate_series(0,3) w cross join suits
    where cardinality(vals)>=2 and cardinality(vals)+w between 3 and 13 and w<=cardinality(vals)
  ), payloads as (
    select vals,w,s,
      (select jsonb_agg(jsonb_build_object('id','n'||x,'rank',
        case x when 1 then 'A' when 11 then 'J' when 12 then 'Q' when 13 then 'K' else x::text end,
        'suit',s,'wild',false)) from unnest(vals) x)
      || coalesce((select jsonb_agg(jsonb_build_object('id','w'||g,'rank','JOKER','suit','joker','wild',true))
                   from generate_series(1,w) g),'[]'::jsonb) cards
    from variants
  ), expected as (
    select p.*,
      ((select max(case when x=1 then 14 else x end)-min(case when x=1 then 14 else x end)
        from unnest(vals) x)<cardinality(vals)+w
       or (select max(x)-min(x) from unnest(vals) x)<cardinality(vals)+w) exp
    from payloads p
  ), checked as (
    select *, public.canastra_is_valid_sequence(cards) actual from expected
  )
  select count(*),count(*) filter(where actual is distinct from exp)
    into v_total,v_failed from checked;
  if v_failed<>0 then
    raise exception 'Sequence exhaustive test failed: % mismatches in % cases',v_failed,v_total;
  end if;

  -- The reported hand: J-Q-wild-A of the same suit, topped by 10.
  foreach v_suit in array array['clubs','diamonds','hearts','spades'] loop
    v_hand:='[]'::jsonb;
    v_melds:=jsonb_build_array(jsonb_build_object('id','own-meld','cards',jsonb_build_array(
      jsonb_build_object('id','j','rank','J','suit',v_suit,'wild',false),
      jsonb_build_object('id','q','rank','Q','suit',v_suit,'wild',false),
      jsonb_build_object('id','joker','rank','JOKER','suit','joker','wild',true),
      jsonb_build_object('id','a','rank','A','suit',v_suit,'wild',false)
    )));
    v_discard:=jsonb_build_array(jsonb_build_object('id','ten','rank','10','suit',v_suit,'wild',false));
    if not public.canastra_can_take_discard(v_hand,v_discard,v_melds) then
      raise exception 'Reported J-Q-wild-A + 10 pickup failed for suit %',v_suit;
    end if;

    -- A wild card buried anywhere in the discard pile freezes it:
    -- an existing meld alone must not unlock it.
    v_discard:=jsonb_build_array(
      jsonb_build_object('id','buried-joker','rank','JOKER','suit','joker','wild',true),
      jsonb_build_object('id','ten','rank','10','suit',v_suit,'wild',false)
    );
    if public.canastra_can_take_discard(v_hand,v_discard,v_melds) then
      raise exception 'Frozen discard pile incorrectly allowed meld-only pickup for suit %',v_suit;
    end if;

    -- Frozen pile can be taken with two natural cards that form a sequence with top.
    v_hand:=jsonb_build_array(
      jsonb_build_object('id','8','rank','8','suit',v_suit,'wild',false),
      jsonb_build_object('id','9','rank','9','suit',v_suit,'wild',false)
    );
    if not public.canastra_can_take_discard(v_hand,v_discard,'[]'::jsonb) then
      raise exception 'Frozen pile rejected two natural sequence cards for suit %',v_suit;
    end if;

    -- A frozen pile can still be taken when the top and hand cards form a valid sequence.
    v_hand:=jsonb_build_array(
      jsonb_build_object('id','9','rank','9','suit',v_suit,'wild',false),
      jsonb_build_object('id','wild','rank','JOKER','suit','joker','wild',true)
    );
    if not public.canastra_can_take_discard(v_hand,v_discard,'[]'::jsonb) then
      raise exception 'Frozen pile rejected a valid hand sequence with a natural card and wildcard for suit %',v_suit;
    end if;
  end loop;

  -- Non-frozen pickup alternatives and forbidden tops.
  if not public.canastra_can_take_discard(
    jsonb_build_array(
      jsonb_build_object('id','8','rank','8','suit','hearts','wild',false),
      jsonb_build_object('id','9','rank','9','suit','hearts','wild',false)
    ),
    jsonb_build_array(jsonb_build_object('id','10','rank','10','suit','hearts','wild',false)),
    '[]'::jsonb
  ) then raise exception 'Natural pair pickup failed'; end if;

  if not public.canastra_can_take_discard(
    jsonb_build_array(
      jsonb_build_object('id','9','rank','9','suit','hearts','wild',false),
      jsonb_build_object('id','joker','rank','JOKER','suit','joker','wild',true)
    ),
    jsonb_build_array(jsonb_build_object('id','10','rank','10','suit','hearts','wild',false)),
    '[]'::jsonb
  ) then raise exception 'Natural + wildcard pickup failed on non-frozen pile'; end if;

  if public.canastra_can_take_discard('[]'::jsonb,
    jsonb_build_array(jsonb_build_object('id','joker','rank','JOKER','suit','joker','wild',true)),
    '[]'::jsonb) then raise exception 'Joker top was incorrectly accepted'; end if;

  if public.canastra_can_take_discard('[]'::jsonb,
    jsonb_build_array(jsonb_build_object('id','three','rank','3','suit','hearts','wild',false)),
    '[]'::jsonb) then raise exception 'Red three top was incorrectly accepted'; end if;

  if public.canastra_can_take_discard('[]'::jsonb,
    jsonb_build_array(jsonb_build_object('id','ten','rank','10','suit','spades','wild',false)),
    jsonb_build_array(jsonb_build_object('id','opponent-meld','cards',jsonb_build_array(
      jsonb_build_object('id','j','rank','J','suit','hearts','wild',false),
      jsonb_build_object('id','q','rank','Q','suit','hearts','wild',false),
      jsonb_build_object('id','joker','rank','JOKER','suit','joker','wild',true),
      jsonb_build_object('id','a','rank','A','suit','hearts','wild',false)
    )))
  ) then raise exception 'Opponent meld incorrectly unlocked discard pile'; end if;
end;
$test$;
