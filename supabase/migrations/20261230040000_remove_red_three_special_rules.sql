CREATE OR REPLACE FUNCTION public.canastra_is_valid_sequence(p_cards jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_total integer;
  v_two_count integer;
  v_mask integer;
  v_wild integer;
  v_natural integer;
  v_suit text;
  v_min integer;
  v_max integer;
  v_start integer;
  v_ace integer;
  v_rank text;
  v_value integer;
  v_values integer[];
begin
  if jsonb_typeof(coalesce(p_cards,'null'::jsonb)) <> 'array' then return false; end if;
  v_total:=jsonb_array_length(p_cards);
  if v_total<3 or v_total>13 then return false; end if;

  select count(*) into v_two_count
  from jsonb_array_elements(p_cards) c
  where c->>'rank'='2' and coalesce(c->>'wild','false')='true';

  -- A two marked as wild can be interpreted naturally as rank 2,
  -- or kept wild. Try every combination and accept any valid sequence.
  for v_mask in 0..((1<<v_two_count)-1) loop
    select
      count(*) filter(where coalesce(x.c->>'wild','false')='true'
        and not (x.c->>'rank'='2' and x.two_pos is not null
          and (v_mask & (1<<(x.two_pos-1)))<>0)),
      count(*) filter(where coalesce(x.c->>'wild','false')<>'true'
        or (x.c->>'rank'='2' and x.two_pos is not null
          and (v_mask & (1<<(x.two_pos-1)))<>0)),
      min(x.c->>'suit') filter(where coalesce(x.c->>'wild','false')<>'true'
        or (x.c->>'rank'='2' and x.two_pos is not null
          and (v_mask & (1<<(x.two_pos-1)))<>0))
    into v_wild,v_natural,v_suit
    from (
      select c, ord,
        case when c->>'rank'='2' and coalesce(c->>'wild','false')='true'
          then row_number() over(order by ord)::integer end as two_pos
      from jsonb_array_elements(p_cards) with ordinality t(c,ord)
      where c->>'rank'='2' and coalesce(c->>'wild','false')='true'
      union all
      select c, ord, null::integer
      from jsonb_array_elements(p_cards) with ordinality t(c,ord)
      where not (c->>'rank'='2' and coalesce(c->>'wild','false')='true')
    ) x;

    if v_natural<2 or v_wild>3 or v_wild>v_natural then continue; end if;

    if exists(
      select 1 from (
        select c, ord,
          case when c->>'rank'='2' and coalesce(c->>'wild','false')='true'
            then row_number() over(order by ord)::integer end as two_pos
        from jsonb_array_elements(p_cards) with ordinality t(c,ord)
        where c->>'rank'='2' and coalesce(c->>'wild','false')='true'
        union all
        select c, ord, null::integer
        from jsonb_array_elements(p_cards) with ordinality t(c,ord)
        where not (c->>'rank'='2' and coalesce(c->>'wild','false')='true')
      ) x
      where (coalesce(x.c->>'wild','false')<>'true'
          or (x.two_pos is not null and (v_mask & (1<<(x.two_pos-1)))<>0))
        and (x.c->>'suit' is distinct from v_suit)
    ) then continue; end if;

    foreach v_ace in array array[1,14] loop
      v_values:=array[]::integer[];
      for v_rank in
        select x.c->>'rank'
        from (
          select c, ord,
            case when c->>'rank'='2' and coalesce(c->>'wild','false')='true'
              then row_number() over(order by ord)::integer end as two_pos
          from jsonb_array_elements(p_cards) with ordinality t(c,ord)
          where c->>'rank'='2' and coalesce(c->>'wild','false')='true'
          union all
          select c, ord, null::integer
          from jsonb_array_elements(p_cards) with ordinality t(c,ord)
          where not (c->>'rank'='2' and coalesce(c->>'wild','false')='true')
        ) x
        where coalesce(x.c->>'wild','false')<>'true'
          or (x.two_pos is not null and (v_mask & (1<<(x.two_pos-1)))<>0)
      loop
        v_value:=case v_rank
          when 'A' then v_ace when '2' then 2 when '3' then 3 when '4' then 4 when '5' then 5
          when '6' then 6 when '7' then 7 when '8' then 8 when '9' then 9
          when '10' then 10 when 'J' then 11 when 'Q' then 12 when 'K' then 13
          else null end;
        if v_value is null then v_values:=array[]::integer[]; exit; end if;
        v_values:=array_append(v_values,v_value);
      end loop;

      if cardinality(v_values)=v_natural
        and (select count(distinct x) from unnest(v_values) x)=v_natural then
        v_min:=(select min(x) from unnest(v_values) x);
        v_max:=(select max(x) from unnest(v_values) x);
        v_start:=greatest(1,v_max-v_total+1);
        if v_start<=least(v_min,14-v_total+1) then return true; end if;
      end if;
    end loop;
  end loop;
  return false;
end;
$function$;

CREATE OR REPLACE FUNCTION public.canastra_discard_extends_meld(p_discard jsonb, p_melds jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v_top jsonb; v_meld jsonb;
begin
 if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
 v_top:=p_discard->(jsonb_array_length(p_discard)-1);
 if (coalesce(v_top->>'wild','false')='true' and v_top->>'rank'<>'2') or v_top->>'rank'='JOKER' then return false; end if;
 for v_meld in select value from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) loop
  if public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)||jsonb_build_array(v_top)) then return true; end if;
 end loop;
 return false;
end;
$function$;

CREATE OR REPLACE FUNCTION public.canastra_hand_can_meld_discard(p_hand jsonb, p_discard jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v_top jsonb; v_cards jsonb; v_candidate jsonb; v_count integer; v_mask integer; v_mask_max integer;
begin
 if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
 v_top:=p_discard->(jsonb_array_length(p_discard)-1);
 if (coalesce(v_top->>'wild','false')='true' and v_top->>'rank'<>'2') or v_top->>'rank'='JOKER' or v_top->>'id' is null then return false; end if;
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
   if jsonb_array_length(v_melds)>0 then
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
       ;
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
$function$


create or replace function public.canastra_score_cards(p_melds jsonb,p_hand jsonb,p_dead_taken boolean,p_went_out boolean)
returns integer language sql immutable set search_path to ''
as $$
with meld_cards as (
 select c.value as card from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) m
 cross join lateral jsonb_array_elements(coalesce(m.value->'cards','[]'::jsonb)) c
), meld_bonus as (
 select coalesce(sum(case when jsonb_array_length(value->'cards')>=7 then
   case when not exists(select 1 from jsonb_array_elements(value->'cards') x where coalesce(x->>'wild','false')='true')
   then 500 else 300 end else 0 end),0)::int as bonus
 from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb))
), hand_cards as (
 select value as card from jsonb_array_elements(coalesce(p_hand,'[]'::jsonb))
), meld_points as (
 select coalesce(sum(case when card->>'rank'='JOKER' then 50
   when card->>'rank' in ('A','2') then 20
   when card->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int as points
 from meld_cards
), hand_points as (
 select coalesce(sum(case when card->>'rank'='JOKER' then 50
   when card->>'rank' in ('A','2') then 20
   when card->>'rank' in ('8','9','10','J','Q','K') then 10 else 5 end),0)::int as points
 from hand_cards
)
select meld_points.points+meld_bonus.bonus-hand_points.points
 - case when p_dead_taken then 0 else 100 end
 + case when p_went_out then 100 else 0 end
from meld_points,hand_points,meld_bonus;
$$;