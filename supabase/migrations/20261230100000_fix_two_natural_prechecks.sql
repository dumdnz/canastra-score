do $migration$
declare v_def text; v_old text;
begin
 v_def:=pg_get_functiondef('public.canastra_card_action(uuid,text,text,jsonb)'::regprocedure);
 v_old:=$old$
   select count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
     into v_wild_count,v_natural_count from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
   if v_natural_count<2 or v_wild_count>3 or v_wild_count>v_natural_count then
     raise exception 'Use pelo menos duas cartas naturais e no máximo três curingas';
   end if;
$old$;
 if position(v_old in v_def)=0 then raise exception 'lay_meld count block not found'; end if;
 v_def:=replace(v_def,v_old,'');
 execute v_def;

 v_def:=pg_get_functiondef('public.canastra_add_to_meld(uuid,text,text,jsonb)'::regprocedure);
 v_old:=$old$
  select count(*),count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
    into v_count,v_wild,v_natural from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
  if v_count<>cardinality(v_ids) then raise exception 'Carta não está na sua mão'; end if;
  select count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
    into v_existing_wild,v_existing_natural from jsonb_array_elements(v_meld->'cards') c;
  if v_existing_wild+v_wild>3 then raise exception 'Uma canastra pode ter no máximo três curingas'; end if;
  if v_existing_natural+v_natural<2 or v_existing_natural+v_natural<v_existing_wild+v_wild then raise exception 'O jogo precisa manter duas cartas naturais e não pode ter mais curingas que naturais'; end if;
$old$;
 if position(v_old in v_def)=0 then raise exception 'add_to_meld count block not found'; end if;
 v_def:=replace(v_def,v_old,$new$
  select count(*) into v_count from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
  if v_count<>cardinality(v_ids) then raise exception 'Carta não está na sua mão'; end if;
$new$);
 execute v_def;
end;
$migration$;
