begin;
do $test$
declare v_melds jsonb; v_discard jsonb;
begin
 v_melds:='[{"id":"h-seq","cards":[
  {"id":"3h","rank":"3","suit":"hearts","wild":false},
  {"id":"4h","rank":"4","suit":"hearts","wild":false},
  {"id":"5h","rank":"5","suit":"hearts","wild":false}
 ]}]'::jsonb;
 v_discard:='[
  {"id":"buried-joker","rank":"JOKER","suit":"joker","wild":true},
  {"id":"top6","rank":"6","suit":"hearts","wild":false}
 ]'::jsonb;
 if not public.canastra_discard_extends_meld(v_discard,v_melds) then
  raise exception 'A wild card buried in the pile incorrectly froze an otherwise valid extension';
 end if;
 v_discard:='[{"id":"top-joker","rank":"JOKER","suit":"joker","wild":true}]'::jsonb;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"4h","rank":"4","suit":"hearts","wild":false}]'::jsonb,v_discard
 ) then raise exception 'Joker top should complete a sequence with the hand'; end if;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"5h","rank":"5","suit":"hearts","wild":false}]'::jsonb,
  '[{"id":"2c","rank":"2","suit":"clubs","wild":true}]'::jsonb
 ) then raise exception 'A wild two at the top should complete a sequence'; end if;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"Q","rank":"Q","suit":"spades","wild":false},{"id":"K","rank":"K","suit":"spades","wild":false}]'::jsonb,v_discard
 ) then raise exception 'Joker should complete an ace-high sequence'; end if;
 if public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"4c","rank":"4","suit":"clubs","wild":false}]'::jsonb,v_discard
 ) then raise exception 'A mixed-suit sequence was accepted'; end if;
end;
$test$;
rollback;
