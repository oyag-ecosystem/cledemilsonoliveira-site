-- Initial individual commission: 12.5% of the actual paid base package price.
-- Existing grouped rewards and renewal amounts remain unchanged.
CREATE OR REPLACE FUNCTION public.co_aspa_reward_rate(p_visits smallint, p_title text, p_cents bigint, p_kind text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 select case
 when p_visits=4 and lower(btrim(p_title))='pacote mensal' and p_cents>0 then case p_kind when 'initial' then ((p_cents+4)/8)::int when 'renewal' then 500 else 0 end
 when p_visits=2 and lower(btrim(p_title))='pacote quinzenal' and p_cents>0 then case p_kind when 'initial' then ((p_cents+4)/8)::int when 'renewal' then 250 else 0 end
 else 0 end;
$function$;
ALTER TABLE public.co_aspa_partner_payouts DROP CONSTRAINT co_aspa_partner_amount_kind;
ALTER TABLE public.co_aspa_partner_payouts ADD CONSTRAINT co_aspa_partner_amount_kind CHECK (
 (reward_kind='initial' AND ((cardinality(qualifying_orders)=1 AND amount_cents>0) OR (cardinality(qualifying_orders)=4 AND amount_cents BETWEEN 5000 AND 10000 AND amount_cents%1250=0))) OR
 (reward_kind='renewal' AND cardinality(qualifying_orders)=4 AND amount_cents BETWEEN 1000 AND 2000 AND amount_cents%250=0)
);
DO $$ BEGIN
 IF public.co_aspa_reward_rate(4::smallint,'Pacote mensal',100,'initial')<>13 OR public.co_aspa_reward_rate(4::smallint,'Pacote mensal',9990,'initial')<>1249 OR public.co_aspa_reward_rate(2::smallint,'Pacote quinzenal',12500,'initial')<>1563 OR public.co_aspa_reward_rate(4::smallint,'Pacote mensal',20000,'initial')<>2500 OR public.co_aspa_reward_rate(4::smallint,'Outro',100,'initial')<>0 OR public.co_aspa_reward_rate(4::smallint,'Pacote mensal',100,'renewal')<>500 OR public.co_aspa_reward_rate(2::smallint,'Pacote quinzenal',100,'renewal')<>250 THEN RAISE EXCEPTION 'Commission regression test failed'; END IF;
 IF has_function_privilege('anon','public.co_aspa_reward_rate(smallint,text,bigint,text)','EXECUTE') OR has_function_privilege('authenticated','public.co_aspa_reward_rate(smallint,text,bigint,text)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected public execution'; END IF;
END $$;
