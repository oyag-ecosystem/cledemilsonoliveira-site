-- 12.5% on each eligible first purchase; renewal rules unchanged.
-- Keep legacy four-person initial payouts valid and prevent duplicate credits.
ALTER TABLE public.co_aspa_partner_payouts DROP CONSTRAINT co_aspa_partner_amount_kind;
ALTER TABLE public.co_aspa_partner_payouts ADD CONSTRAINT co_aspa_partner_amount_kind CHECK (
  (reward_kind='initial' AND ((cardinality(qualifying_orders)=1 AND amount_cents IN (2500,1563)) OR (cardinality(qualifying_orders)=4 AND amount_cents BETWEEN 5000 AND 10000 AND amount_cents%1250=0)))
  OR (reward_kind='renewal' AND cardinality(qualifying_orders)=4 AND amount_cents BETWEEN 1000 AND 2000 AND amount_cents%250=0)
);

CREATE OR REPLACE FUNCTION public.co_aspa_reward_rate(p_visits smallint, p_title text, p_cents bigint, p_kind text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 select case
 when p_visits=4 and lower(btrim(p_title))='pacote mensal' and p_cents=20000 then case p_kind when 'initial' then ((p_cents+4)/8)::int when 'renewal' then 500 else 0 end
 when p_visits=2 and lower(btrim(p_title))='pacote quinzenal' and p_cents=12500 then case p_kind when 'initial' then ((p_cents+4)/8)::int when 'renewal' then 250 else 0 end
 else 0 end;
$function$;

CREATE OR REPLACE FUNCTION public.co_aspa_partner_groups(p_partner uuid, p_kind text, p_cycle date)
 RETURNS TABLE(group_index bigint, order_ids uuid[], amount_cents bigint)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 with free as (
 select q.*, (row_number() over(order by q.paid_at,q.order_id)-1)/(case when p_kind='initial' then 1 else 4 end) as g
 from public.co_aspa_partner_candidates(p_partner,p_kind,p_cycle) q
 where not exists(select 1 from public.co_aspa_partner_payouts p
 cross join lateral unnest(p.qualifying_orders) as oid(order_id)
 join public.co_aspa_club_orders x on x.order_id=oid.order_id
 where p.member_id=p_partner and p.reward_kind=p_kind and p.state in ('paid','prepared')
 and (p_kind='initial' or p.cycle=p_cycle) and x.member_id=q.member_id)
 )
 select g,array_agg(order_id order by paid_at,order_id),sum(rate) from free group by g having count(*)=(case when p_kind='initial' then 1 else 4 end) order by g;
$function$;

CREATE OR REPLACE FUNCTION public.co_aspa_partner_totals(p_partner uuid, p_kind text, p_cycle date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 with q as (select * from public.co_aspa_partner_candidates(p_partner,p_kind,p_cycle)),
 pending as (select coalesce(sum(g.amount_cents),0) as amt from public.co_aspa_partner_groups(p_partner,p_kind,p_cycle) g),
 payouts as (
 select p.*, (select count(*) from q where q.order_id=any(p.qualifying_orders))=cardinality(p.qualifying_orders)
 and (select coalesce(sum(case when p.reward_kind='initial' and cardinality(p.qualifying_orders)=4 and q.rate=1563 then 1250 else q.rate end),0) from q where q.order_id=any(p.qualifying_orders))=p.amount_cents as valid
 from public.co_aspa_partner_payouts p where p.member_id=p_partner and p.reward_kind=p_kind and p.state in ('paid','prepared') and (p_kind='initial' or p.cycle=p_cycle)),
 totals as (select coalesce(sum(amount_cents) filter(where state='paid'),0) paid,
 coalesce(sum(amount_cents) filter(where state='prepared'),0) prepared,
 coalesce(sum(amount_cents) filter(where valid),0) valid_amount,
 coalesce(sum(amount_cents) filter(where not valid),0) adjustment from payouts)
 select jsonb_build_object('confirmed',(select count(*) from q),'earned_cents',totals.valid_amount+pending.amt,
 'paid_cents',totals.paid,'prepared_cents',totals.prepared,
 'available_cents',case when totals.adjustment=0 and (p_kind='initial' or p_cycle < date_trunc('month',now() at time zone 'America/Sao_Paulo')::date) then pending.amt else 0 end,
 'adjustment_cents',totals.adjustment,'unlocked',(select count(*) from q)>=4,
 'groups_ready',(select count(*) from public.co_aspa_partner_groups(p_partner,p_kind,p_cycle)),
 'remaining',case when p_kind='initial' then 0 else (select count(*) from q where not exists(select 1 from payouts p where q.order_id=any(p.qualifying_orders)))%4 end)
 from totals,pending;
$function$;

CREATE OR REPLACE FUNCTION public.co_aspa_partner_admin(p_action text, p_data jsonb, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare prof public.co_aspa_club_profiles%rowtype; pay public.co_aspa_partner_payouts%rowtype; c record; mid uuid; d date; vref text; cid uuid; grp int; ids uuid[]; kind text; amt bigint; init jsonb;
begin
 if not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='admin_prepare_pix' then
   select p.* into prof from public.co_aspa_club_profiles p join public.co_aspa_club_members m on m.user_id=p.member_id where m.code=(p_data->>'member_code')::uuid and p.mode='partner';
   if not found or prof.pix_key is null then raise exception 'Parceiro deve cadastrar uma chave Pix aleatória';end if;
   kind:=p_data->>'reward_kind';
   if kind not in('initial','renewal') or kind is null then raise exception 'Escolha o tipo de comissão';end if;
   if exists(select 1 from public.co_aspa_partner_payouts where member_id=prof.member_id and state='prepared') then raise exception 'Já existe um Pix preparado para o parceiro';end if;
   if kind='initial' then
     d:=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date;
     init:=public.co_aspa_partner_initial_summary(prof.member_id);
   else
     d:=(p_data->>'cycle')::date;
     if d is null or d<>date_trunc('month',d)::date or d>=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date then raise exception 'A competência deve estar encerrada';end if;
     init:=public.co_aspa_partner_totals(prof.member_id,'renewal',d);
   end if;
   if (init->>'available_cents')::bigint<=0 then raise exception 'Não há comissão disponível ou há ajuste pendente';end if;
   select g.order_ids,g.amount_cents into ids,amt from public.co_aspa_partner_groups(prof.member_id,kind,d) g order by g.group_index limit 1;
   if not found or cardinality(ids)<>(case when kind='initial' then 1 else 4 end) then raise exception 'Comissão indisponível ou grupo incompleto';end if;
   select coalesce(max(group_no),0)+1 into grp from public.co_aspa_partner_payouts where member_id=prof.member_id and cycle=d;
   insert into public.co_aspa_partner_payouts(member_id,cycle,group_no,pix_key,qualifying_orders,prepared_by,reward_kind,amount_cents) values(prof.member_id,d,grp,prof.pix_key,ids,p_actor,kind,amt) returning * into pay;
   return jsonb_build_object('ok',true,'id',pay.id);
 end if;
 select * into pay from public.co_aspa_partner_payouts where id=(p_data->>'id')::uuid;
 if not found then raise exception 'Repasse não encontrado';end if;
 if p_action='admin_cancel_pix' then
   if pay.state<>'prepared' then raise exception 'Somente Pix não transferido pode ser cancelado';end if;
   if coalesce((p_data->>'not_sent')::boolean,false) is not true then raise exception 'Confirme que não transferiu o Pix';end if;
   update public.co_aspa_partner_payouts set state='cancelled',settled_at=now(),settled_by=p_actor where id=pay.id;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='admin_record_pix' then
   vref:=upper(btrim(p_data->>'bank_reference'));
   if vref is null or vref !~ '^E[A-Z0-9]{31}$' then raise exception 'Informe o identificador End-to-End (32 caracteres) do Pix efetivamente enviado';end if;
   if pay.state='paid' and pay.bank_reference=vref then return jsonb_build_object('ok',true);end if;
   if pay.state<>'prepared' or coalesce((p_data->>'sent')::boolean,false) is not true then raise exception 'Confirme somente após a transferência efetiva';end if;
   if exists(select 1 from public.co_aspa_partner_payouts where bank_reference=vref) then raise exception 'Este comprovante já foi registrado';end if;
   insert into public.co_portal_cash(area,occurred_on,direction,amount_cents,description,payment_method,created_by) values('auto_spa',(now() at time zone 'America/Sao_Paulo')::date,'saida',pay.amount_cents,'Comissão Auto Spa Club · '||case when pay.reward_kind='initial' then 'Bônus inicial' else 'Renovações '||to_char(pay.cycle,'MM/YYYY') end||' · '||pay.id::text,'pix',p_actor) returning id into cid;
   update public.co_aspa_partner_payouts set state='paid',bank_reference=vref,settled_at=now(),settled_by=p_actor,cash_id=cid where id=pay.id;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$function$;
