begin;
do $$
declare h jsonb; d jsonb; m jsonb;
begin
  d:=jsonb_build_array(jsonb_build_object('id','top-10h','rank','10','suit','hearts','wild',false));
  m:=jsonb_build_array(jsonb_build_object('id','meld-1','cards',jsonb_build_array(
    jsonb_build_object('id','jh','rank','J','suit','hearts','wild',false),
    jsonb_build_object('id','qh','rank','Q','suit','hearts','wild',false),
    jsonb_build_object('id','wild-1','rank','JOKER','suit','joker','wild',true),
    jsonb_build_object('id','ah','rank','A','suit','hearts','wild',false))));
  if not public.canastra_discard_extends_meld(d,m) then raise exception 'Expected existing meld extension'; end if;
  m:='[]'::jsonb;
  h:=jsonb_build_array(jsonb_build_object('id','8h','rank','8','suit','hearts','wild',false),
                       jsonb_build_object('id','9h','rank','9','suit','hearts','wild',false));
  d:=jsonb_build_array(jsonb_build_object('id','10h','rank','10','suit','hearts','wild',false));
  if public.canastra_discard_extends_meld(d,m) then raise exception 'Unexpected meld extension'; end if;
  if not public.canastra_hand_can_meld_discard(h,d) or not public.canastra_can_take_discard(h,d,m) then
    raise exception 'Expected hand fallback to permit pickup';
  end if;
  h:=jsonb_build_array(jsonb_build_object('id','8s','rank','8','suit','spades','wild',false),
                       jsonb_build_object('id','2s','rank','2','suit','spades','wild',true));
  d:=jsonb_build_array(jsonb_build_object('id','10s','rank','10','suit','spades','wild',false));
  if not public.canastra_hand_can_meld_discard(h,d) then raise exception 'Two should act as wild in hand sequence'; end if;
  h:=jsonb_build_array(jsonb_build_object('id','8c','rank','8','suit','clubs','wild',false),
                       jsonb_build_object('id','9c','rank','9','suit','clubs','wild',false),
                       jsonb_build_object('id','qh','rank','Q','suit','hearts','wild',false));
  d:=jsonb_build_array(jsonb_build_object('id','10h','rank','10','suit','hearts','wild',false));
  if public.canastra_hand_can_meld_discard(h,d) then raise exception 'Sequence must include discard top'; end if;
  h:=jsonb_build_array(jsonb_build_object('id','8h2','rank','8','suit','hearts','wild',false),
                       jsonb_build_object('id','Kc','rank','K','suit','clubs','wild',false));
  if public.canastra_can_take_discard(h,d,'[]'::jsonb) then raise exception 'Invalid pickup allowed'; end if;
  d:=jsonb_build_array(jsonb_build_object('id','top-joker','rank','JOKER','suit','joker','wild',true));
  if public.canastra_can_take_discard(h,d,'[]'::jsonb) then raise exception 'Wild top should remain unavailable'; end if;
end;
$$;

-- Exercise the state trigger independently of a live game row.
create temp table discard_meld_trigger_fixture (
  required_meld_card_id text,
  phase text,
  turn_player smallint,
  discard_pile jsonb,
  melds jsonb,
  hands jsonb
);
create trigger fixture_required_meld
before update on discard_meld_trigger_fixture
for each row execute function public.canastra_enforce_required_discard_meld();

insert into discard_meld_trigger_fixture values (
  null, 'draw', 1,
  jsonb_build_array(jsonb_build_object('id','top-10h','rank','10','suit','hearts','wild',false)),
  '{"1":[]}'::jsonb,
  jsonb_build_object('1',jsonb_build_array(
    jsonb_build_object('id','8h','rank','8','suit','hearts','wild',false),
    jsonb_build_object('id','9h','rank','9','suit','hearts','wild',false),
    jsonb_build_object('id','top-10h','rank','10','suit','hearts','wild',false)
  ))
);
update discard_meld_trigger_fixture set discard_pile='[]'::jsonb, phase='discard';
do $$
declare v_required text;
begin
  select required_meld_card_id into v_required from discard_meld_trigger_fixture;
  if v_required <> 'top-10h' then raise exception 'Taking the pile must mark its top card as mandatory'; end if;

  begin
    update discard_meld_trigger_fixture set discard_pile=jsonb_build_array(jsonb_build_object('id','other','rank','4','suit','clubs','wild',false));
    raise exception 'Discard should have been blocked while mandatory meld is pending';
  exception when others then
    if sqlerrm not like 'Você precisa baixar uma sequência válida%' then raise; end if;
  end;

  update discard_meld_trigger_fixture
  set hands=jsonb_build_object('1',jsonb_build_array(
        jsonb_build_object('id','8h','rank','8','suit','hearts','wild',false),
        jsonb_build_object('id','9h','rank','9','suit','hearts','wild',false))),
      melds=jsonb_build_object('1',jsonb_build_array(jsonb_build_object('id','new-meld','cards',jsonb_build_array(
        jsonb_build_object('id','8h','rank','8','suit','hearts','wild',false),
        jsonb_build_object('id','9h','rank','9','suit','hearts','wild',false),
        jsonb_build_object('id','top-10h','rank','10','suit','hearts','wild',false)
      ))));
  select required_meld_card_id into v_required from discard_meld_trigger_fixture;
  if v_required is not null then raise exception 'Mandatory state should clear after the top card is melded'; end if;
end;
$$;

rollback;
