begin;
do $$
declare h jsonb; d jsonb; m jsonb;
begin
 -- 2 copas can be natural rank 2: 2-3-4.
 d:=jsonb_build_array(jsonb_build_object('id','2h-top','rank','2','suit','hearts','wild',true));
 h:=jsonb_build_array(jsonb_build_object('id','3h','rank','3','suit','hearts','wild',false),
                      jsonb_build_object('id','4h','rank','4','suit','hearts','wild',false));
 if not public.canastra_hand_can_meld_discard(h,d) then raise exception '2-3-4 hearts must be accepted'; end if;
 if not public.canastra_is_valid_sequence(jsonb_build_array(
   jsonb_build_object('id','2h-natural','rank','2','suit','hearts','wild',false),
   jsonb_build_object('id','3h-natural','rank','3','suit','hearts','wild',false),
   jsonb_build_object('id','4h-natural','rank','4','suit','hearts','wild',false))) then
   raise exception 'Natural two should be accepted as rank 2';
 end if;
 -- The same two can remain wild when needed to bridge 8-10.
 h:=jsonb_build_array(jsonb_build_object('id','8s','rank','8','suit','spades','wild',false),
                      jsonb_build_object('id','10s','rank','10','suit','spades','wild',false));
 d:=jsonb_build_array(jsonb_build_object('id','2s-top','rank','2','suit','spades','wild',true));
 if not public.canastra_hand_can_meld_discard(h,d) then raise exception 'Two must remain usable as wild'; end if;
 -- Existing meld extension must also accept a two as natural.
 m:=jsonb_build_array(jsonb_build_object('id','meld-234','cards',jsonb_build_array(
   jsonb_build_object('id','3h-m','rank','3','suit','hearts','wild',false),
   jsonb_build_object('id','4h-m','rank','4','suit','hearts','wild',false))));
 d:=jsonb_build_array(jsonb_build_object('id','2h-top2','rank','2','suit','hearts','wild',true));
 if not public.canastra_discard_extends_meld(d,m) then raise exception 'Two should extend existing 3-4 sequence'; end if;
 -- Joker remains wild and top joker is not eligible.
 d:=jsonb_build_array(jsonb_build_object('id','joker-top','rank','JOKER','suit','joker','wild',true));
 if public.canastra_hand_can_meld_discard(h,d) then raise exception 'Joker top must not be accepted'; end if;
end;
$$;
rollback;
