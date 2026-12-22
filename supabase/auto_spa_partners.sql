-- Auto Spa Club partners: fixed R$100 groups of four distinct R$200 package payers per local calendar month.
-- This migration does not initiate bank transfers or alter the agenda/payment confirmation pipeline.
create table public.co_aspa_club_profiles (
 member_id uuid primary key references public.co_aspa_club_members(user_id) on delete restrict,
 display_name text not null check(char_length(btrim(display_name)) between 2 and 80),
 mode text not null check(mode in('customer','partner')),
 pix_key uuid,
 joined_at timestamptz not null default now(),
 check(mode='partner' or pix_key is null)
);
create table public.co_aspa_partner_payouts (
 id uuid primary key default gen_random_uuid(),
 member_id uuid not null references public.co_aspa_club_profiles(member_id) on delete restrict,
 cycle date not null check(cycle=date_trunc('month',cycle)::date),
 group_no int not null check(group_no>0),
 amount_cents bigint not null default 10000 check(amount_cents=10000),
 pix_key uuid not null,
 qualifying_orders uuid[] not null check(cardinality(qualifying_orders)>=4),
 state text not null default 'prepared' check(state in('prepared','paid','cancelled')),
 prepared_by uuid not null references auth.users(id),
 created_at timestamptz not null default now(),
 settled_by uuid references auth.users(id),
 settled_at timestamptz,
 bank_reference text unique,
 cash_id uuid unique references public.co_portal_cash(id),
 check((state='paid')=(cash_id is not null and bank_reference is not null and settled_at is not null and settled_by is not null))
);
create unique index co_aspa_partner_payout_group on public.co_aspa_partner_payouts(member_id,cycle,group_no) where state<>'cancelled';
create unique index co_aspa_partner_one_prepared on public.co_aspa_partner_payouts(member_id) where state='prepared';
create index co_aspa_partner_payout_history on public.co_aspa_partner_payouts(member_id,cycle);
-- Private, through the authenticated Edge only; no direct browser read/write.
do $$declare t text;begin foreach t in array array['co_aspa_club_profiles','co_aspa_partner_payouts'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select,insert,update on public.%I to service_role',t);
 execute format('create policy partner_private on public.%I as restrictive for all to anon,authenticated using(false) with check(false)',t);
end loop;end$$;

create function public.co_aspa_club_name(p_member uuid) returns text language sql stable security invoker set search_path=pg_catalog,public as $$
 select coalesce((select p.display_name from public.co_aspa_club_profiles p where p.member_id=p_member),
 (select split_part(btrim(o.customer_name),' ',1) from public.co_aspa_club_orders x join public.co_aspa_orders o on o.id=x.order_id where x.member_id=p_member order by o.created_at desc limit 1),'Membro Club');
$$;
create function public.co_aspa_club_can_refer(p_member uuid) returns boolean language sql stable security invoker set search_path=pg_catalog,public as $$
 select exists(select 1 from public.co_aspa_club_profiles p where p.member_id=p_member and p.mode='partner') or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_member and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='paid');
$$;
-- Public link lookup: high entropy code, display name only. No other member data.
create function public.co_aspa_club_lookup(p_code uuid) returns jsonb language sql stable security invoker set search_path=pg_catalog,public as $$
 select coalesce((select jsonb_build_object('valid',true,'name',public.co_aspa_club_name(m.user_id)) from public.co_aspa_club_members m where m.code=p_code and public.co_aspa_club_can_refer(m.user_id)),jsonb_build_object('valid',false));
$$;
create or replace function public.co_aspa_club_referral_states(p_referrer uuid)
returns table(referred_id uuid,referrer_id uuid,attributed_at timestamptz,status text)
language sql stable security invoker set search_path=pg_catalog,public as $$
 select a.referred_id,a.referrer_id,a.attributed_at,
 case when first_paid.id is not null then
  case when first_paid.created_at<a.attributed_at or exists(
         select 1 from public.co_aspa_orders prior where prior.phone=first_paid.phone and prior.visits=4 and lower(btrim(prior.service_title))='pacote mensal' and prior.paid_at is not null
         and (prior.paid_at,prior.id)<(first_paid.paid_at,first_paid.id)
       ) then 'ineligible' when first_paid.payment_state='refunded' then 'refunded' else 'confirmed' end
  when exists(select 1 from public.co_aspa_club_orders m join public.co_aspa_orders b on b.id=m.order_id where m.member_id=a.referred_id and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='pending' and (b.state='active' or (b.state='hold' and b.hold_expires>now()))) then 'pending'
  else 'waiting' end
 from public.co_aspa_club_attributions a
 left join lateral (
   select o.id,o.created_at,o.paid_at,o.phone,o.payment_state from public.co_aspa_club_orders m join public.co_aspa_orders o on o.id=m.order_id
   where m.member_id=a.referred_id and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.paid_at is not null
   order by o.paid_at,o.id limit 1
 ) first_paid on true where p_referrer is null or a.referrer_id=p_referrer;
$$;
revoke all on function public.co_aspa_club_referral_states(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club_referral_states(uuid) to service_role;


-- One paid R$200 monthly package per referred account and calendar month; same phone cannot count twice in a month.
-- A refund of an initial package does not make a genuine subsequent confirmed package impossible to qualify.
create function public.co_aspa_partner_qualifying(p_partner uuid) returns table(member_id uuid,cycle date,order_id uuid,paid_at timestamptz) language sql stable security invoker set search_path=pg_catalog,public as $$
 with eligible as (
  select z.referred_id from public.co_aspa_club_referral_states(p_partner) z where z.status in ('confirmed','refunded')
 ), first_per_member as (
 select distinct on(x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')) x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')::date cycle,o.id order_id,o.paid_at,o.phone
 from eligible e join public.co_aspa_club_orders x on x.member_id=e.referred_id join public.co_aspa_orders o on o.id=x.order_id
 join public.co_aspa_club_profiles p on p.member_id=p_partner and p.mode='partner'
 join public.co_aspa_club_attributions a on a.referred_id=x.member_id and a.referrer_id=p_partner
 where o.payment_state='paid' and o.paid_at>=p.joined_at and o.created_at>=a.attributed_at and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.amount_cents-coalesce(o.headlight_addon_cents,0)=20000
 order by x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo'),o.paid_at,o.id
 ) select distinct on(f.cycle,f.phone) f.member_id,f.cycle,f.order_id,f.paid_at from first_per_member f order by f.cycle,f.phone,f.paid_at,f.order_id;
$$;
create function public.co_aspa_partner_cycles(p_partner uuid) returns table(cycle date,confirmed int,earned_cents bigint,paid_cents bigint,prepared_cents bigint,available_cents bigint,adjustment_cents bigint) language sql stable security invoker set search_path=pg_catalog,public as $$
 with q as (select x.cycle,count(*)::int n from public.co_aspa_partner_qualifying(p_partner) x group by x.cycle), p as (select x.cycle,coalesce(sum(x.amount_cents) filter(where x.state='paid'),0)::bigint paid,coalesce(sum(x.amount_cents) filter(where x.state='prepared'),0)::bigint prepared from public.co_aspa_partner_payouts x where x.member_id=p_partner and x.state<>'cancelled' group by x.cycle), dates as (select q.cycle from q union select p.cycle from p union select date_trunc('month',now() at time zone 'America/Sao_Paulo')::date)
 select d.cycle,coalesce(q.n,0),((coalesce(q.n,0)/4)*10000)::bigint,coalesce(p.paid,0),coalesce(p.prepared,0),greatest(0,(coalesce(q.n,0)/4)*10000-coalesce(p.paid,0)-coalesce(p.prepared,0))::bigint,greatest(0,coalesce(p.paid,0)+coalesce(p.prepared,0)-(coalesce(q.n,0)/4)*10000)::bigint
 from dates d left join q on q.cycle=d.cycle left join p on p.cycle=d.cycle order by d.cycle desc;
$$;
-- Transaction lock matches the booking and payment RPC, so concurrent confirmations/refunds cannot race payout preparation.
create function public.co_aspa_partner_admin(p_action text,p_data jsonb,p_actor uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare prof public.co_aspa_club_profiles%rowtype; pay public.co_aspa_partner_payouts%rowtype; c record; mid uuid; d date; vref text; cid uuid; grp int; ids uuid[];
begin
 if not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='admin_prepare_pix' then
   select p.* into prof from public.co_aspa_club_profiles p join public.co_aspa_club_members m on m.user_id=p.member_id where m.code=(p_data->>'member_code')::uuid and p.mode='partner';
   if not found or prof.pix_key is null then raise exception 'Parceiro deve cadastrar uma chave Pix aleatória';end if;
   d:=(p_data->>'cycle')::date;
   select * into c from public.co_aspa_partner_cycles(prof.member_id) x where x.cycle=d;
   if not found or c.available_cents<10000 then raise exception 'Não há comissão disponível para esse mês';end if;
   if exists(select 1 from public.co_aspa_partner_payouts where member_id=prof.member_id and state='prepared') then raise exception 'Já existe um Pix preparado para o parceiro';end if;
   select coalesce(max(group_no),0)+1 into grp from public.co_aspa_partner_payouts where member_id=prof.member_id and cycle=d;
   select array_agg(q.order_id order by q.paid_at,q.order_id) into ids from public.co_aspa_partner_qualifying(prof.member_id) q where q.cycle=d;
   insert into public.co_aspa_partner_payouts(member_id,cycle,group_no,pix_key,qualifying_orders,prepared_by) values(prof.member_id,d,grp,prof.pix_key,ids,p_actor) returning * into pay;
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
   insert into public.co_portal_cash(area,occurred_on,direction,amount_cents,description,payment_method,created_by) values('auto_spa',(now() at time zone 'America/Sao_Paulo')::date,'saida',10000,'Comissão Auto Spa Club · '||to_char(pay.cycle,'MM/YYYY')||' · '||pay.id::text,'pix',p_actor) returning id into cid;
   update public.co_aspa_partner_payouts set state='paid',bank_reference=vref,settled_at=now(),settled_by=p_actor,cash_id=cid where id=pay.id;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$$;

create or replace function public.co_aspa_club(p_action text,p_data jsonb default '{}'::jsonb,p_actor uuid default null)
returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare
 m public.co_aspa_club_members%rowtype; o public.co_aspa_orders%rowtype; r public.co_aspa_club_redemptions%rowtype;
 result jsonb; detail jsonb; refs jsonb; referrer uuid; attached uuid; codev uuid; idv uuid; slotv uuid; d date; sv smallint;
 conf int; used int; profile public.co_aspa_club_profiles%rowtype; modev text; pixv uuid; cycle_rows jsonb; payout_rows jsonb; entitled boolean; is_admin boolean; nm text; ph text; veh text;
 localday date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 if p_actor is null then raise exception 'Entre na sua conta';end if;
 is_admin:=p_action in('admin_summary','admin_link','admin_complete_bonus','admin_cancel_bonus','admin_prepare_pix','admin_record_pix','admin_cancel_pix');
 if is_admin and not exists(select 1 from public.co_portal_admin where user_id=p_actor) then raise exception 'Acesso não autorizado';end if;
 if not is_admin and p_action not in('dashboard','reserve','book_bonus','cancel_bonus','profile') then raise exception 'Operação inválida';end if;
 if not is_admin then
   insert into public.co_aspa_club_members(user_id) values(p_actor) on conflict(user_id) do nothing;
   select * into m from public.co_aspa_club_members where user_id=p_actor;
 end if;
 if p_action in ('admin_prepare_pix','admin_record_pix','admin_cancel_pix') then return public.co_aspa_partner_admin(p_action,p_data,p_actor);end if;
 if p_action='profile' then
   perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
   nm:=btrim(p_data->>'display_name');modev:=p_data->>'mode';
   if nm is null or char_length(nm) not between 2 and 80 or modev is null or modev not in('customer','partner') or coalesce((p_data->>'consent')::boolean,false) is not true then raise exception 'Preencha seu nome e confirme as regras do Club';end if;
   select * into profile from public.co_aspa_club_profiles where member_id=p_actor;
   if found and profile.mode<>modev then raise exception 'Modalidade definida. Fale com a equipe para analisar uma alteração';end if;
   if modev='partner' then
     if exists(select 1 from public.co_aspa_club_redemptions where member_id=p_actor) or (profile.member_id is null and exists(select 1 from public.co_aspa_club_attributions where referrer_id=p_actor)) then raise exception 'Conta com histórico de bônus. Fale com a equipe antes de mudar';end if;
     pixv:=nullif(btrim(p_data->>'pix_key'),'')::uuid;
   end if;
   insert into public.co_aspa_club_profiles(member_id,display_name,mode,pix_key) values(p_actor,nm,modev,pixv) on conflict(member_id) do update set display_name=excluded.display_name,pix_key=excluded.pix_key;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='dashboard' then
   select * into profile from public.co_aspa_club_profiles where member_id=p_actor;
   modev:=coalesce(profile.mode,'customer');
   select public.co_aspa_club_can_refer(p_actor) into entitled;
   select count(*) filter(where z.status='confirmed'),coalesce(jsonb_agg(jsonb_build_object('status',z.status,'date',z.attributed_at,'name',case when public.co_aspa_club_name(z.referred_id)='Membro Club' then 'Indicação' else split_part(public.co_aspa_club_name(z.referred_id),' ',1) end,'paid_this_month',exists(select 1 from public.co_aspa_partner_qualifying(p_actor) q where q.member_id=z.referred_id and q.cycle=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date)) order by z.attributed_at desc),'[]'::jsonb) into conf,refs from public.co_aspa_club_referral_states(p_actor) z;
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb) into detail from (
     select b.id,b.service_title,b.vehicle,b.amount_cents,b.visits,b.state,b.payment_state,b.created_at,
       coalesce((select jsonb_agg(jsonb_build_object('day',s.day,'slot',s.slot,'state',s.state) order by s.day,s.slot) from public.co_aspa_slots s where s.order_id=b.id and s.state<>'cancelled'),'[]'::jsonb) as appointments
     from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor order by b.created_at desc limit 100
   ) z;
   if modev='partner' then
     select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) into cycle_rows from public.co_aspa_partner_cycles(p_actor) c;
     select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'cycle',p.cycle,'state',p.state,'amount_cents',p.amount_cents,'settled_at',p.settled_at,'bank_reference',case when p.state='paid' then p.bank_reference end) order by p.created_at desc),'[]'::jsonb) into payout_rows from public.co_aspa_partner_payouts p where p.member_id=p_actor and p.state<>'cancelled';
   end if;
   return jsonb_build_object('mode',modev,'profile',case when profile.member_id is null then null else jsonb_build_object('display_name',profile.display_name,'mode',profile.mode,'pix_key',profile.pix_key) end,'cycles',coalesce(cycle_rows,'[]'::jsonb),'payouts',coalesce(payout_rows,'[]'::jsonb),'referred_by',(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=p_actor),'member_code' ,m.code,'can_refer',entitled,'confirmed',conf,'earned',case when modev='partner' then 0 else conf/4 end,'used',used,'bonus_available',case when modev='partner' then 0 else greatest(0,conf/4-used) end,'referrals',refs,'orders',detail,
    'available_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved'),
    'completed_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='completed'),
    'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'day',s.day,'slot',s.slot,'vehicle',rr.vehicle,'state',rr.state) order by s.day desc) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where rr.member_id=p_actor),'[]'::jsonb));
 end if;
 if p_action='admin_summary' then
   d:=(p_data->>'day')::date;
   return jsonb_build_object('members',(select count(*) from public.co_aspa_club_members),'confirmed',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='confirmed'),
     'pending',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='pending'),
     'member_rows',coalesce((select jsonb_agg(to_jsonb(z)) from (select cm.code,public.co_aspa_club_name(cm.user_id) as name,coalesce((select p.mode from public.co_aspa_club_profiles p where p.member_id=cm.user_id),'customer') as mode,(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=cm.user_id) as referred_by,(select count(*) from public.co_aspa_club_referral_states(cm.user_id) z where z.status='confirmed') as confirmed,(select count(*) from public.co_aspa_club_redemptions rr where rr.member_id=cm.user_id and rr.state<>'cancelled') as used from public.co_aspa_club_members cm order by cm.created_at desc limit 100) z),'[]'::jsonb),
     'partners',coalesce((select jsonb_agg(jsonb_build_object('name',p.display_name,'code',cm2.code,'pix_configured',p.pix_key is not null,'cycles',(select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) from public.co_aspa_partner_cycles(p.member_id) c),'prepared',(select jsonb_build_object('id',y.id,'cycle',y.cycle,'key',y.pix_key,'amount_cents',y.amount_cents) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='prepared'),'history',(select coalesce(jsonb_agg(jsonb_build_object('cycle',y.cycle,'state',y.state,'amount_cents',y.amount_cents,'settled_at',y.settled_at,'bank_reference',y.bank_reference) order by y.created_at desc),'[]'::jsonb) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='paid'))) from public.co_aspa_club_profiles p join public.co_aspa_club_members cm2 on cm2.user_id=p.member_id where p.mode='partner'),'[]'::jsonb),
     'order_referrals',coalesce((select jsonb_object_agg(x.order_id,public.co_aspa_club_name(a.referrer_id)) from public.co_aspa_club_orders x join public.co_aspa_club_attributions a on a.referred_id=x.member_id join public.co_aspa_orders ord2 on ord2.id=x.order_id where (exists(select 1 from public.co_aspa_slots s where s.order_id=x.order_id and s.day=d) or ord2.state='review' or ord2.payment_state='pending' or (ord2.state='cancelled' and ord2.payment_state='paid'))),'{}'::jsonb),
     'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'slot_id',rr.slot_id,'customer_name',rr.customer_name,'vehicle',rr.vehicle,'phone',rr.phone,'state',rr.state)) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where s.day=d and rr.state<>'cancelled'),'[]'::jsonb));
 end if;
 -- The agenda and payment RPC use this same transaction lock; bonus claims and first purchase race safely.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='reserve' then
   result:=public.co_aspa_agenda('reserve',p_data,null);
   idv:=(result->'order'->>'id')::uuid;
   select * into o from public.co_aspa_orders where id=idv;
   select member_id into attached from public.co_aspa_club_orders where order_id=idv;
   if found and attached<>p_actor then raise exception 'Reserva pertence a outra conta';end if;
   if o.state<>'hold' or o.payment_state<>'pending' then raise exception 'Reserva não está mais pendente';end if;
   if o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and nullif(p_data->>'referral_code','') is not null then
      codev:=(p_data->>'referral_code')::uuid;
      select user_id into referrer from public.co_aspa_club_members where code=codev;
      if not found or referrer=p_actor then raise exception 'Indicação inválida ou própria. Retire o link para continuar';end if;
      if not public.co_aspa_club_can_refer(referrer) and not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) then raise exception 'Indicador não está elegível. Retire o link para continuar';end if;
      if not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) and (exists(select 1 from public.co_aspa_orders b where b.phone=o.phone and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null) or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null)) then raise exception 'Indicações valem para o primeiro pacote. Retire o link para continuar';end if;
      if exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id<>referrer) then raise exception 'A indicação desta conta já está vinculada. Retire o link para continuar';end if;
      insert into public.co_aspa_club_attributions(referred_id,referrer_id) values(p_actor,referrer) on conflict(referred_id) do nothing;
   end if;
   insert into public.co_aspa_club_orders(order_id,member_id) values(idv,p_actor) on conflict(order_id) do nothing;
   return result;
 end if;
 if p_action='admin_link' then
   idv:=(p_data->>'id')::uuid;codev:=(p_data->>'member_code')::uuid;
   select user_id into attached from public.co_aspa_club_members where code=codev;
   if not found then raise exception 'Código de cliente não encontrado';end if;
   if not exists(select 1 from public.co_aspa_orders where id=idv) then raise exception 'Reserva não encontrada';end if;
   insert into public.co_aspa_club_orders(order_id,member_id) values(idv,attached) on conflict(order_id) do nothing;
   if not exists(select 1 from public.co_aspa_club_orders where order_id=idv and member_id=attached) then raise exception 'Reserva já vinculada a outra conta';end if;
   return jsonb_build_object('ok',true);
 end if;
 if p_action='book_bonus' then
   if exists(select 1 from public.co_aspa_club_profiles where member_id=p_actor and mode='partner') then raise exception 'Parceiros recebem comissão em Pix, não bônus de limpeza';end if;
   idv:=(p_data->>'id')::uuid;
   select * into r from public.co_aspa_club_redemptions where id=idv;
   if found then if r.member_id<>p_actor then raise exception 'Reserva inválida';end if;return jsonb_build_object('ok',true,'id',r.id,'state',r.state);end if;
   select count(*) into conf from public.co_aspa_club_referral_states(p_actor) z where z.status='confirmed';
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   if conf/4<=used then raise exception 'Não há limpeza bônus disponível';end if;
   d:=(p_data->>'day')::date;sv:=(p_data->>'slot')::smallint;
   if d is null or sv is null or d<localday or d>localday+60 or sv not between 0 and 3 or ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now()+interval '20 minutes' then raise exception 'Escolha um horário futuro';end if;
   nm:=btrim(p_data->>'customer_name');ph:=p_data->>'phone';veh:=btrim(p_data->>'vehicle');
   if nm is null or char_length(nm) not between 2 and 100 or ph is null or ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' or veh is null or char_length(veh) not between 2 and 100 then raise exception 'Preencha nome, WhatsApp e veículo corretamente';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and slot=sv and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
   insert into public.co_aspa_slots(day,slot,state,reason) values(d,sv,'blocked','Auto Spa Club — limpeza bônus') returning id into slotv;
   insert into public.co_aspa_club_redemptions(id,member_id,slot_id,customer_name,phone,vehicle) values(idv,p_actor,slotv,nm,ph,veh);
   return jsonb_build_object('ok',true,'id',idv,'state','reserved');
 end if;
 if p_action in('cancel_bonus','admin_cancel_bonus','admin_complete_bonus') then
   select * into r from public.co_aspa_club_redemptions where id=(p_data->>'id')::uuid;
   if not found or (not is_admin and r.member_id<>p_actor) then raise exception 'Reserva não encontrada';end if;
   if r.state<>'reserved' then raise exception 'Bônus já concluído ou cancelado';end if;
   select s.day,s.slot into d,sv from public.co_aspa_slots s where s.id=r.slot_id;
   if p_action='admin_complete_bonus' then
     if ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
     update public.co_aspa_club_redemptions set state='completed' where id=r.id;
   else
     if not is_admin and ((d+time '07:00'+sv*interval '150 minutes') at time zone 'America/Sao_Paulo')<=now() then raise exception 'Fale com atendimento para alterar esta reserva';end if;
     update public.co_aspa_club_redemptions set state='cancelled' where id=r.id;
     update public.co_aspa_slots set state='cancelled' where id=r.slot_id;
   end if;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$$;
revoke all on function public.co_aspa_club(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club(text,jsonb,uuid) to service_role;

revoke all on function public.co_aspa_club_name(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club_name(uuid) to service_role;
revoke all on function public.co_aspa_club_can_refer(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club_can_refer(uuid) to service_role;
revoke all on function public.co_aspa_club_lookup(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_club_lookup(uuid) to service_role;
revoke all on function public.co_aspa_partner_qualifying(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_partner_qualifying(uuid) to service_role;
revoke all on function public.co_aspa_partner_cycles(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_partner_cycles(uuid) to service_role;
revoke all on function public.co_aspa_partner_admin(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_partner_admin(text,jsonb,uuid) to service_role;
