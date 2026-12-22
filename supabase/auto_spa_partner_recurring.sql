-- Auto Spa Club v3: initial bonuses across months, R$20 individual recurring renewal, unique plates.
-- Preserve every order and payout; historical plates remain NULL until verified, never guessed.
alter table public.co_aspa_orders add column plate text check(plate ~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$');
create index co_aspa_orders_paid_plate_idx on public.co_aspa_orders(plate,paid_at,id) where paid_at is not null and visits=4 and plate is not null;
alter table public.co_aspa_partner_payouts add column reward_kind text not null default 'initial' check(reward_kind in('initial','renewal'));
alter table public.co_aspa_partner_payouts drop constraint co_aspa_partner_payouts_amount_cents_check, drop constraint co_aspa_partner_payouts_qualifying_orders_check;
alter table public.co_aspa_partner_payouts add constraint co_aspa_partner_amount_kind check((reward_kind='initial' and amount_cents=10000 and cardinality(qualifying_orders)>=4) or (reward_kind='renewal' and amount_cents>=2000 and amount_cents%2000=0 and cardinality(qualifying_orders)>=amount_cents/2000));
-- A separate transaction wrapper means the original payment, cash, checkout, and agenda operations stay unchanged.
create function public.co_aspa_booking_plate(p_action text,p_data jsonb,p_actor uuid default null) returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
declare outv jsonb; o public.co_aspa_orders%rowtype; platev text;
begin
 if p_action not in('reserve','manual') then raise exception 'Operação inválida';end if;
 platev:=nullif(upper(regexp_replace(btrim(coalesce(p_data->>'plate','')),'[[:space:]-]','','g')),'');
 if platev is not null and platev !~ '^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$' then raise exception 'Informe uma placa brasileira válida (ABC1234 ou ABC1D23)';end if;
 outv:=public.co_aspa_agenda(p_action,p_data,p_actor);
 select * into strict o from public.co_aspa_orders where id=(outv->'order'->>'id')::uuid;
 if o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and platev is null and o.plate is null then raise exception 'Informe a placa do veículo para contratar o pacote mensal. Atualize a página se necessário';end if;
 if o.plate is not null and platev is not null and o.plate<>platev then raise exception 'A placa não corresponde à reserva original';end if;
 if o.plate is null and platev is not null and o.payment_state='pending' then
   update public.co_aspa_orders set plate=platev where id=o.id returning * into o;
   outv:=jsonb_set(outv,'{order}',to_jsonb(o));
 end if;
 return outv;
end;$$;
revoke all on function public.co_aspa_booking_plate(text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_booking_plate(text,jsonb,uuid) to service_role;
-- Actual first paid package per referred account. Prefer non-refunded payment; earlier purchases by other accounts/guests block new-customer eligibility.
create function public.co_aspa_referral_first(p_referrer uuid)
returns table(referred_id uuid,referrer_id uuid,attributed_at timestamptz,order_id uuid,paid_at timestamptz,plate text,phone text,status text)
language sql stable security invoker set search_path=pg_catalog,public as $$
 select a.referred_id,a.referrer_id,a.attributed_at,f.id,f.paid_at,f.plate,f.phone,
 case when f.id is not null then case
   when f.created_at<a.attributed_at or exists(select 1 from public.co_aspa_orders prior where prior.visits=4 and lower(btrim(prior.service_title))='pacote mensal' and prior.paid_at is not null and (prior.phone=f.phone or (f.plate is not null and prior.plate=f.plate)) and (prior.paid_at,prior.id)<(f.paid_at,f.id) and not exists(select 1 from public.co_aspa_club_orders own where own.order_id=prior.id and own.member_id=a.referred_id)) then 'ineligible'
   when f.payment_state='refunded' then 'refunded' when f.plate is null then 'missing_plate' else 'confirmed' end
 when exists(select 1 from public.co_aspa_club_orders m join public.co_aspa_orders b on b.id=m.order_id where m.member_id=a.referred_id and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.payment_state='pending' and (b.state='active' or (b.state='hold' and b.hold_expires>now()))) then 'pending' else 'waiting' end
 from public.co_aspa_club_attributions a left join lateral (
 select o.id,o.created_at,o.paid_at,o.phone,o.plate,o.payment_state from public.co_aspa_club_orders m join public.co_aspa_orders o on o.id=m.order_id where m.member_id=a.referred_id and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.paid_at is not null
 order by (o.payment_state='paid') desc,o.paid_at,o.id limit 1
 ) f on true where p_referrer is null or a.referrer_id=p_referrer;
$$;
create or replace function public.co_aspa_club_referral_states(p_referrer uuid) returns table(referred_id uuid,referrer_id uuid,attributed_at timestamptz,status text) language sql stable security invoker set search_path=pg_catalog,public as $$
 select r.referred_id,r.referrer_id,r.attributed_at,r.status from public.co_aspa_referral_first(p_referrer) r;
$$;
-- Fixed R$100 after 4 confirmed distinct new plates/accounts, irrespective of month.
create function public.co_aspa_partner_initial(p_partner uuid) returns table(member_id uuid,order_id uuid,paid_at timestamptz,plate text) language sql stable security invoker set search_path=pg_catalog,public as $$
 select z.referred_id,z.order_id,z.paid_at,z.plate from public.co_aspa_referral_first(p_partner) z join public.co_aspa_club_profiles p on p.member_id=p_partner and p.mode='partner' join public.co_aspa_orders o on o.id=z.order_id
 where z.status='confirmed' and z.paid_at>=p.joined_at and o.amount_cents-coalesce(o.headlight_addon_cents,0)=20000;
$$;
create function public.co_aspa_partner_initial_summary(p_partner uuid) returns jsonb language sql stable security invoker set search_path=pg_catalog,public as $$
 with q as (select count(*)::int n from public.co_aspa_partner_initial(p_partner)),p as (select coalesce(sum(amount_cents) filter(where state='paid'),0)::bigint paid,coalesce(sum(amount_cents) filter(where state='prepared'),0)::bigint prepared from public.co_aspa_partner_payouts where member_id=p_partner and reward_kind='initial')
 select jsonb_build_object('confirmed',q.n,'earned_cents',(q.n/4)*10000,'paid_cents',p.paid,'prepared_cents',p.prepared,'available_cents',greatest(0,(q.n/4)*10000-p.paid-p.prepared),'adjustment_cents',greatest(0,p.paid+p.prepared-(q.n/4)*10000),'unlocked',q.n>=4 or p.paid>0) from q,p;
$$;
-- A distinct later monthly payment by the same referred member and plate, once per civil month. First packages never count as renewals.
create or replace function public.co_aspa_partner_qualifying(p_partner uuid) returns table(member_id uuid,cycle date,order_id uuid,paid_at timestamptz) language sql stable security invoker set search_path=pg_catalog,public as $$
 select distinct on(x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')) x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')::date,o.id,o.paid_at
 from public.co_aspa_partner_initial(p_partner) f join public.co_aspa_club_orders x on x.member_id=f.member_id join public.co_aspa_orders o on o.id=x.order_id
 where o.payment_state='paid' and o.plate=f.plate and o.visits=4 and lower(btrim(o.service_title))='pacote mensal' and o.amount_cents-coalesce(o.headlight_addon_cents,0)=20000 and date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo')>date_trunc('month',f.paid_at at time zone 'America/Sao_Paulo')
 order by x.member_id,date_trunc('month',o.paid_at at time zone 'America/Sao_Paulo'),o.paid_at,o.id;
$$;
create or replace function public.co_aspa_partner_cycles(p_partner uuid) returns table(cycle date,confirmed int,earned_cents bigint,paid_cents bigint,prepared_cents bigint,available_cents bigint,adjustment_cents bigint) language sql stable security invoker set search_path=pg_catalog,public as $$
 with q as (select x.cycle,count(*)::int n from public.co_aspa_partner_qualifying(p_partner) x group by x.cycle), p as (select x.cycle,coalesce(sum(x.amount_cents) filter(where x.state='paid'),0)::bigint paid,coalesce(sum(x.amount_cents) filter(where x.state='prepared'),0)::bigint prepared from public.co_aspa_partner_payouts x where x.member_id=p_partner and x.reward_kind='renewal' and x.state<>'cancelled' group by x.cycle), dates as (select q.cycle from q union select p.cycle from p union select date_trunc('month',now() at time zone 'America/Sao_Paulo')::date), gate as (select (public.co_aspa_partner_initial_summary(p_partner)->>'unlocked')::boolean ok)
 select d.cycle,coalesce(q.n,0),(coalesce(q.n,0)*2000)::bigint,coalesce(p.paid,0),coalesce(p.prepared,0),case when gate.ok then greatest(0,coalesce(q.n,0)*2000-coalesce(p.paid,0)-coalesce(p.prepared,0))::bigint else 0::bigint end,greatest(0,coalesce(p.paid,0)+coalesce(p.prepared,0)-coalesce(q.n,0)*2000)::bigint
 from dates d left join q on q.cycle=d.cycle left join p on p.cycle=d.cycle cross join gate order by d.cycle desc;
$$;
revoke all on function public.co_aspa_referral_first(uuid) from public,anon,authenticated;
revoke all on function public.co_aspa_partner_initial(uuid) from public,anon,authenticated;
revoke all on function public.co_aspa_partner_initial_summary(uuid) from public,anon,authenticated;
grant execute on function public.co_aspa_referral_first(uuid),public.co_aspa_partner_initial(uuid),public.co_aspa_partner_initial_summary(uuid) to service_role;

create or replace function public.co_aspa_partner_admin(p_action text,p_data jsonb,p_actor uuid) returns jsonb language plpgsql security invoker set search_path=pg_catalog,public as $$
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
     if (init->>'available_cents')::bigint<10000 then raise exception 'Não há bônus inicial disponível';end if;
     amt:=10000;
     select array_agg(q.order_id order by q.paid_at,q.order_id) into ids from public.co_aspa_partner_initial(prof.member_id) q;
   else
     d:=(p_data->>'cycle')::date;
     select * into c from public.co_aspa_partner_cycles(prof.member_id) x where x.cycle=d;
     if not found or c.available_cents<2000 then raise exception 'Não há comissão de renovação disponível para esse mês';end if;
     amt:=c.available_cents;
     select array_agg(q.order_id order by q.paid_at,q.order_id) into ids from public.co_aspa_partner_qualifying(prof.member_id) q where q.cycle=d;
   end if;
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
   select count(*) filter(where z.status='confirmed'),coalesce(jsonb_agg(jsonb_build_object('status',z.status,'date',z.attributed_at,'name',case when public.co_aspa_club_name(z.referred_id)='Membro Club' then 'Indicação' else split_part(public.co_aspa_club_name(z.referred_id),' ',1) end,'initial_eligible',exists(select 1 from public.co_aspa_partner_initial(p_actor) q where q.member_id=z.referred_id),'paid_this_month',exists(select 1 from public.co_aspa_partner_qualifying(p_actor) q where q.member_id=z.referred_id and q.cycle=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date)) order by z.attributed_at desc),'[]'::jsonb) into conf,refs from public.co_aspa_club_referral_states(p_actor) z;
   select count(*) into used from public.co_aspa_club_redemptions rr where rr.member_id=p_actor and rr.state<>'cancelled';
   select coalesce(jsonb_agg(to_jsonb(z) order by z.created_at desc),'[]'::jsonb) into detail from (
     select b.id,b.service_title,b.vehicle,b.plate,b.amount_cents,b.visits,b.state,b.payment_state,b.created_at,
       coalesce((select jsonb_agg(jsonb_build_object('day',s.day,'slot',s.slot,'state',s.state) order by s.day,s.slot) from public.co_aspa_slots s where s.order_id=b.id and s.state<>'cancelled'),'[]'::jsonb) as appointments
     from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor order by b.created_at desc limit 100
   ) z;
   if modev='partner' then
     select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) into cycle_rows from public.co_aspa_partner_cycles(p_actor) c;
     select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'cycle',p.cycle,'reward_kind',p.reward_kind,'state',p.state,'amount_cents',p.amount_cents,'settled_at',p.settled_at,'bank_reference',case when p.state='paid' then p.bank_reference end) order by p.created_at desc),'[]'::jsonb) into payout_rows from public.co_aspa_partner_payouts p where p.member_id=p_actor and p.state<>'cancelled';
   end if;
   return jsonb_build_object('mode',modev,'initial',case when modev='partner' then public.co_aspa_partner_initial_summary(p_actor) else null end,'profile',case when profile.member_id is null then null else jsonb_build_object('display_name',profile.display_name,'mode',profile.mode,'pix_key',profile.pix_key) end,'cycles',coalesce(cycle_rows,'[]'::jsonb),'payouts',coalesce(payout_rows,'[]'::jsonb),'referred_by',(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=p_actor),'member_code' ,m.code,'can_refer',entitled,'confirmed',conf,'earned',case when modev='partner' then 0 else conf/4 end,'used',used,'bonus_available',case when modev='partner' then 0 else greatest(0,conf/4-used) end,'referrals',refs,'orders',detail,
    'available_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved'),
    'completed_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='completed'),
    'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'day',s.day,'slot',s.slot,'vehicle',rr.vehicle,'state',rr.state) order by s.day desc) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where rr.member_id=p_actor),'[]'::jsonb));
 end if;
 if p_action='admin_summary' then
   d:=(p_data->>'day')::date;
   return jsonb_build_object('members',(select count(*) from public.co_aspa_club_members),'confirmed',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='confirmed'),
     'pending',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='pending'),
     'member_rows',coalesce((select jsonb_agg(to_jsonb(z)) from (select cm.code,public.co_aspa_club_name(cm.user_id) as name,coalesce((select p.mode from public.co_aspa_club_profiles p where p.member_id=cm.user_id),'customer') as mode,(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=cm.user_id) as referred_by,(select count(*) from public.co_aspa_club_referral_states(cm.user_id) z where z.status='confirmed') as confirmed,(select count(*) from public.co_aspa_club_redemptions rr where rr.member_id=cm.user_id and rr.state<>'cancelled') as used from public.co_aspa_club_members cm order by cm.created_at desc limit 100) z),'[]'::jsonb),
     'partners',coalesce((select jsonb_agg(jsonb_build_object('name',p.display_name,'code',cm2.code,'pix_configured',p.pix_key is not null,'initial',public.co_aspa_partner_initial_summary(p.member_id),'cycles',(select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) from public.co_aspa_partner_cycles(p.member_id) c),'prepared',(select jsonb_build_object('id',y.id,'cycle',y.cycle,'reward_kind',y.reward_kind,'key',y.pix_key,'amount_cents',y.amount_cents) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='prepared'),'history',(select coalesce(jsonb_agg(jsonb_build_object('cycle',y.cycle,'reward_kind',y.reward_kind,'state',y.state,'amount_cents',y.amount_cents,'settled_at',y.settled_at,'bank_reference',y.bank_reference) order by y.created_at desc),'[]'::jsonb) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='paid'))) from public.co_aspa_club_profiles p join public.co_aspa_club_members cm2 on cm2.user_id=p.member_id where p.mode='partner'),'[]'::jsonb),
     'order_referrals',coalesce((select jsonb_object_agg(x.order_id,public.co_aspa_club_name(a.referrer_id)) from public.co_aspa_club_orders x join public.co_aspa_club_attributions a on a.referred_id=x.member_id join public.co_aspa_orders ord2 on ord2.id=x.order_id where (exists(select 1 from public.co_aspa_slots s where s.order_id=x.order_id and s.day=d) or ord2.state='review' or ord2.payment_state='pending' or (ord2.state='cancelled' and ord2.payment_state='paid'))),'{}'::jsonb),
     'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'slot_id',rr.slot_id,'customer_name',rr.customer_name,'vehicle',rr.vehicle,'phone',rr.phone,'state',rr.state)) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where s.day=d and rr.state<>'cancelled'),'[]'::jsonb));
 end if;
 -- The agenda and payment RPC use this same transaction lock; bonus claims and first purchase race safely.
 perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
 if p_action='reserve' then
   result:=public.co_aspa_booking_plate('reserve',p_data,null);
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
      if not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) and (exists(select 1 from public.co_aspa_orders b where (b.phone=o.phone or (o.plate is not null and b.plate=o.plate)) and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null) or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and b.visits=4 and lower(btrim(b.service_title))='pacote mensal' and b.paid_at is not null)) then raise exception 'Indicações valem para novos clientes e placas ainda não cadastradas em pacote pago. Retire o link para continuar';end if;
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

