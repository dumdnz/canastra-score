revoke execute on function public.canastra_add_to_meld(uuid,text,text,jsonb) from authenticated;
revoke execute on function public.canastra_card_action(uuid,text,text,jsonb) from authenticated;
revoke execute on function public.canastra_end_empty_stock(uuid,text) from authenticated;
revoke execute on function public.canastra_get_card_state(uuid,text) from authenticated;
revoke execute on function public.canastra_reorder_meld(uuid,text,text,jsonb) from authenticated;
revoke execute on function public.canastra_start_card_game(uuid,text) from authenticated;
revoke execute on function public.canastra_start_next_card_round(uuid,text) from authenticated;