create or replace function public.canastra_game_broadcast()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_game_id uuid;
begin
  if tg_table_name='rounds' then
    if tg_op='DELETE' then v_game_id:=old.game_id; else v_game_id:=new.game_id; end if;
  else
    if tg_op='DELETE' then v_game_id:=old.id; else v_game_id:=new.id; end if;
  end if;
  perform realtime.send(
    jsonb_build_object('changed_at',now()),
    'game_updated',
    'canastra:'||v_game_id::text,
    false
  );
  return null;
end $$;

drop trigger if exists canastra_rounds_broadcast on canastra_private.rounds;
create trigger canastra_rounds_broadcast
after insert or update or delete on canastra_private.rounds
for each row execute function public.canastra_game_broadcast();

drop trigger if exists canastra_games_broadcast on canastra_private.games;
create trigger canastra_games_broadcast
after update on canastra_private.games
for each row execute function public.canastra_game_broadcast();

revoke all on function public.canastra_game_broadcast() from public, anon, authenticated;
