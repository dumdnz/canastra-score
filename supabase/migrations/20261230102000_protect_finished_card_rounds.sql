do $migration$
declare v_def text; v_old text; v_new text;
begin
 v_old:=$old$
  if not found then
    raise exception 'Rodada não encontrada';
  end if;
$old$;
 v_new:=$new$
  if not found then
    raise exception 'Rodada não encontrada';
  end if;
  if v_round.note in ('Jogo de cartas','Monte esgotado') then
    raise exception 'Rodadas encerradas do jogo de cartas não podem ser editadas manualmente';
  end if;
$new$;

 v_def:=pg_get_functiondef('public.canastra_delete_round(uuid,text,uuid)'::regprocedure);
 if position(v_old in v_def)=0 then raise exception 'delete_round guard location not found'; end if;
 execute replace(v_def,v_old,v_new);

 v_def:=pg_get_functiondef('public.canastra_update_round(uuid,text,uuid,integer,integer,text)'::regprocedure);
 if position(v_old in v_def)=0 then raise exception 'update_round guard location not found'; end if;
 execute replace(v_def,v_old,v_new);

 v_def:=pg_get_functiondef('public.canastra_submit_player_round(uuid,text,integer,jsonb,text,uuid)'::regprocedure);
 v_old:=$old$
  if not found then raise exception 'Rodada não encontrada'; end if;
$old$;
 v_new:=$new$
  if not found then raise exception 'Rodada não encontrada'; end if;
  if v_round.note in ('Jogo de cartas','Monte esgotado') then
    raise exception 'Rodadas encerradas do jogo de cartas não podem ser editadas manualmente';
  end if;
$new$;
 if position(v_old in v_def)=0 then raise exception 'submit_player_round guard location not found'; end if;
 execute replace(v_def,v_old,v_new);
end;
$migration$;
