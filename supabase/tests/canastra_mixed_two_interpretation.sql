begin;
do $test$
declare
  v_cards jsonb;
  v_sorted jsonb;
  v_natural_twos integer;
  v_wild_twos integer;
  v_score integer;
begin
  v_cards := jsonb_build_array(
    jsonb_build_object('id','two-wild','rank','2','suit','hearts','wild',true),
    jsonb_build_object('id','five','rank','5','suit','hearts','wild',false),
    jsonb_build_object('id','three','rank','3','suit','hearts','wild',false),
    jsonb_build_object('id','six','rank','6','suit','hearts','wild',false),
    jsonb_build_object('id','two-natural','rank','2','suit','hearts','wild',true),
    jsonb_build_object('id','four','rank','4','suit','hearts','wild',false),
    jsonb_build_object('id','seven','rank','7','suit','hearts','wild',false),
    jsonb_build_object('id','eight','rank','8','suit','hearts','wild',false)
  );

  v_sorted := public.canastra_sort_sequence_cards(v_cards);
  if v_sorted is null then
    raise exception 'A sequence with one natural two and one wild two was rejected';
  end if;

  select
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='natural' and c->>'wild'='false'),
    count(*) filter (where c->>'rank'='2' and c->>'interpretation'='wild' and c->>'wild'='true')
  into v_natural_twos, v_wild_twos
  from jsonb_array_elements(v_sorted) c;

  if v_natural_twos <> 1 or v_wild_twos <> 1 then
    raise exception 'Mixed two interpretation was not preserved (natural %, wild %)', v_natural_twos, v_wild_twos;
  end if;

  v_score := public.canastra_score_cards(
    jsonb_build_array(jsonb_build_object('id','mixed-two-meld','cards',v_cards)),
    '[]'::jsonb, true, false
  );
  if v_score <> 155 then
    raise exception 'Mixed two canasta should be dirty (expected 155, got %)', v_score;
  end if;
end;
$test$;
rollback;
