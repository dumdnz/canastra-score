alter table canastra_private.rounds
  add column if not exists player_one_submitted boolean not null default true,
  add column if not exists player_two_submitted boolean not null default true,
  add column if not exists player_one_details jsonb not null default '{}'::jsonb,
  add column if not exists player_two_details jsonb not null default '{}'::jsonb;

create or replace function public.canastra_get_game(p_game_id uuid,p_player_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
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
  'player_one_details',r.player_one_details,'player_two_details',r.player_two_details
 ) order by r.round_number),'[]'::jsonb)
 into v_rounds from canastra_private.rounds r where r.game_id=p_game_id;
 return jsonb_build_object('id',v_game.id,'player_one_name',v_game.player_one_name,
  'player_two_name',v_game.player_two_name,'target_score',v_game.target_score,
  'created_at',v_game.created_at,'updated_at',v_game.updated_at,
  'is_player_one',v_is_player_one,'rounds',v_rounds);
end $$;

create or replace function public.canastra_submit_player_round(
 p_game_id uuid,p_player_token text,p_score integer,p_details jsonb,p_note text default null,p_round_id uuid default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_game canastra_private.games%rowtype;
declare v_round canastra_private.rounds%rowtype;
declare v_token_hash text;
declare v_is_one boolean;
begin
 v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
 select * into v_game from canastra_private.games
 where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash) for update;
 if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
 v_is_one := v_game.player_one_token_hash = v_token_hash;
 if p_score not between -500 and 5000 then raise exception 'Pontuação fora do intervalo permitido'; end if;
 if p_round_id is not null then
  select * into v_round from canastra_private.rounds where id=p_round_id and game_id=p_game_id for update;
  if not found then raise exception 'Rodada não encontrada'; end if;
 else
  select * into v_round from canastra_private.rounds
  where game_id=p_game_id and (not player_one_submitted or not player_two_submitted)
  order by round_number desc limit 1 for update;
  if not found then
   insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,player_one_submitted,player_two_submitted)
   select p_game_id,coalesce(max(round_number),0)+1,0,0,false,false from canastra_private.rounds where game_id=p_game_id
   returning * into v_round;
  end if;
 end if;
 if v_is_one then
  update canastra_private.rounds set player_one_score=p_score,player_one_submitted=true,
   player_one_details=coalesce(p_details,'{}'::jsonb),note=coalesce(nullif(trim(p_note),''),note),updated_at=now()
  where id=v_round.id;
 else
  update canastra_private.rounds set player_two_score=p_score,player_two_submitted=true,
   player_two_details=coalesce(p_details,'{}'::jsonb),note=coalesce(nullif(trim(p_note),''),note),updated_at=now()
  where id=v_round.id;
 end if;
 update canastra_private.games set updated_at=now() where id=p_game_id;
 return jsonb_build_object('round_id',v_round.id,'round_number',v_round.round_number);
end $$;
revoke all on function public.canastra_submit_player_round(uuid,text,integer,jsonb,text,uuid) from public,authenticated;
grant execute on function public.canastra_submit_player_round(uuid,text,integer,jsonb,text,uuid) to anon;
