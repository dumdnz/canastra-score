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
 v_item jsonb; v_p1_score integer; v_p2_score integer; v_result jsonb; v_canasta_count integer;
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
   v_rank := v_top->>'rank';
   if v_top->>'wild'='true' or v_rank in ('3','JOKER') then raise exception 'Esta carta não pode ser usada para recolher o lixo'; end if;
   select count(*) filter(where c->>'rank'=v_rank and coalesce(c->>'wild','false')<>'true'),
          count(*) filter(where coalesce(c->>'wild','false')='true')
   into v_natural_count,v_wild_count
   from jsonb_array_elements(v_hand) c;
   if exists(select 1 from jsonb_array_elements(v_discard) c where coalesce(c->>'wild','false')='true') then
     if v_natural_count<2 then
       raise exception 'O lixo está congelado: são necessárias duas cartas naturais do mesmo valor';
     end if;
   elsif v_natural_count<2 and not (v_natural_count>=1 and v_wild_count>=1)
      and not (v_natural_count>=1 and exists(select 1 from jsonb_array_elements(v_melds) m where m->>'rank'=v_rank)) then
     raise exception 'Para recolher o lixo, forme um jogo com a carta do topo';
   end if;
   v_hand := v_hand || v_discard;
   update canastra_private.card_state set discard_pile='[]'::jsonb,
     hands=jsonb_set(hands,array[v_player::text],v_hand),phase='discard',updated_at=now()
     where game_id=p_game_id;

 elsif p_action='discard' then
   if v_state.phase <> 'discard' then raise exception 'Compre uma carta antes de descartar'; end if;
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
   select min(c->>'rank') into v_rank from jsonb_array_elements(v_hand) c
     where c->>'id'=any(v_ids) and coalesce(c->>'wild','false')<>'true';
   if v_rank is null then raise exception 'Um jogo precisa de cartas naturais'; end if;
   select count(*) filter(where coalesce(c->>'wild','false')='true'),
          count(*) filter(where coalesce(c->>'wild','false')<>'true')
     into v_wild_count,v_natural_count
     from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids);
   if v_natural_count<2 or v_wild_count>3 or v_wild_count>v_natural_count then
     raise exception 'Use pelo menos duas cartas naturais e no máximo um curinga por carta natural';
   end if;
   if exists(select 1 from jsonb_array_elements(v_hand) c where c->>'id'=any(v_ids)
      and coalesce(c->>'wild','false')<>'true' and c->>'rank'<>v_rank) then
     raise exception 'As cartas naturais precisam ter o mesmo valor';
   end if;
   select coalesce(jsonb_agg(c.value order by c.ord),'[]'::jsonb) into v_selected
     from jsonb_array_elements(v_hand) with ordinality c(value,ord) where c.value->>'id'=any(v_ids);
   select coalesce(jsonb_agg(c.value),'[]'::jsonb) into v_new_hand
     from jsonb_array_elements(v_hand) c where c->>'id'<>all(v_ids);

   if exists(select 1 from jsonb_array_elements(v_selected) c
      where c->>'rank'='3' and c->>'suit' in ('hearts','diamonds')) then
     raise exception 'Três vermelhos não podem fazer parte de jogos comuns';
   end if;

   if not exists(select 1 from jsonb_array_elements(v_melds) m where coalesce(m->>'rank','')<>'RED3') then
     declare
       v_opening_total integer;
       v_opening_min integer;
       v_selected_points integer;
     begin
       select coalesce(sum(case when v_player=1 then player_one_score else player_two_score end),0)
       into v_opening_total
       from canastra_private.rounds where game_id=p_game_id;

       v_opening_min:=case when v_opening_total>=1500 then 90 else 15 end;

       select coalesce(sum(case
         when c->>'rank'='JOKER' then 50
         when c->>'rank' in ('A','2') then 20
         when c->>'rank' in ('8','9','10','J','Q','K') then 10
         else 5 end),0)
       into v_selected_points
       from jsonb_array_elements(v_selected) c;

       if v_selected_points<v_opening_min then
         raise exception 'A primeira baixada precisa somar pelo menos % pontos (seleção atual: %)',v_opening_min,v_selected_points;
       end if;
     end;
   end if;

   v_meld := jsonb_build_object('id',gen_random_uuid(),'rank',v_rank,'cards',v_selected);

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

  if jsonb_array_length(v_discard)>0 then
    v_top:=v_discard->(jsonb_array_length(v_discard)-1);
    v_rank:=v_top->>'rank';
    if coalesce(v_top->>'wild','false')<>'true' and v_rank not in ('3','JOKER') then
      select count(*) filter(where c->>'rank'=v_rank and coalesce(c->>'wild','false')<>'true'),
             count(*) filter(where coalesce(c->>'wild','false')='true')
      into v_natural_count,v_wild_count
      from jsonb_array_elements(v_hand) c;

      if exists(select 1 from jsonb_array_elements(v_discard) c where coalesce(c->>'wild','false')='true') then
        v_can_take:=v_natural_count>=2;
      else
        v_can_take:=v_natural_count>=2
          or (v_natural_count>=1 and v_wild_count>=1)
          or (v_natural_count>=1 and exists(select 1 from jsonb_array_elements(v_melds) m where m->>'rank'=v_rank));
      end if;
    end if;
  end if;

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

CREATE OR REPLACE FUNCTION public.canastra_start_card_game(p_game_id uuid, p_player_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_game canastra_private.games%rowtype; v_hash text; v_player smallint; v_cards jsonb; v_stock jsonb; v_h1 jsonb; v_h2 jsonb; v_d1 jsonb; v_d2 jsonb; v_next_turn smallint;
begin
 v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash);
 if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
 if v_game.player_two_token_hash is null then raise exception 'Aguardando o segundo jogador'; end if;
 v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
 if exists(select 1 from canastra_private.card_state where game_id=p_game_id) then
   return public.canastra_get_card_state(p_game_id,p_player_token);
 end if;
 select case when coalesce(max(round_number),0)%2=0 then 1 else 2 end into v_next_turn
 from canastra_private.rounds where game_id=p_game_id;
 select jsonb_agg(jsonb_build_object('id',x.id,'rank',x.rank,'suit',x.suit,'wild',x.wild) order by x.seq)
 into v_cards
 from (
  select row_number() over(order by random()) as seq,c.*
  from (
   select d||'-'||s||'-'||copy::text as id,d as rank,s as suit,(d = '2') as wild
   from generate_series(1,2) copy cross join (values ('A'),('2'),('3'),('4'),('5'),('6'),('7'),('8'),('9'),('10'),('J'),('Q'),('K')) r(d)
   cross join (values ('clubs'),('diamonds'),('hearts'),('spades')) su(s)
   union all select 'joker-'||copy::text,'JOKER','joker',true from generate_series(1,4) copy
  ) c
 ) x;
 select jsonb_agg(value order by ord) filter(where ord between 1 and 11),
        jsonb_agg(value order by ord) filter(where ord between 12 and 22),
        jsonb_agg(value order by ord) filter(where ord between 23 and 33),
        jsonb_agg(value order by ord) filter(where ord between 34 and 44),
        jsonb_agg(value order by ord) filter(where ord > 44)
 into v_h1,v_h2,v_d1,v_d2,v_stock
 from jsonb_array_elements(v_cards) with ordinality as t(value,ord);
 insert into canastra_private.card_state(game_id,status,turn_player,phase,stock,hands,dead_piles)
 values(p_game_id,'playing',v_next_turn,'draw',coalesce(v_stock,'[]'),jsonb_build_object('1',v_h1,'2',v_h2),jsonb_build_object('1',v_d1,'2',v_d2));
 perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
 return public.canastra_get_card_state(p_game_id,p_player_token);
end $function$;
