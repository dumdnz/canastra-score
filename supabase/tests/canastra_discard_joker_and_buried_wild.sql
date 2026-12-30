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
 if public.canastra_discard_extends_meld(v_discard,v_melds) then
  raise exception 'A wild card buried in the pile should preserve the established frozen-pile restriction';
 end if;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"3h-hand","rank":"3","suit":"hearts","wild":false},{"id":"joker-hand","rank":"JOKER","suit":"joker","wild":true}]'::jsonb,
  '[{"id":"top5","rank":"5","suit":"hearts","wild":false}]'::jsonb
 ) then raise exception 'Joker in hand should complete a sequence with the top discard'; end if;
 if public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"4h","rank":"4","suit":"hearts","wild":false}]'::jsonb,
  '[{"id":"top-joker","rank":"JOKER","suit":"joker","wild":true}]'::jsonb
 ) then raise exception 'Joker top must preserve the established restriction'; end if;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"5h","rank":"5","suit":"hearts","wild":false}]'::jsonb,
  '[{"id":"2c","rank":"2","suit":"clubs","wild":true}]'::jsonb
 ) then raise exception 'A wild two at the top should complete a sequence'; end if;
 if not public.canastra_hand_can_meld_discard(
  '[{"id":"Q","rank":"Q","suit":"spades","wild":false},{"id":"K","rank":"K","suit":"spades","wild":false}]'::jsonb,
  '[{"id":"As","rank":"A","suit":"spades","wild":false}]'::jsonb
 ) then raise exception 'Ace-high sequence should be accepted'; end if;
 if public.canastra_hand_can_meld_discard(
  '[{"id":"3h","rank":"3","suit":"hearts","wild":false},{"id":"4c","rank":"4","suit":"clubs","wild":false}]'::jsonb,
  '[{"id":"top5","rank":"5","suit":"hearts","wild":false}]'::jsonb
 ) then raise exception 'A mixed-suit sequence was accepted'; end if;
end;
$test$;
rollback;
