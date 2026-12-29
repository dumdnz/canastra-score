create or replace function public.canastra_add_to_meld(
  p_game_id uuid,
  p_player_token text,
  p_meld_id text,
  p_card_ids jsonb
)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_hash text;
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_player smallint;
  v_hand jsonb;
  v_melds jsonb;
  v_meld jsonb;
  v_cards jsonb;
  v_rank text;
  v_ids text[];
  v_count int;
  v_wild int;
  v_natural int;
  v_new_hand jsonb;
  v_new_meld jsonb;
  v_i int;
  v_existing_wild int;
  v_existing_natural int;
  v_dead jsonb;
  v_canasta_count int;
  v_p1_score int;
  v_p2_score int;
  v_result jsonb;
begin
  if jsonb_typeof(coalesce(p_card_ids,'null'::jsonb))<>'array'
     or jsonb_array_length(p_card_ids)<1 then
    raise exception 'Selecione ao menos uma carta';
  end if;

  v_hash:=encode(extensions.digest(convert_to(coalesce(p_player_token,''),'UTF8'),'sha256'),'hex');
  select * into v_game
  from canastra_private.games
  where id=p_game_id and (player_one_token_hash=v_hash or player_two_token_hash=v_hash);
  if not found then raise exception 'Partida ou acesso inválido'; end if;

  v_player:=case when v_game.player_one_token_hash=v_hash then 1 else 2 end;
  select * into v_state
  from canastra_private.card_state
  where game_id=p_game_id
  for update;

  if not found or v_state.status<>'playing'
     or v_state.turn_player<>v_player or v_state.phase<>'discard' then
    raise exception 'Ação indisponível neste momento';
  end if;

  v_hand:=coalesce(v_state.hands->v_player::text,'[]'::jsonb);
  v_melds:=coalesce(v_state.melds->v_player::text,'[]'::jsonb);

  select ord-1,value into v_i,v_meld
  from jsonb_array_elements(v_melds) with ordinality t(value,ord)
  where value->>'id'=p_meld_id;
  if v_meld is null then raise exception 'Jogo não encontrado'; end if;
  v_rank:=v_meld->>'rank';

  select array_agg(value) into v_ids from jsonb_array_elements_text(p_card_ids);
  if (select count(distinct x) from unnest(v_ids) x)<>cardinality(v_ids) then
    raise exception 'Carta repetida';
  end if;

  select count(*),
         count(*) filter(where coalesce(c->>'wild','false')='true'),
         count(*) filter(where coalesce(c->>'wild','false')<>'true')
  into v_count,v_wild,v_natural
  from jsonb_array_elements(v_hand) c
  where c->>'id'=any(v_ids);

  if v_count<>cardinality(v_ids) then raise exception 'Carta não está na sua mão'; end if;
  if exists(
    select 1 from jsonb_array_elements(v_hand) c
    where c->>'id'=any(v_ids)
      and coalesce(c->>'wild','false')<>'true'
      and c->>'rank'<>v_rank
  ) then
    raise exception 'Só é possível acrescentar cartas do mesmo valor ao jogo';
  end if;

  select count(*) filter(where coalesce(c->>'wild','false')='true'),
         count(*) filter(where coalesce(c->>'wild','false')<>'true')
  into v_existing_wild,v_existing_natural
  from jsonb_array_elements(v_meld->'cards') c;

  if v_existing_wild+v_wild>3 then raise exception 'Uma canastra pode ter no máximo três curingas'; end if;
  if v_existing_natural+v_natural<2
     or v_existing_natural+v_natural<v_existing_wild+v_wild then
    raise exception 'O jogo precisa manter duas cartas naturais e não pode ter mais curingas que naturais';
  end if;

  select coalesce(jsonb_agg(c.value order by c.ord),'[]'::jsonb)
  into v_cards
  from jsonb_array_elements(v_hand) with ordinality c(value,ord)
  where c.value->>'id'=any(v_ids);

  select coalesce(jsonb_agg(c.value),'[]'::jsonb)
  into v_new_hand
  from jsonb_array_elements(v_hand) c
  where c->>'id'<>all(v_ids);

  v_new_meld:=jsonb_set(v_meld,'{cards}',(v_meld->'cards')||v_cards);
  v_melds:=jsonb_set(v_melds,array[v_i::text],v_new_meld);

  if jsonb_array_length(v_new_hand)=0
     and not coalesce((v_state.dead_taken->>v_player::text)::boolean,false) then
    v_dead:=coalesce(v_state.dead_piles->v_player::text,'[]'::jsonb);
    if jsonb_array_length(v_dead)=0 then raise exception 'Morto indisponível'; end if;

    update canastra_private.card_state
    set hands=jsonb_set(hands,array[v_player::text],v_dead),
        dead_taken=jsonb_set(dead_taken,array[v_player::text],'true'::jsonb),
        dead_piles=jsonb_set(dead_piles,array[v_player::text],'[]'::jsonb),
        melds=jsonb_set(melds,array[v_player::text],v_melds),
        phase='discard',
        updated_at=now()
    where game_id=p_game_id;

    perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
    return public.canastra_get_card_state(p_game_id,p_player_token);
  end if;

  if jsonb_array_length(v_new_hand)=0 then
    select count(*) into v_canasta_count
    from jsonb_array_elements(v_melds) m
    where jsonb_array_length(m->'cards')>=7;
    if v_canasta_count=0 then
      raise exception 'Para bater, você precisa ter pelo menos uma canastra';
    end if;

    v_p1_score:=public.canastra_score_cards(
      case when v_player=1 then v_melds else v_state.melds->'1' end,
      case when v_player=1 then v_new_hand else v_state.hands->'1' end,
      coalesce((v_state.dead_taken->>'1')::boolean,false),v_player=1
    );
    v_p2_score:=public.canastra_score_cards(
      case when v_player=2 then v_melds else v_state.melds->'2' end,
      case when v_player=2 then v_new_hand else v_state.hands->'2' end,
      coalesce((v_state.dead_taken->>'2')::boolean,false),v_player=2
    );
    v_result:=jsonb_build_object(
      'winner',case when v_player=1 then v_game.player_one_name else v_game.player_two_name end,
      'player_one_total',v_p1_score,
      'player_two_total',v_p2_score
    );

    insert into canastra_private.rounds(
      game_id,round_number,player_one_score,player_two_score,note,
      player_one_submitted,player_two_submitted
    )
    select p_game_id,coalesce(max(round_number),0)+1,v_p1_score,v_p2_score,
           'Jogo de cartas',true,true
    from canastra_private.rounds where game_id=p_game_id;

    update canastra_private.card_state
    set status='finished',
        phase='finished',
        hands=jsonb_set(hands,array[v_player::text],v_new_hand),
        melds=jsonb_set(melds,array[v_player::text],v_melds),
        round_result=v_result,
        updated_at=now()
    where game_id=p_game_id;

    perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
    return public.canastra_get_card_state(p_game_id,p_player_token);
  end if;

  update canastra_private.card_state
  set hands=jsonb_set(hands,array[v_player::text],v_new_hand),
      melds=jsonb_set(melds,array[v_player::text],v_melds),
      updated_at=now()
  where game_id=p_game_id;

  perform realtime.send(jsonb_build_object('changed_at',now()),'game_updated','canastra:'||p_game_id::text,false);
  return public.canastra_get_card_state(p_game_id,p_player_token);
end;
$function$;
