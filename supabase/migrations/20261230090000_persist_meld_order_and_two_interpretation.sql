-- Persist ordered meld cards and preserve the natural/wild interpretation of twos.
create or replace function public.canastra_normalize_sequence_cards(p_cards jsonb)
returns jsonb
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_two_count integer;
  v_mask integer;
  v_two_pos integer;
  v_card jsonb;
  v_cards jsonb;
  v_ord bigint;
begin
  if jsonb_typeof(coalesce(p_cards, 'null'::jsonb)) <> 'array' then
    return coalesce(p_cards, '[]'::jsonb);
  end if;

  select count(*) into v_two_count
  from jsonb_array_elements(p_cards) c
  where c->>'rank' = '2' and coalesce(c->>'wild', 'false') = 'true';

  -- Prefer the maximum number of natural twos whenever the complete
  -- sequence remains valid. Remaining twos retain their wild meaning.
  for v_mask in reverse ((1 << v_two_count) - 1)..0 loop
    v_two_pos := 0;
    v_cards := '[]'::jsonb;

    for v_card, v_ord in
      select c, ord
      from jsonb_array_elements(p_cards) with ordinality as t(c, ord)
      order by ord
    loop
      if v_card->>'rank' = '2' and coalesce(v_card->>'wild', 'false') = 'true' then
        v_two_pos := v_two_pos + 1;
        if (v_mask & (1 << (v_two_pos - 1))) <> 0 then
          v_card := jsonb_set(v_card, '{wild}', 'false'::jsonb, true);
        end if;
      end if;
      v_cards := v_cards || jsonb_build_array(v_card);
    end loop;

    if public.canastra_is_valid_sequence(v_cards) then
      return v_cards;
    end if;
  end loop;

  return p_cards;
end;
$function$;

create or replace function public.canastra_discard_extends_meld(p_discard jsonb, p_melds jsonb)
returns boolean
language plpgsql
immutable
set search_path to ''
as $function$
declare
  v_top jsonb;
  v_meld jsonb;
  v_discard_count integer;
begin
  if jsonb_typeof(coalesce(p_discard, '[]'::jsonb)) <> 'array'
     or jsonb_array_length(coalesce(p_discard, '[]'::jsonb)) = 0 then
    return false;
  end if;

  v_discard_count := jsonb_array_length(p_discard);
  v_top := p_discard->(v_discard_count - 1);

  -- A wild card buried below the top freezes meld-only pickup.
  -- A hand-formed sequence is still checked separately by the fallback.
  if exists (
    select 1
    from jsonb_array_elements(p_discard) with ordinality d(card, ord)
    where d.ord < v_discard_count
      and coalesce(d.card->>'wild', 'false') = 'true'
  ) then
    return false;
  end if;

  if (coalesce(v_top->>'wild', 'false') = 'true' and v_top->>'rank' <> '2')
     or v_top->>'rank' = 'JOKER' then
    return false;
  end if;

  for v_meld in
    select value from jsonb_array_elements(coalesce(p_melds, '[]'::jsonb))
  loop
    if public.canastra_is_valid_sequence(
      coalesce(v_meld->'cards', '[]'::jsonb) || jsonb_build_array(v_top)
    ) then
      return true;
    end if;
  end loop;

  return false;
end;
$function$;

create or replace function public.canastra_normalize_card_state_melds()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_player text;
  v_meld jsonb;
  v_cards jsonb;
  v_player_melds jsonb;
  v_normalized_melds jsonb;
  v_all_melds jsonb;
begin
  v_all_melds := coalesce(new.melds, '{}'::jsonb);

  foreach v_player in array array['1', '2'] loop
    v_player_melds := coalesce(v_all_melds->v_player, '[]'::jsonb);
    if jsonb_typeof(v_player_melds) = 'array' then
      v_normalized_melds := '[]'::jsonb;
      for v_meld in select value from jsonb_array_elements(v_player_melds) loop
        v_cards := public.canastra_normalize_sequence_cards(
          coalesce(v_meld->'cards', '[]'::jsonb)
        );
        v_normalized_melds := v_normalized_melds ||
          jsonb_build_array(jsonb_set(v_meld, '{cards}', v_cards, true));
      end loop;
      v_all_melds := jsonb_set(v_all_melds, array[v_player], v_normalized_melds, true);
    end if;
  end loop;

  new.melds := v_all_melds;
  return new;
end;
$function$;

drop trigger if exists canastra_normalize_card_state_melds on canastra_private.card_state;
create trigger canastra_normalize_card_state_melds
before insert or update of melds on canastra_private.card_state
for each row execute function public.canastra_normalize_card_state_melds();

create or replace function public.canastra_score_cards(
  p_melds jsonb,
  p_hand jsonb,
  p_dead_taken boolean,
  p_went_out boolean
)
returns integer
language sql
immutable
set search_path to ''
as $function$
with normalized_melds as (
  select jsonb_set(
    m.value,
    '{cards}',
    public.canastra_normalize_sequence_cards(coalesce(m.value->'cards', '[]'::jsonb)),
    true
  ) as meld
  from jsonb_array_elements(coalesce(p_melds, '[]'::jsonb)) m
),
meld_cards as (
  select c.value as card
  from normalized_melds m
  cross join lateral jsonb_array_elements(coalesce(m.meld->'cards', '[]'::jsonb)) c
),
meld_bonus as (
  select coalesce(sum(
    case when jsonb_array_length(meld->'cards') >= 7 then
      case when not exists (
        select 1
        from jsonb_array_elements(meld->'cards') x
        where coalesce(x->>'wild', 'false') = 'true'
      ) then 200 else 100 end
    else 0 end
  ), 0)::int as bonus
  from normalized_melds
),
hand_cards as (
  select value as card
  from jsonb_array_elements(coalesce(p_hand, '[]'::jsonb))
),
meld_points as (
  select coalesce(sum(
    case
      when card->>'rank' = 'JOKER' then 20
      when card->>'rank' = 'A' then 15
      when card->>'rank' = '2' then 10
      when card->>'rank' in ('8', '9', '10', 'J', 'Q', 'K') then 10
      else 5
    end
  ), 0)::int as points
  from meld_cards
),
hand_points as (
  select coalesce(sum(
    case
      when card->>'rank' = 'JOKER' then 20
      when card->>'rank' = 'A' then 15
      when card->>'rank' = '2' then 10
      when card->>'rank' in ('8', '9', '10', 'J', 'Q', 'K') then 10
      else 5
    end
  ), 0)::int as points
  from hand_cards
)
select meld_points.points + meld_bonus.bonus - hand_points.points
  - case when p_dead_taken then 0 else 100 end
  + case when p_went_out then 100 else 0 end
from meld_points, hand_points, meld_bonus;
$function$;

create or replace function public.canastra_reorder_meld(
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
  v_game canastra_private.games%rowtype;
  v_state canastra_private.card_state%rowtype;
  v_hash text;
  v_player smallint;
  v_melds jsonb;
  v_meld jsonb;
  v_meld_index integer;
  v_card_count integer;
  v_id_count integer;
  v_distinct_count integer;
  v_found_count integer;
  v_ordered_cards jsonb;
begin
  if jsonb_typeof(coalesce(p_card_ids, 'null'::jsonb)) <> 'array' then
    raise exception 'Ordem de cartas inválida';
  end if;

  v_hash := encode(extensions.digest(convert_to(coalesce(p_player_token, ''), 'UTF8'), 'sha256'), 'hex');
  select * into v_game
  from canastra_private.games
  where id = p_game_id
    and (player_one_token_hash = v_hash or player_two_token_hash = v_hash);

  if not found then
    raise exception 'Partida não encontrada ou acesso inválido';
  end if;

  v_player := case when v_game.player_one_token_hash = v_hash then 1 else 2 end;

  select * into v_state
  from canastra_private.card_state
  where game_id = p_game_id
  for update;

  if not found or v_state.status <> 'playing' then
    raise exception 'A organização só pode ser alterada durante uma rodada ativa';
  end if;

  v_melds := coalesce(v_state.melds->v_player::text, '[]'::jsonb);
  select ord - 1, value
  into v_meld_index, v_meld
  from jsonb_array_elements(v_melds) with ordinality as t(value, ord)
  where value->>'id' = p_meld_id;

  if v_meld is null then
    raise exception 'Jogo não encontrado';
  end if;

  v_card_count := jsonb_array_length(coalesce(v_meld->'cards', '[]'::jsonb));
  select count(*), count(distinct value)
  into v_id_count, v_distinct_count
  from jsonb_array_elements_text(p_card_ids);

  if v_id_count <> v_card_count or v_distinct_count <> v_card_count then
    raise exception 'A nova ordem precisa conter cada carta do jogo exatamente uma vez';
  end if;

  select coalesce(jsonb_agg(c.value order by ids.ord), '[]'::jsonb), count(c.value)
  into v_ordered_cards, v_found_count
  from jsonb_array_elements_text(p_card_ids) with ordinality as ids(value, ord)
  join lateral jsonb_array_elements(coalesce(v_meld->'cards', '[]'::jsonb)) as c(value)
    on c.value->>'id' = ids.value;

  if v_found_count <> v_card_count then
    raise exception 'A nova ordem contém cartas que não pertencem a este jogo';
  end if;

  if not public.canastra_is_valid_ordered_sequence(v_ordered_cards) then
    raise exception 'A ordem precisa respeitar uma sequência válida do mesmo naipe';
  end if;

  v_ordered_cards := public.canastra_normalize_sequence_cards(v_ordered_cards);
  v_meld := jsonb_set(v_meld, '{cards}', v_ordered_cards, true) || jsonb_build_object('ordered', true);
  v_melds := jsonb_set(v_melds, array[v_meld_index::text], v_meld, true);

  update canastra_private.card_state
  set melds = jsonb_set(coalesce(melds, '{}'::jsonb), array[v_player::text], v_melds, true),
      updated_at = now()
  where game_id = p_game_id;

  perform realtime.send(
    jsonb_build_object('changed_at', now()),
    'game_updated',
    'canastra:' || p_game_id::text,
    false
  );

  return public.canastra_get_card_state(p_game_id, p_player_token);
end;
$function$;

revoke all on function public.canastra_normalize_sequence_cards(jsonb) from public;
grant execute on function public.canastra_normalize_sequence_cards(jsonb) to anon, authenticated;

revoke all on function public.canastra_reorder_meld(uuid, text, text, jsonb) from public;
grant execute on function public.canastra_reorder_meld(uuid, text, text, jsonb) to anon, authenticated;

-- Normalize existing active and historical meld records without changing card ownership.
update canastra_private.card_state
set melds = melds
where melds is not null;
