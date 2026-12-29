begin;
do $$
declare h jsonb; d jsonb; m jsonb; cards jsonb;
begin
 cards:=jsonb_build_array(
  jsonb_build_object('id','2h','rank','2','suit','hearts','wild',true),
  jsonb_build_object('id','3h','rank','3','suit','hearts','wild',false),
  jsonb_build_object('id','4h','rank','4','suit','hearts','wild',false));
 if not public.canastra_is_valid_sequence(cards) then raise exception '2-3-4 hearts must be accepted'; end if;
 d:=jsonb_build_array(cards->0);
 h:=jsonb_build_array(cards->1,cards->2);
 if not public.canastra_hand_can_meld_discard(h,d) then raise exception 'Discard pickup with 2-3-4 must work'; end if;
 m:=jsonb_build_array(jsonb_build_object('id','meld','cards',jsonb_build_array(cards->1,cards->2)));
 if not public.canastra_discard_extends_meld(d,m) then raise exception '2 should extend 3-4 meld'; end if;
 cards:=jsonb_build_array(
  jsonb_build_object('id','3c','rank','3','suit','clubs','wild',false),
  jsonb_build_object('id','4c','rank','4','suit','clubs','wild',false),
  jsonb_build_object('id','5c','rank','5','suit','clubs','wild',false));
 if not public.canastra_is_valid_sequence(cards) then raise exception 'Black three should be a normal sequence card'; end if;
 if public.canastra_score_cards('[]'::jsonb,jsonb_build_array(jsonb_build_object('id','3h','rank','3','suit','hearts','wild',false)),true,false) <> -5 then
  raise exception 'Every three should score as a normal 5-point card';
 end if;
end;
$$;
rollback;