CREATE OR REPLACE FUNCTION public.canastra_get_game(p_game_id uuid, p_player_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_game canastra_private.games%rowtype;
declare v_rounds jsonb;
declare v_token_hash text;
declare v_is_player_one boolean;
begin
 v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games
 where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash);
 if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
 v_is_player_one := v_game.player_one_token_hash = v_token_hash;
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',r.id,'round_number',r.round_number,'player_one_score',r.player_one_score,
  'player_two_score',r.player_two_score,'note',r.note,'created_at',r.created_at,
  'player_one_submitted',r.player_one_submitted,'player_two_submitted',r.player_two_submitted,
  'player_one_details',case when v_is_player_one then r.player_one_details else null end,
  'player_two_details',case when not v_is_player_one then r.player_two_details else null end
 ) order by r.round_number),'[]'::jsonb)
 into v_rounds from canastra_private.rounds r where r.game_id=p_game_id;
 return jsonb_build_object(
  'id',v_game.id,'player_one_name',v_game.player_one_name,'player_two_name',v_game.player_two_name,
  'target_score',v_game.target_score,'created_at',v_game.created_at,'updated_at',v_game.updated_at,
  'is_player_one',v_is_player_one,'rounds',v_rounds
 );
end $function$
;
CREATE OR REPLACE FUNCTION public.canastra_start_card_game(p_game_id uuid, p_player_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_game canastra_private.games%rowtype; v_hash text; v_player smallint; v_cards jsonb; v_stock jsonb; v_h1 jsonb; v_h2 jsonb; v_d1 jsonb; v_d2 jsonb; v_next_turn smallint;
begin
 v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash) for update;
 if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
 if v_game.player_two_token_hash is null then raise exception 'Aguardando o segundo jogador'; end if;
 v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
 if exists(select 1 from canastra_private.card_state where game_id=p_game_id) then
   return public.canastra_get_card_state(p_game_id,p_player_token);
 end if;
 select case when count(*)%2=0 then 1 else 2 end into v_next_turn
 from canastra_private.rounds where game_id=p_game_id and note in ('Jogo de cartas','Monte esgotado');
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
end $function$
;