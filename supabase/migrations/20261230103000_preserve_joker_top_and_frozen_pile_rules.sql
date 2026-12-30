create or replace function public.canastra_discard_extends_meld(p_discard jsonb,p_melds jsonb)
returns boolean language plpgsql immutable set search_path=''
as $$
declare v_top jsonb; v_meld jsonb; v_discard_count integer;
begin
 if jsonb_typeof(coalesce(p_discard,'[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_discard,'[]'::jsonb))=0 then return false; end if;
 v_discard_count:=jsonb_array_length(p_discard);
 v_top:=p_discard->(v_discard_count-1);
 -- Preserve the established frozen-pile rule: a wild card buried in the pile
 -- blocks meld-only pickup, while the hand fallback is checked separately.
 if exists(select 1 from jsonb_array_elements(p_discard) with ordinality d(card,ord)
   where d.ord<v_discard_count and coalesce(d.card->>'wild','false')='true') then return false; end if;
 if (coalesce(v_top->>'wild','false')='true' and v_top->>'rank'<>'2') or v_top->>'rank'='JOKER' then return false; end if;
 for v_meld in select value from jsonb_array_elements(coalesce(p_melds,'[]'::jsonb)) loop
  if public.canastra_is_valid_sequence(coalesce(v_meld->'cards','[]'::jsonb)||jsonb_build_array(v_top)) then return true; end if;
 end loop;
 return false;
end;
$$;

create or replace function public.canastra_hand_can_meld_discard(p_hand jsonb,p_discard jsonb)
returns boolean language plpgsql immutable set search_path=''
as $$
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
$$;
