alter table canastra_private.card_state
  add column if not exists required_meld_card_id text;

create or replace function public.canastra_discard_extends_meld(p_discard jsonb, p_melds jsonb)
returns boolean language plpgsql immutable set search_path to ''
as $$
declare v_top jsonb; v_meld jsonb;
begin
  if jsonb_typeof(coalesce(p_discard,'[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
  v_top:=p_discard->(jsonb_array_length(p_discard)-1);
  if coalesce(v_top->>'wild','false')='true' or v_top->>'rank' in ('3','JOKER') then return false; end if;
  for v_meld in select value from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) loop
    if public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)||jsonb_build_array(v_top)) then return true; end if;
  end loop;
  return false;
end;
$$;

create or replace function public.canastra_hand_can_meld_discard(p_hand jsonb, p_discard jsonb)
returns boolean language plpgsql immutable set search_path to ''
as $$
declare v_top jsonb; v_cards jsonb; v_candidate jsonb; v_count integer; v_mask integer; v_mask_max integer;
begin
  if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
  v_top:=p_discard->(jsonb_array_length(p_discard)-1);
  if coalesce(v_top->>'wild','false')='true' or v_top->>'rank' in ('3','JOKER') or v_top->>'id' is null then return false; end if;
  v_cards:=coalesce(p_hand,'[]'::jsonb)||jsonb_build_array(v_top);
  v_count:=jsonb_array_length(v_cards);
  if v_count<3 or v_count>13 then return false; end if;
  v_mask_max:=(1<<v_count)-1;
  for v_mask in 1..v_mask_max loop
    if (v_mask & (1<<(v_count-1)))<>0 then
      select coalesce(jsonb_agg(v_cards->i order by i),'[]'::jsonb) into v_candidate
      from generate_series(0,v_count-1) as g(i) where (v_mask & (1<<i))<>0;
      if public.canastra_is_valid_sequence(v_candidate) then return true; end if;
    end if;
  end loop;
  return false;
end;
$$;

create or replace function public.canastra_can_take_discard(p_hand jsonb,p_discard jsonb,p_melds jsonb)
returns boolean language sql immutable set search_path to ''
as $$
  select public.canastra_discard_extends_meld(p_discard,p_melds)
      or public.canastra_hand_can_meld_discard(p_hand,p_discard);
$$;

create or replace function public.canastra_enforce_required_discard_meld()
returns trigger language plpgsql set search_path to ''
as $$
declare v_player text; v_top jsonb; v_required text; v_hand jsonb; v_melds jsonb;
begin
  if old.required_meld_card_id is null and old.phase='draw' and new.phase='discard'
     and old.turn_player=new.turn_player
     and jsonb_array_length(coalesce(old.discard_pile,'[]'::jsonb))>0
     and jsonb_array_length(coalesce(new.discard_pile,'[]'::jsonb))=0 then
    v_player:=old.turn_player::text;
    v_top:=old.discard_pile->(jsonb_array_length(old.discard_pile)-1);
    if not public.canastra_discard_extends_meld(old.discard_pile,old.melds->v_player) then
      new.required_meld_card_id:=v_top->>'id';
    end if;
  end if;

  if old.required_meld_card_id is not null
     and (new.hands is distinct from old.hands or new.melds is distinct from old.melds
       or new.discard_pile is distinct from old.discard_pile
       or new.turn_player is distinct from old.turn_player or new.phase is distinct from old.phase) then
    v_required:=old.required_meld_card_id;
    v_player:=old.turn_player::text;
    v_hand:=coalesce(new.hands->v_player,'[]'::jsonb);
    v_melds:=coalesce(new.melds->v_player,'[]'::jsonb);
    if exists(select 1 from jsonb_array_elements(v_melds) m
      cross join lateral jsonb_array_elements(coalesce(m->'cards','[]'::jsonb)) c
      where c->>'id'=v_required)
      and not exists(select 1 from jsonb_array_elements(v_hand) c where c->>'id'=v_required) then
      new.required_meld_card_id:=null;
    else
      raise exception 'Você precisa baixar uma sequência válida usando a carta do topo do lixo antes de continuar';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists canastra_required_discard_meld on canastra_private.card_state;
create trigger canastra_required_discard_meld before update on canastra_private.card_state
for each row execute function public.canastra_enforce_required_discard_meld();

comment on column canastra_private.card_state.required_meld_card_id is
  'Card from discard pile that must be included in a meld before the player can continue.';
