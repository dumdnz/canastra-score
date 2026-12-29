create or replace function public.canastra_create_game(p_player_name text, p_player_token text, p_invite_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_game_id uuid;
begin
  if length(trim(coalesce(p_player_name,''))) not between 1 and 32
     or length(coalesce(p_player_token,'')) < 32
     or length(coalesce(p_invite_code,'')) < 8 then
    raise exception 'Dados inválidos para criar a partida';
  end if;
  insert into canastra_private.games(invite_code_hash,player_one_name,player_one_token_hash)
  values (
    encode(extensions.digest(convert_to(upper(p_invite_code),'UTF8'),'sha256'),'hex'),
    trim(p_player_name),
    encode(extensions.digest(convert_to(p_player_token,'UTF8'),'sha256'),'hex')
  ) returning id into v_game_id;
  return jsonb_build_object('game_id',v_game_id);
end $$;

create or replace function public.canastra_join_game(p_invite_code text,p_player_name text,p_player_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_game_id uuid;
begin
  if length(trim(coalesce(p_player_name,''))) not between 1 and 32
     or length(coalesce(p_player_token,'')) < 32
     or length(coalesce(p_invite_code,'')) < 8 then
    raise exception 'Dados inválidos para entrar na partida';
  end if;
  update canastra_private.games
  set player_two_name=trim(p_player_name),
      player_two_token_hash=encode(extensions.digest(convert_to(p_player_token,'UTF8'),'sha256'),'hex'),
      updated_at=now()
  where invite_code_hash=encode(extensions.digest(convert_to(upper(p_invite_code),'UTF8'),'sha256'),'hex')
    and player_two_token_hash is null
  returning id into v_game_id;
  if v_game_id is null then raise exception 'Código inválido ou partida já possui dois jogadores'; end if;
  return jsonb_build_object('game_id',v_game_id);
end $$;

create or replace function public.canastra_get_game(p_game_id uuid,p_player_token text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_game canastra_private.games%rowtype;
declare v_rounds jsonb;
declare v_token_hash text;
begin
  v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash);
  if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',r.id,'round_number',r.round_number,'player_one_score',r.player_one_score,
    'player_two_score',r.player_two_score,'note',r.note,'created_at',r.created_at
  ) order by r.round_number),'[]'::jsonb)
  into v_rounds from canastra_private.rounds r where r.game_id=p_game_id;
  return jsonb_build_object(
    'id',v_game.id,'player_one_name',v_game.player_one_name,'player_two_name',v_game.player_two_name,
    'target_score',v_game.target_score,'created_at',v_game.created_at,'updated_at',v_game.updated_at,'rounds',v_rounds
  );
end $$;

create or replace function public.canastra_add_round(p_game_id uuid,p_player_token text,p_player_one_score integer,p_player_two_score integer,p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_round_id uuid;
declare v_round_number integer;
declare v_token_hash text;
begin
  v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  perform 1 from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash)
  for update;
  if not found then raise exception 'Partida não encontrada ou acesso inválido'; end if;
  if p_player_one_score not between -500 and 5000 or p_player_two_score not between -500 and 5000 then
    raise exception 'Pontuação fora do intervalo permitido';
  end if;
  select coalesce(max(round_number),0)+1 into v_round_number
  from canastra_private.rounds where game_id=p_game_id;
  insert into canastra_private.rounds(game_id,round_number,player_one_score,player_two_score,note)
  values(p_game_id,v_round_number,p_player_one_score,p_player_two_score,nullif(trim(p_note),''))
  returning id into v_round_id;
  update canastra_private.games set updated_at=now() where id=p_game_id;
  return jsonb_build_object('round_id',v_round_id,'round_number',v_round_number);
end $$;

create or replace function public.canastra_update_round(p_game_id uuid,p_player_token text,p_round_id uuid,p_player_one_score integer,p_player_two_score integer,p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_token_hash text;
begin
  v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  if not exists(select 1 from canastra_private.games where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash)) then
    raise exception 'Partida não encontrada ou acesso inválido';
  end if;
  if p_player_one_score not between -500 and 5000 or p_player_two_score not between -500 and 5000 then
    raise exception 'Pontuação fora do intervalo permitido';
  end if;
  update canastra_private.rounds
  set player_one_score=p_player_one_score,player_two_score=p_player_two_score,
      note=nullif(trim(p_note),''),updated_at=now()
  where id=p_round_id and game_id=p_game_id;
  if not found then raise exception 'Rodada não encontrada'; end if;
  update canastra_private.games set updated_at=now() where id=p_game_id;
  return jsonb_build_object('success',true);
end $$;

create or replace function public.canastra_delete_round(p_game_id uuid,p_player_token text,p_round_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_token_hash text;
begin
  v_token_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  if not exists(select 1 from canastra_private.games where id=p_game_id and (player_one_token_hash=v_token_hash or player_two_token_hash=v_token_hash)) then
    raise exception 'Partida não encontrada ou acesso inválido';
  end if;
  delete from canastra_private.rounds where id=p_round_id and game_id=p_game_id;
  if not found then raise exception 'Rodada não encontrada'; end if;
  update canastra_private.rounds set round_number=-round_number where game_id=p_game_id;
  with numbered as (
    select id,row_number() over(order by -round_number) as new_number
    from canastra_private.rounds where game_id=p_game_id
  )
  update canastra_private.rounds r set round_number=n.new_number
  from numbered n where r.id=n.id;
  update canastra_private.games set updated_at=now() where id=p_game_id;
  return jsonb_build_object('success',true);
end $$;

revoke all on function public.canastra_create_game(text,text,text) from public;
revoke all on function public.canastra_join_game(text,text,text) from public;
revoke all on function public.canastra_get_game(uuid,text) from public;
revoke all on function public.canastra_add_round(uuid,text,integer,integer,text) from public;
revoke all on function public.canastra_update_round(uuid,text,uuid,integer,integer,text) from public;
revoke all on function public.canastra_delete_round(uuid,text,uuid) from public;
grant execute on function public.canastra_create_game(text,text,text) to anon,authenticated;
grant execute on function public.canastra_join_game(text,text,text) to anon,authenticated;
grant execute on function public.canastra_get_game(uuid,text) to anon,authenticated;
grant execute on function public.canastra_add_round(uuid,text,integer,integer,text) to anon,authenticated;
grant execute on function public.canastra_update_round(uuid,text,uuid,integer,integer,text) to anon,authenticated;
grant execute on function public.canastra_delete_round(uuid,text,uuid) to anon,authenticated;
