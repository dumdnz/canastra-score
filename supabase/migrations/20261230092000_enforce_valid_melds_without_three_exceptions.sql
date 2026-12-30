create or replace function canastra_private.enforce_valid_meld_sequences()
returns trigger language plpgsql set search_path=''
as $$
declare v_player text; v_meld jsonb;
begin
  if tg_op='UPDATE' and new.melds is not distinct from old.melds then return new; end if;
  foreach v_player in array array['1','2'] loop
    for v_meld in select value from jsonb_array_elements(coalesce(new.melds->v_player,'[]'::jsonb)) loop
      if not public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)) then
        raise exception 'O jogo baixado precisa ser uma sequência válida do mesmo naipe';
      end if;
    end loop;
  end loop;
  return new;
end;
$$;
drop trigger if exists canastra_reject_special_black_three_meld on canastra_private.card_state;
drop trigger if exists canastra_validate_meld_sequences on canastra_private.card_state;
create trigger canastra_validate_meld_sequences
before insert or update of melds on canastra_private.card_state
for each row execute function canastra_private.enforce_valid_meld_sequences();
