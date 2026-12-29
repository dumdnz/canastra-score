create or replace function public.canastra_is_valid_sequence(p_cards jsonb)
returns boolean
language plpgsql
immutable
set search_path to ''
as $$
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
        and (x.c->>'rank'='3' or x.c->>'suit' is distinct from v_suit)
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
          when 'A' then v_ace when '2' then 2 when '4' then 4 when '5' then 5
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
$$;

create or replace function public.canastra_discard_extends_meld(p_discard jsonb,p_melds jsonb)
returns boolean language plpgsql immutable set search_path to ''
as $$
declare v_top jsonb; v_meld jsonb;
begin
 if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
 v_top:=p_discard->(jsonb_array_length(p_discard)-1);
 if (coalesce(v_top->>'wild','false')='true' and v_top->>'rank'<>'2') or v_top->>'rank' in ('3','JOKER') then return false; end if;
 for v_meld in select value from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) loop
  if public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)||jsonb_build_array(v_top)) then return true; end if;
 end loop;
 return false;
end;
$$;

create or replace function public.canastra_hand_can_meld_discard(p_hand jsonb,p_discard jsonb)
returns boolean language plpgsql immutable set search_path to ''
as $$
declare v_top jsonb; v_cards jsonb; v_candidate jsonb; v_count integer; v_mask integer; v_mask_max integer;
begin
 if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
 v_top:=p_discard->(jsonb_array_length(p_discard)-1);
 if (coalesce(v_top->>'wild','false')='true' and v_top->>'rank'<>'2') or v_top->>'rank' in ('3','JOKER') or v_top->>'id' is null then return false; end if;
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
$$;
