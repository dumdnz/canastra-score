-- Restore traditional same-suit sequential melds for Canastra.

CREATE OR REPLACE FUNCTION public.canastra_is_valid_sequence(p_cards jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path TO ''
AS $function$
DECLARE v_total integer; v_wild integer; v_natural integer; v_suit text; v_min integer; v_max integer; v_start integer; v_ace integer; v_rank text; v_value integer; v_values integer[];
BEGIN
 IF jsonb_typeof(coalesce(p_cards,'null'::jsonb))<>'array' THEN RETURN false; END IF;
 v_total:=jsonb_array_length(p_cards); IF v_total<3 OR v_total>13 THEN RETURN false; END IF;
 SELECT count(*) FILTER(WHERE coalesce(c->>'wild','false')='true'),count(*) FILTER(WHERE coalesce(c->>'wild','false')<>'true'),min(c->>'suit') FILTER(WHERE coalesce(c->>'wild','false')<>'true')
 INTO v_wild,v_natural,v_suit FROM jsonb_array_elements(p_cards) c;
 IF v_natural<2 OR v_wild>3 OR v_wild>v_natural THEN RETURN false; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_cards) c WHERE coalesce(c->>'wild','false')<>'true' AND (c->>'rank'='3' OR c->>'suit' IS DISTINCT FROM v_suit)) THEN RETURN false; END IF;
 FOREACH v_ace IN ARRAY ARRAY[1,14] LOOP
  v_values:=ARRAY[]::integer[];
  FOR v_rank IN SELECT c->>'rank' FROM jsonb_array_elements(p_cards) c WHERE coalesce(c->>'wild','false')<>'true' LOOP
   v_value:=CASE v_rank WHEN 'A' THEN v_ace WHEN '4' THEN 4 WHEN '5' THEN 5 WHEN '6' THEN 6 WHEN '7' THEN 7 WHEN '8' THEN 8 WHEN '9' THEN 9 WHEN '10' THEN 10 WHEN 'J' THEN 11 WHEN 'Q' THEN 12 WHEN 'K' THEN 13 ELSE NULL END;
   IF v_value IS NULL THEN v_values:=ARRAY[]::integer[]; EXIT; END IF;
   v_values:=array_append(v_values,v_value);
  END LOOP;
  IF cardinality(v_values)=v_natural AND (SELECT count(DISTINCT x) FROM unnest(v_values) x)=v_natural THEN
   v_min:=(SELECT min(x) FROM unnest(v_values) x); v_max:=(SELECT max(x) FROM unnest(v_values) x);
   v_start:=greatest(1,v_max-v_total+1);
   IF v_start<=least(v_min,14-v_total+1) THEN RETURN true; END IF;
  END IF;
 END LOOP;
 RETURN false;
END;
$function$;

CREATE OR REPLACE FUNCTION public.canastra_can_take_discard(p_hand jsonb,p_discard jsonb,p_melds jsonb)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path TO ''
AS $function$
DECLARE v_top jsonb; v_frozen boolean; v_a jsonb; v_b jsonb; v_meld jsonb;
BEGIN
 IF jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 THEN RETURN false; END IF;
 v_top:=p_discard->(jsonb_array_length(p_discard)-1);
 IF coalesce(v_top->>'wild','false')='true' OR v_top->>'rank' IN ('3','JOKER') THEN RETURN false; END IF;
 SELECT coalesce(bool_or(coalesce(c->>'wild','false')='true'),false) INTO v_frozen FROM jsonb_array_elements(coalesce(p_discard,'[]'::jsonb)) c;
 FOR v_a IN SELECT value FROM jsonb_array_elements(coalesce(p_hand,'[]'::jsonb)) WHERE coalesce(value->>'wild','false')<>'true' LOOP
  FOR v_b IN SELECT value FROM jsonb_array_elements(coalesce(p_hand,'[]'::jsonb)) WHERE value->>'id'<>v_a->>'id' AND (NOT v_frozen OR coalesce(value->>'wild','false')<>'true' ) LOOP
   IF public.canastra_is_valid_sequence(jsonb_build_array(v_a,v_b,v_top)) THEN RETURN true; END IF;
  END LOOP;
 END LOOP;
 IF NOT v_frozen THEN
  FOR v_a IN SELECT value FROM jsonb_array_elements(coalesce(p_hand,'[]'::jsonb)) WHERE coalesce(value->>'wild','false')<>'true' LOOP
   FOR v_b IN SELECT value FROM jsonb_array_elements(coalesce(p_hand,'[]'::jsonb)) WHERE value->>'id'<>v_a->>'id' AND coalesce(value->>'wild','false')='true' LOOP
    IF public.canastra_is_valid_sequence(jsonb_build_array(v_a,v_b,v_top)) THEN RETURN true; END IF;
   END LOOP;
  END LOOP;
  FOR v_meld IN SELECT value FROM jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) LOOP
   IF public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)||jsonb_build_array(v_top)) THEN RETURN true; END IF;
  END LOOP;
 END IF;
 RETURN false;
END;
$function$;

CREATE OR REPLACE FUNCTION public.canastra_card_action(p_game_id uuid, p_player_token text, p_action text, p_card_ids jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_game canastra_private.games%rowtype;
 v_state canastra_private.card_state%rowtype;
 v_hash text;
 v_player smallint;
 v_other smallint;
 v_hand jsonb;
 v_stock jsonb;
 v_discard jsonb;
 v_melds jsonb;
 v_dead jsonb;
 v_card jsonb;
 v_top jsonb;
 v_new_hand jsonb;
 v_selected jsonb;
 v_meld jsonb;
 v_rank text;
 v_wild_count integer;
 v_natural_count integer;
 v_count integer;
 v_id text;
 v_ids text[];
 v_item jsonb; v_p1_score integer; v_p2_score integer; v_result jsonb; v_canasta_count integer; v_opening_total integer; v_opening_min integer; v_meld_points integer;
begin
 if p_action not in ('draw_stock','take_discard','discard','lay_meld','take_dead') then
   raise exception 'Ação inválida';
 end if;
 if jsonb_typeof(coalesce(p_card_ids,'[]'::jsonb)) <> 'array' then
   raise exception 'Lista de cartas inválida';
 end if;
 v_hash := encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games
 where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash);
 if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
 v_player := case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
 v_other := 3-v_player;
 select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
 if not found or v_state.status <> 'playing' then raise exception 'A partida de cartas não está ativa'; end if;
 if v_state.turn_player <> v_player then raise exception 'Aguarde sua vez'; end if;
 v_hand := coalesce(v_state.hands->v_player::text,'[]'::jsonb);
 v_stock := coalesce(v_state.stock,'[]'::jsonb);
 v_discard := coalesce(v_state.discard_pile,'[]'::jsonb);
 v_melds := coalesce(v_state.melds->v_player::text,'[]'::jsonb);
 v_dead := coalesce(v_state.dead_piles->v_player::text,'[]'::jsonb);

 if p_action='draw_stock' then
   if v_state.phase <> 'draw' then raise exception 'Você já comprou nesta vez'; end if;
   if jsonb_array_length(v_stock)=0 then raise exception 'O monte acabou'; end if;
   v_card := v_stock->0;
   v_stock := v_stock - 0;
   select coalesce(jsonb_agg(value order by ord),'[]'::jsonb) into v_stock
     from jsonb_array_elements(v_state.stock) with ordinality t(value,ord) where ord>1;
   v_hand := v_hand || jsonb_build_array(v_card);
   update canastra_private.card_state set stock=v_stock,
     hands=jsonb_set(hands,array[v_player::text],v_hand),phase='discard',updated_at=now()
     where game_id=p_game_id;

 elsif p_action='take_discard' then
   if v_state.phase <> 'draw' then raise exception 'Você já comprou nesta vez'; end if;
   if jsonb_array_length(v_discard)=0 then raise exception 'O lixo está vazio'; end if;
   v_top := v_discard->(jsonb_array_length(v_discard)-1);
   if not public.canastra_can_take_discard(v_hand,v_discard,v_melds) then
     raise exception 'A carta do topo não completa uma sequência válida do mesmo naipe';
   end if;
   v_hand := v_hand || v_discard;
   update canastra_private.card_state set discard_pile='[]'::jsonb,
     hands=jsonb_set(hands,array[v_player::text],v_hand),phase='discard',updated_at=now()
     where game_id=p_game_id;

 elsif p_action='discard' then
   if v_state.phase <> 'discard' then raise exception 'Compre uma carta antes de descartar'; end if;
   if exists(select 1 from jsonb_array_elements(v_melds) m where coalesce(m->>'rank','')<>'RED3') then
     select coalesce(sum(case when v_player=1 then player_one_score else player_two_score end),0)
       into v_opening_total from canastra_private.rounds where game_id=p_game_id;
     v_opening_min:=case when v_opening_total>=1500 then 90 else 15 end;
     select coalesce(sum(case
       when c->>'rank'='JOKER' then 50
       when c->>'rank' in ('A','2') then 20
       when c->>'rank' in ('8','9','10','J','Q','K') then 10
       else 5 end),0)
       into v_meld_points
       from jsonb_array_elements(v_melds) m
       cross join lateral jsonb_array_elements(m->'cards') c
       where coalesce(m->>'rank','')<>'RED3'
         and not (c->>'rank'='3' and c->>'suit' in ('hearts','diamonds'));
     if v_meld_points<v_opening_min then
       raise exception 'A abertura precisa somar % pontos. Baixe mais combinações antes de descartar (total atual: %)',v_opening_min,v_meld_points;
     end if;
   end if;
   if jsonb_array_length(p_card_ids)<>1 then raise exception 'Selecione uma carta para descartar'; end if;
   v_id := p_card_ids->>0;
   select value into v_card from jsonb_array_elements(v_hand) where value->>'id'=v_id;
   if v_card is null then raise exception 'Carta não encontrada na sua mão'; end if;
   select coalesce(jsonb_agg(value),'[]'::jsonb) into v_new_hand
     from jsonb_array_elements(v_hand) where value->>'id'<>v_id;
   v_discard := v_discard || jsonb_build_array(v_card);
   if jsonb_array_length(v_new_hand)=0 and not coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
     update canastra_private.card_state set discard_pile=v_discard,
       hands=jsonb_set(hands,array[v_player::text],v_dead),
       dead_taken=jsonb_set(dead_taken,array[v_player::text],'true'::jsonb),
       dead_piles=jsonb_set(dead_piles,array[v_player::text],'[]'::jsonb),
       phase='discard',updated_at=now()
       where game_id=p_game_id;
     perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
     return public.canastra_get_card_state(p_game_id,p_player_token);
   end if;
   if jsonb_array_length(v_new_hand)=0 and coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
     select count(*) into v_canasta_count from jsonb_array_elements(v_melds) m where jsonb_array_length(m->'cards')>=7;
     if v_canasta_count=0 then raise exception 'Para bater, você precisa ter pelo menos uma canastra'; end if;
     v_p1_score:=public.canastra_score_cards(v_state.melds->'1',case when v_player=1 then v_new_hand else v_state.hands->'1' end,coalesce((v_state.dead_taken->>'1')::boolean,false),v_player=1);
     v_p2_score:=public.canastra_score_cards(v_state.melds->'2',case when v_player=2 then v_new_hand else v_state.hands->'2' end,coalesce((v_state.dead_taken->>'2')::boolean,false),v_player=2);
     v_result:=jsonb_build_object('winner',case when v_player=1 then v_game.player_one_name else v_game.player_two_name end,'player_one_total',v_p1_score,'player_two_total',v_p2_score);
     insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
     select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,'Jogo de cartas',true,true from canastra_private.rounds where game_id=p_game_id;
     update canastra_private.card_state set status='finished',phase='finished',discard_pile=v_discard,hands=jsonb_set(hands,array[v_player::text],v_new_hand),round_result=v_result,updated_at=now() where game_id=p_game_id;
     perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
     return public.canastra_get_card_state(p_game_id,p_player_token);
   end if;
   update canastra_private.card_state set discard_pile=v_discard,
     hands=jsonb_set(hands,array[v_player::text],v_new_hand),
     turn_player=v_other,phase='draw',updated_at=now()
     where game_id=p_game_id;

 elsif p_action='lay_meld' then
   if v_state.phase <> 'discard' then raise exception 'Compre uma carta antes de baixar jogos'; end if;
   if jsonb_array_length(p_card_ids)<3 then raise exception 'Um jogo precisa de pelo menos três cartas'; end if;
   select array_agg(value) into v_ids from jsonb_array_elements_text(p_card_ids);
   if (select count(distinct x) from unnest(v_ids) x) <> cardinality(v_ids) then raise exception 'Carta repetida na seleção'; end if;
   select count(*) into v_count from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
   if v_count<>cardinality(v_ids) then raise exception 'Uma ou mais cartas não estão na sua mão'; end if;
   select count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
     into v_wild_count,v_natural_count from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
   if v_natural_count<2 or v_wild_count>3 or v_wild_count>v_natural_count then
     raise exception 'Use pelo menos duas cartas naturais e no máximo três curingas';
   end if;
   select coalesce(jsonb_agg(c.value order by c.ord),'[]'::jsonb) into v_selected
     from jsonb_array_elements(v_hand) with ordinality c(value,ord) where c.value->>'id'=any(v_ids);

   if exists(select 1 from jsonb_array_elements(v_selected) c
      where c->>'rank'='3' and c->>'suit' in ('hearts','diamonds')) then
     raise exception 'Três vermelhos não podem fazer parte de jogos comuns';
   end if;
   select coalesce(jsonb_agg(c.value),'[]'::jsonb) into v_new_hand
     from jsonb_array_elements(v_hand) c where c->>'id'<>all(v_ids);
   IF NOT (jsonb_array_length(v_new_hand)=0 AND coalesce((v_state.dead_taken->>v_player::text)::boolean,false)
      AND jsonb_array_length(v_selected)>=3
      AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_selected) c WHERE c->>'rank'<>'3' OR c->>'suit' NOT IN ('clubs','spades')))
      AND NOT public.canastra_is_valid_sequence(v_selected) THEN
     raise exception 'Baixe pelo menos três cartas em sequência, do mesmo naipe';
   END IF;

   v_meld := jsonb_build_object('id',gen_random_uuid(),'rank','SEQUENCE','suit',(SELECT c->>'suit' FROM jsonb_array_elements(v_selected) c WHERE coalesce(c->>'wild','false')<>'true' LIMIT 1),'cards',v_selected);

   v_melds := v_melds || jsonb_build_array(v_meld);

   if exists(
     select 1 from jsonb_array_elements(v_selected) c
     where c->>'rank'='3' and c->>'suit' in ('clubs','spades')
   ) then
     if jsonb_array_length(v_selected)<3 or exists(
       select 1 from jsonb_array_elements(v_selected) c
       where c->>'rank'<>'3' or c->>'suit' not in ('clubs','spades')
     ) then
       raise exception 'Três pretos só podem ser baixados juntos, na saída';
     end if;
     if jsonb_array_length(v_new_hand)>0 or not coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
       raise exception 'Três pretos só podem ser baixados na batida final';
     end if;
   end if;

   if jsonb_array_length(v_new_hand)=0 then
     select count(*) into v_canasta_count
     from jsonb_array_elements(v_melds) m
     where jsonb_array_length(m->'cards')>=7;

     if not coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
       v_dead:=coalesce(v_state.dead_piles->v_player::text,'[]'::jsonb);
       if jsonb_array_length(v_dead)=0 then raise exception 'Morto indisponível'; end if;
       update canastra_private.card_state set
         hands=jsonb_set(hands,array[v_player::text],v_dead),
         dead_taken=jsonb_set(dead_taken,array[v_player::text],'true'::jsonb),
         dead_piles=jsonb_set(dead_piles,array[v_player::text],'[]'::jsonb),
         melds=jsonb_set(melds,array[v_player::text],v_melds),
         phase='discard',updated_at=now()
       where game_id=p_game_id;
       perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
       return public.canastra_get_card_state(p_game_id,p_player_token);
     end if;

     if v_canasta_count=0 then
       raise exception 'Para bater, você precisa ter pelo menos uma canastra';
     end if;

     v_p1_score:=public.canastra_score_cards(
       case when v_player=1 then v_melds else v_state.melds->'1' end,
       case when v_player=1 then v_new_hand else v_state.hands->'1' end,
       coalesce((v_state.dead_taken->>'1')::boolean,false),v_player=1);
     v_p2_score:=public.canastra_score_cards(
       case when v_player=2 then v_melds else v_state.melds->'2' end,
       case when v_player=2 then v_new_hand else v_state.hands->'2' end,
       coalesce((v_state.dead_taken->>'2')::boolean,false),v_player=2);
     v_result:=jsonb_build_object(
       'winner',case when v_player=1 then v_game.player_one_name else v_game.player_two_name end,
       'player_one_total',v_p1_score,'player_two_total',v_p2_score);
     insert into canastra_private.rounds(
       game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted
     )
     select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,'Jogo de cartas',true,true
     from canastra_private.rounds where game_id=p_game_id;
     update canastra_private.card_state set
       status='finished',phase='finished',
       hands=jsonb_set(hands,array[v_player::text],v_new_hand),
       melds=jsonb_set(melds,array[v_player::text],v_melds),
       round_result=v_result,updated_at=now()
     where game_id=p_game_id;
     perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
     return public.canastra_get_card_state(p_game_id,p_player_token);
   end if;

   update canastra_private.card_state set
     hands=jsonb_set(hands,array[v_player::text],v_new_hand),
     melds=jsonb_set(melds,array[v_player::text],v_melds),updated_at=now()
     where game_id=p_game_id;

 elsif p_action='take_dead' then
   if jsonb_array_length(v_hand)<>0 then raise exception 'Você só pode pegar o morto quando ficar sem cartas'; end if;
   if coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then raise exception 'Você já pegou o morto'; end if;
   if jsonb_array_length(v_dead)=0 then raise exception 'Morto indisponível'; end if;
   update canastra_private.card_state set
     hands=jsonb_set(hands,array[v_player::text],v_dead),
     dead_taken=jsonb_set(dead_taken,array[v_player::text],'true'::jsonb),
     dead_piles=jsonb_set(dead_piles,array[v_player::text],'[]'::jsonb),
     phase='discard',updated_at=now()
     where game_id=p_game_id;
 end if;

 perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
 return public.canastra_get_card_state(p_game_id,p_player_token);
end
$function$;

CREATE OR REPLACE FUNCTION public.canastra_add_to_meld(p_game_id uuid, p_player_token text, p_meld_id text, p_card_ids jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hash text; v_game canastra_private.games%rowtype; v_state canastra_private.card_state%rowtype;
  v_player smallint; v_hand jsonb; v_melds jsonb; v_meld jsonb; v_cards jsonb;
  v_rank text; v_ids text[]; v_count int; v_wild int; v_natural int;
  v_new_hand jsonb; v_new_meld jsonb; v_i int; v_existing_wild int; v_existing_natural int;
  v_dead jsonb; v_canasta_count int; v_p1_score int; v_p2_score int; v_result jsonb;
begin
  if jsonb_typeof(coalesce(p_card_ids,'null'::jsonb))<>'array' or jsonb_array_length(p_card_ids)<1 then raise exception 'Selecione ao menos uma carta'; end if;
  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game from canastra_private.games where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash);
  if not found then raise exception 'Partida ou acesso inválido'; end if;
  v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
  select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
  if not found or v_state.status<>'playing' or v_state.turn_player<>v_player or v_state.phase<>'discard' then raise exception 'Ação indisponível neste momento'; end if;
  v_hand:=coalesce(v_state.hands->v_player::text,'[]'::jsonb);
  v_melds:=coalesce(v_state.melds->v_player::text,'[]'::jsonb);
  select ord-1,value into v_i,v_meld from jsonb_array_elements(v_melds) with ordinality t(value,ord) where value->>'id'=p_meld_id;
  if v_meld is null then raise exception 'Jogo não encontrado'; end if;
  v_rank:=v_meld->>'rank';
  select array_agg(value) into v_ids from jsonb_array_elements_text(p_card_ids);
  if (select count(distinct x) from unnest(v_ids) x)<>cardinality(v_ids) then raise exception 'Carta repetida'; end if;
  select count(*),count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
    into v_count,v_wild,v_natural from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
  if v_count<>cardinality(v_ids) then raise exception 'Carta não está na sua mão'; end if;
  select count(*) filter(where coalesce(c->>'wild','false')='true'),count(*) filter(where coalesce(c->>'wild','false')<>'true')
    into v_existing_wild,v_existing_natural from jsonb_array_elements(v_meld->'cards') c;
  if v_existing_wild+v_wild>3 then raise exception 'Uma canastra pode ter no máximo três curingas'; end if;
  if v_existing_natural+v_natural<2 or v_existing_natural+v_natural<v_existing_wild+v_wild then raise exception 'O jogo precisa manter duas cartas naturais e não pode ter mais curingas que naturais'; end if;
  select coalesce(jsonb_agg(c.value order by c.ord),'[]'::jsonb) into v_cards from jsonb_array_elements(v_hand) with ordinality c(value,ord) where c.value->>'id'=any(v_ids);
  select coalesce(jsonb_agg(c.value),'[]'::jsonb) into v_new_hand from jsonb_array_elements(v_hand) c where c->>'id'<>all(v_ids);
  v_new_meld:=jsonb_set(v_meld,'{cards}',(v_meld->'cards')||v_cards);
  if not public.canastra_is_valid_sequence(v_new_meld->'cards') then
    raise exception 'As cartas precisam continuar uma sequência válida do mesmo naipe';
  end if;
  v_melds:=jsonb_set(v_melds,array[v_i::text],v_new_meld);
  if jsonb_array_length(v_new_hand)=0 and not coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
    v_dead:=coalesce(v_state.dead_piles->v_player::text,'[]'::jsonb);
    if jsonb_array_length(v_dead)=0 then raise exception 'Morto indisponível'; end if;
    update canastra_private.card_state set hands=jsonb_set(hands,array[v_player::text],v_dead),dead_taken=jsonb_set(dead_taken,array[v_player::text],'true'::jsonb),dead_piles=jsonb_set(dead_piles,array[v_player::text],'[]'::jsonb),melds=jsonb_set(melds,array[v_player::text],v_melds),phase='discard',updated_at=now() where game_id=p_game_id;
    perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
    return public.canastra_get_card_state(p_game_id,p_player_token);
  end if;
  if jsonb_array_length(v_new_hand)=0 then
    select count(*) into v_canasta_count from jsonb_array_elements(v_melds) m where jsonb_array_length(m->'cards')>=7;
    if v_canasta_count=0 then raise exception 'Para bater, você precisa ter pelo menos uma canastra'; end if;
    v_p1_score:=public.canastra_score_cards(case when v_player=1 then v_melds else v_state.melds->'1' end,case when v_player=1 then v_new_hand else v_state.hands->'1' end,coalesce((v_state.dead_taken->>'1')::boolean,false),v_player=1);
    v_p2_score:=public.canastra_score_cards(case when v_player=2 then v_melds else v_state.melds->'2' end,case when v_player=2 then v_new_hand else v_state.hands->'2' end,coalesce((v_state.dead_taken->>'2')::boolean,false),v_player=2);
    v_result:=jsonb_build_object('winner',case when v_player=1 then v_game.player_one_name else v_game.player_two_name end,'player_one_total',v_p1_score,'player_two_total',v_p2_score);
    insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note,player_one_submitted,player_two_submitted)
      select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,'Jogo de cartas',true,true from canastra_private.rounds where game_id=p_game_id;
    update canastra_private.card_state set status='finished',phase='finished',hands=jsonb_set(hands,array[v_player::text],v_new_hand),melds=jsonb_set(melds,array[v_player::text],v_melds),round_result=v_result,updated_at=now() where game_id=p_game_id;
    perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
    return public.canastra_get_card_state(p_game_id,p_player_token);
  end if;
  update canastra_private.card_state set hands=jsonb_set(hands,array[v_player::text],v_new_hand),melds=jsonb_set(melds,array[v_player::text],v_melds),updated_at=now() where game_id=p_game_id;
  perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
  return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$function$;

CREATE OR REPLACE FUNCTION public.canastra_end_empty_stock(p_game_id uuid, p_player_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hash text;
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_player smallint;
  v_hand jsonb;
  v_discard jsonb;
  v_melds jsonb;
  v_top jsonb;
  v_rank text;
  v_natural_count int;
  v_wild_count int;
  v_can_take boolean := false;
  v_p1_score int;
  v_p2_score int;
  v_result jsonb;
begin
  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash)
  for update;
  if not found then raise exception 'Partida ou acesso inválido'; end if;
  v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;

  select * into v_state from canastra_private.card_state where game_id=p_game_id for update;
  if not found or v_state.status<>'playing' then raise exception 'A rodada de cartas não está ativa'; end if;
  if v_state.turn_player<>v_player or v_state.phase<>'draw' then raise exception 'Aguarde sua vez de comprar'; end if;
  if jsonb_array_length(coalesce(v_state.stock,'[]'::jsonb))>0 then raise exception 'Ainda existem cartas no monte'; end if;

  v_hand:=coalesce(v_state.hands->v_player::text,'[]'::jsonb);
  v_discard:=coalesce(v_state.discard_pile,'[]'::jsonb);
  v_melds:=coalesce(v_state.melds->v_player::text,'[]'::jsonb);

  v_can_take:=public.canastra_can_take_discard(v_hand,v_discard,v_melds);
  if v_can_take then raise exception 'O monte acabou, mas você ainda pode recolher o lixo'; end if;

  v_p1_score:=public.canastra_score_cards(v_state.melds->'1',v_state.hands->'1',coalesce((v_state.dead_taken->>'1')::boolean,false),false);
  v_p2_score:=public.canastra_score_cards(v_state.melds->'2',v_state.hands->'2',coalesce((v_state.dead_taken->>'2')::boolean,false),false);
  v_result:=jsonb_build_object(
    'reason','stock_empty',
    'player_one_total',v_p1_score,
    'player_two_total',v_p2_score
  );

  insert into canastra_private.rounds(
    game_id,round_number,player_one_score,player_two_score,note,
    player_one_submitted,player_two_submitted
  )
  select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,
         'Monte esgotado',true,true
  from canastra_private.rounds where game_id=p_game_id;

  update canastra_private.card_state
  set status='finished',phase='finished',round_result=v_result,updated_at=now()
  where game_id=p_game_id;

  perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
  return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$function$;