create index if not exists canastra_rounds_game_round_idx
  on canastra_private.rounds(game_id, round_number);

revoke all on function public.canastra_create_game(text,text,text) from authenticated;
revoke all on function public.canastra_join_game(text,text,text) from authenticated;
revoke all on function public.canastra_get_game(uuid,text) from authenticated;
revoke all on function public.canastra_add_round(uuid,text,integer,integer,text) from authenticated;
revoke all on function public.canastra_update_round(uuid,text,uuid,integer,integer,text) from authenticated;
revoke all on function public.canastra_delete_round(uuid,text,uuid) from authenticated;
