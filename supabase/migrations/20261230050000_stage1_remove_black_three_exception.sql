create or replace function canastra_private.reject_special_black_three_meld()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_player text;
  v_meld jsonb;
  v_cards jsonb;
begin
  if tg_op = 'UPDATE' and new.melds is not distinct from old.melds then
    return new;
  end if;

  foreach v_player in array array['1','2'] loop
    for v_meld in
      select value
      from jsonb_array_elements(coalesce(new.melds->v_player, '[]'::jsonb))
    loop
      v_cards := coalesce(v_meld->'cards', '[]'::jsonb);
      if jsonb_array_length(v_cards) >= 3
        and not exists (
          select 1
          from jsonb_array_elements(v_cards) c
          where c->>'rank' <> '3'
             or c->>'suit' not in ('clubs','spades')
        )
      then
        raise exception 'Os três pretos não formam um jogo próprio; devem ser usados apenas em sequências válidas';
      end if;
    end loop;
  end loop;

  return new;
end;
$$;

drop trigger if exists canastra_reject_special_black_three_meld on canastra_private.card_state;

create trigger canastra_reject_special_black_three_meld
before insert or update of melds on canastra_private.card_state
for each row
execute function canastra_private.reject_special_black_three_meld();
