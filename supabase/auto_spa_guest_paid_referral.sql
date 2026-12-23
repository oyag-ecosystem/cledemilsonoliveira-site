-- Guest payments count before account creation; claiming only links the history.
CREATE SCHEMA IF NOT EXISTS co_aspa_private;
REVOKE ALL ON SCHEMA co_aspa_private FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA co_aspa_private TO service_role;

CREATE OR REPLACE FUNCTION co_aspa_private.guest_referral_first(p_referrer uuid)
RETURNS TABLE(referred_id uuid,referrer_id uuid,attributed_at timestamptz,order_id uuid,paid_at timestamptz,plate text,phone text,status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog
AS $$
 SELECT g.order_id,g.referrer_id,o.created_at,o.id,o.paid_at,o.plate,o.phone,
 CASE
   WHEN o.paid_at IS NULL THEN 'pending'
   WHEN o.payment_state<>'paid' OR o.state='cancelled' THEN 'refunded'
   WHEN o.plate IS NULL THEN 'missing_plate'
   WHEN EXISTS(SELECT 1 FROM auth.users u WHERE u.id=g.referrer_id AND lower(btrim(u.email))=g.email)
     OR EXISTS(SELECT 1 FROM public.co_aspa_club_orders x JOIN public.co_aspa_orders b ON b.id=x.order_id WHERE x.member_id=g.referrer_id AND b.paid_at IS NOT NULL AND (b.phone=o.phone OR b.plate=o.plate))
     OR EXISTS(SELECT 1 FROM auth.users u JOIN public.co_aspa_club_attributions a ON a.referred_id=u.id WHERE lower(btrim(u.email))=g.email AND a.referrer_id<>g.referrer_id)
     OR EXISTS(SELECT 1 FROM public.co_aspa_orders b
       LEFT JOIN public.co_aspa_guest_bookings gb ON gb.order_id=b.id
       LEFT JOIN public.co_aspa_club_orders x ON x.order_id=b.id
       LEFT JOIN auth.users u ON u.id=x.member_id
       WHERE b.paid_at IS NOT NULL AND (b.paid_at,b.id)<(o.paid_at,o.id)
       AND ((b.visits=4 AND lower(btrim(b.service_title))='pacote mensal') OR (b.visits=2 AND lower(btrim(b.service_title))='pacote quinzenal'))
       AND (b.phone=o.phone OR b.plate=o.plate OR gb.email=g.email OR lower(btrim(u.email))=g.email))
   THEN 'ineligible' ELSE 'confirmed' END
 FROM public.co_aspa_guest_bookings g JOIN public.co_aspa_orders o ON o.id=g.order_id
 WHERE auth.uid() IS NULL AND current_setting('role',true) IN ('service_role','postgres','none')
 AND g.state='pending' AND g.referral_state='pending' AND g.referrer_id IS NOT NULL
 AND (p_referrer IS NULL OR g.referrer_id=p_referrer)
 AND NOT EXISTS(SELECT 1 FROM public.co_aspa_club_orders x WHERE x.order_id=o.id)
 AND ((o.visits=4 AND lower(btrim(o.service_title))='pacote mensal') OR (o.visits=2 AND lower(btrim(o.service_title))='pacote quinzenal'))
 AND (o.paid_at IS NOT NULL OR (o.payment_state='pending' AND o.state='hold' AND o.hold_expires>now()));
$$;
REVOKE ALL ON FUNCTION co_aspa_private.guest_referral_first(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION co_aspa_private.guest_referral_first(uuid) TO service_role;

CREATE OR REPLACE FUNCTION co_aspa_private.has_prior_guest(p_member uuid,p_paid_at timestamptz,p_order uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog AS $$
 SELECT auth.uid() IS NULL AND current_setting('role',true) IN ('service_role','postgres','none') AND EXISTS (
   SELECT 1 FROM auth.users u JOIN public.co_aspa_guest_bookings g ON g.email=lower(btrim(u.email))
   JOIN public.co_aspa_orders b ON b.id=g.order_id
   WHERE u.id=p_member AND b.paid_at IS NOT NULL AND (b.paid_at,b.id)<(p_paid_at,p_order)
   AND ((b.visits=4 AND lower(btrim(b.service_title))='pacote mensal') OR (b.visits=2 AND lower(btrim(b.service_title))='pacote quinzenal'))
 );
$$;
REVOKE ALL ON FUNCTION co_aspa_private.has_prior_guest(uuid,timestamptz,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION co_aspa_private.has_prior_guest(uuid,timestamptz,uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.co_aspa_referral_first(p_referrer uuid)
 RETURNS TABLE(referred_id uuid, referrer_id uuid, attributed_at timestamp with time zone, order_id uuid, paid_at timestamp with time zone, plate text, phone text, status text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 select a.referred_id,a.referrer_id,a.attributed_at,f.id,f.paid_at,f.plate,f.phone,
 case when f.id is not null then case
   when a.referred_id=a.referrer_id or f.created_at<a.attributed_at or co_aspa_private.has_prior_guest(a.referred_id,f.paid_at,f.id) or exists(select 1 from public.co_aspa_guest_bookings gb where gb.order_id=f.id and gb.referrer_id=a.referrer_id and gb.referral_state='ineligible') or exists(
 select 1 from public.co_aspa_club_orders own join public.co_aspa_orders b on b.id=own.order_id
 where own.member_id=a.referrer_id and b.paid_at is not null and (b.phone=f.phone or b.plate=f.plate)
 ) or exists(select 1 from public.co_aspa_orders prior where ((prior.visits=4 and lower(btrim(prior.service_title))='pacote mensal') or (prior.visits=2 and lower(btrim(prior.service_title))='pacote quinzenal')) and prior.paid_at is not null and (prior.phone=f.phone or (f.plate is not null and prior.plate=f.plate)) and (prior.paid_at,prior.id)<(f.paid_at,f.id) and not exists(select 1 from public.co_aspa_club_orders own where own.order_id=prior.id and own.member_id=a.referred_id)) then 'ineligible'
   when f.payment_state<>'paid' or f.state='cancelled' then 'refunded' when f.plate is null then 'missing_plate' else 'confirmed' end
 when exists(select 1 from public.co_aspa_club_orders m join public.co_aspa_orders b on b.id=m.order_id where m.member_id=a.referred_id and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal')) and b.payment_state='pending' and (b.state='active' or (b.state='hold' and b.hold_expires>now()))) then 'pending' else 'waiting' end
 from public.co_aspa_club_attributions a left join lateral (
 select o.id,o.created_at,o.paid_at,o.phone,o.plate,o.payment_state,o.state from public.co_aspa_club_orders m join public.co_aspa_orders o on o.id=m.order_id where m.member_id=a.referred_id and ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) and o.paid_at is not null
 order by o.paid_at,o.id limit 1
 ) f on true where (p_referrer is null or a.referrer_id=p_referrer)
 union all select g.referred_id,g.referrer_id,g.attributed_at,g.order_id,g.paid_at,g.plate,g.phone,g.status from co_aspa_private.guest_referral_first(p_referrer) g;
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
 left join public.co_aspa_club_orders x on x.order_id=oid.order_id
 where p.member_id=p_partner and p.reward_kind=p_kind and p.state in ('paid','prepared')
 and (p_kind='initial' or p.cycle=p_cycle) and (oid.order_id=q.order_id or x.member_id=q.member_id))
 )
 select g,array_agg(order_id order by paid_at,order_id),sum(rate) from free group by g having count(*)=(case when p_kind='initial' then 1 else 4 end) order by g;
$function$;
CREATE OR REPLACE FUNCTION public.co_aspa_guest_booking(p_action text, p_data jsonb, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
 em text:=lower(btrim(p_data->>'email')); referrer uuid; attached uuid; prior uuid;
 o public.co_aspa_orders%rowtype; g public.co_aspa_guest_bookings%rowtype;
 result jsonb; r record; claimed int:=0; rs text; eligible_guest boolean;
begin
 if em is null or length(em)>254 or em !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Informe um e-mail válido para vincular seu pacote';end if;
 if p_action='reserve' then
   if p_actor is not null then raise exception 'Operação inválida';end if;
   perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
   if nullif(p_data->>'referral_code','') is not null then
     select user_id into referrer from public.co_aspa_club_members where code=public.co_aspa_resolve_ref(p_data->>'referral_code');
     if referrer is null or not public.co_aspa_club_can_refer(referrer) then raise exception 'Indicação indisponível. Continue sem indicação';end if;
   end if;
   result:=public.co_aspa_booking_plate('reserve',p_data-'email'-'referral_code',null);
   select * into o from public.co_aspa_orders where id=(result->'order'->>'id')::uuid;
   if not ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) then raise exception 'Confira o pacote selecionado';end if;
   if o.state<>'hold' or o.payment_state<>'pending' then raise exception 'Reserva não está mais pendente';end if;
   if exists(select 1 from public.co_aspa_club_orders where order_id=o.id) then raise exception 'Reserva já vinculada à conta';end if;
   select * into g from public.co_aspa_guest_bookings where order_id=o.id;
   if found then
     if g.email<>em or g.referrer_id is distinct from referrer then raise exception 'Confira os dados da tentativa anterior';end if;
   else
     if not coalesce((result->>'created')::boolean,false) then raise exception 'Confira a tentativa anterior';end if;
     insert into public.co_aspa_guest_bookings(order_id,email,referrer_id,referral_state)
       values(o.id,em,referrer,case when referrer is null then 'none' else 'pending' end);
   end if;
   return result;
 elsif p_action='claim' then
   if p_actor is null then raise exception 'Entre na sua conta';end if;
   if exists(select 1 from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.email=em and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled') then
     perform pg_advisory_xact_lock(hashtextextended('co_aspa_agenda_v1',0));
     insert into public.co_aspa_club_members(user_id) values(p_actor) on conflict(user_id) do nothing;
     for r in select gb.*,b.created_at order_created,b.paid_at,b.phone,b.plate
       from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id
       where gb.email=em and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled'
       order by b.paid_at,b.id loop
       select member_id into attached from public.co_aspa_club_orders where order_id=r.order_id;
       if attached is not null and attached<>p_actor then
         update public.co_aspa_guest_bookings set state='conflict',referral_state='ineligible' where order_id=r.order_id;
         continue;
       end if;
       eligible_guest:=exists(select 1 from co_aspa_private.guest_referral_first(r.referrer_id) q where q.order_id=r.order_id and q.status='confirmed');
       insert into public.co_aspa_club_orders(order_id,member_id) values(r.order_id,p_actor) on conflict(order_id) do nothing;
       rs:=case when r.referral_state='none' then 'none' else 'ineligible' end;
       if r.referrer_id is not null and r.referrer_id<>p_actor then
         select referrer_id into prior from public.co_aspa_club_attributions where referred_id=p_actor;
         if prior=r.referrer_id and eligible_guest then
           update public.co_aspa_club_attributions set attributed_at=least(attributed_at,r.order_created) where referred_id=p_actor and referrer_id=r.referrer_id;
           rs:='attributed';
         elsif prior is null and eligible_guest then
           insert into public.co_aspa_club_attributions(referred_id,referrer_id,attributed_at) values(p_actor,r.referrer_id,r.order_created) on conflict(referred_id) do nothing;
           rs:='attributed';
         end if;
       end if;
       update public.co_aspa_guest_bookings set state='linked',linked_member_id=p_actor,claimed_at=now(),referral_state=rs where order_id=r.order_id;
       claimed:=claimed+1;
     end loop;
   end if;
   return jsonb_build_object('claimed',claimed,
     'pending_confirmation',(select count(*) from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.referrer_id=p_actor and gb.state='pending' and b.payment_state='paid' and b.state<>'cancelled'),
     'pending_payment',(select count(*) from public.co_aspa_guest_bookings gb join public.co_aspa_orders b on b.id=gb.order_id where gb.referrer_id=p_actor and gb.state='pending' and b.payment_state='pending' and b.state='hold' and b.hold_expires>now()));
 else raise exception 'Operação inválida';
 end if;
end;
$function$;
CREATE OR REPLACE FUNCTION public.co_aspa_club(p_action text, p_data jsonb DEFAULT '{}'::jsonb, p_actor uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
 m public.co_aspa_club_members%rowtype; o public.co_aspa_orders%rowtype; r public.co_aspa_club_redemptions%rowtype;
 result jsonb; detail jsonb; refs jsonb; referrer uuid; attached uuid; codev uuid; idv uuid; slotv uuid; d date; sv smallint;
 conf int; used int; profile public.co_aspa_club_profiles%rowtype; modev text; pixv uuid; cycle_rows jsonb; payout_rows jsonb; entitled boolean; is_admin boolean; nm text; ph text; veh text; uname text;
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
   uname:=nullif(lower(btrim(p_data->>'username')),'');
   if profile.username is not null and uname is not null and uname<>profile.username then raise exception 'Seu nome de usuário já está definido para manter seus links ativos';end if;
   uname:=coalesce(profile.username,uname);
   if uname is not null then
     if uname !~ '^[a-z][a-z0-9._-]{1,28}[a-z0-9]$' or uname in ('admin','administrador','administrator','suporte','support','auto-spa','auto_spa','autospa','autospaoliveira','auto-spa-oliveira','oyag','club','login','cadastro','gestao','oficial','equipe','atendimento','sistema','root') then raise exception 'Escolha um nome de usuário de 3 a 30 caracteres: letras, números, ponto, hífen ou sublinhado. Alguns nomes são reservados';end if;
     if exists(select 1 from public.co_aspa_club_profiles p where p.username=uname and p.member_id<>p_actor) then raise exception 'Este nome de usuário já está em uso. Escolha outro';end if;
   end if;
   if modev='partner' then
     if exists(select 1 from public.co_aspa_club_redemptions where member_id=p_actor) or (profile.member_id is null and exists(select 1 from public.co_aspa_club_attributions where referrer_id=p_actor)) then raise exception 'Conta com histórico de bônus. Fale com a equipe antes de mudar';end if;
     pixv:=nullif(btrim(p_data->>'pix_key'),'')::uuid;
   end if;
   insert into public.co_aspa_club_profiles(member_id,display_name,mode,pix_key,username) values(p_actor,nm,modev,pixv,uname) on conflict(member_id) do update set display_name=excluded.display_name,pix_key=excluded.pix_key,username=coalesce(co_aspa_club_profiles.username,excluded.username);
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
       coalesce((select jsonb_agg(jsonb_build_object('day',s.day,'slot',s.slot,'state',case when s.state='reserved' and s.day<localday then 'expired' else s.state end) order by s.day,s.slot) from public.co_aspa_slots s where s.order_id=b.id and s.state<>'cancelled'),'[]'::jsonb) as appointments
     from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor order by b.created_at desc limit 100
   ) z;
   if modev='partner' then
     select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) into cycle_rows from public.co_aspa_partner_cycles(p_actor) c;
     select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'cycle',p.cycle,'reward_kind',p.reward_kind,'state',p.state,'amount_cents',p.amount_cents,'settled_at',p.settled_at,'bank_reference',case when p.state='paid' then p.bank_reference end) order by p.created_at desc),'[]'::jsonb) into payout_rows from public.co_aspa_partner_payouts p where p.member_id=p_actor and p.state<>'cancelled';
   end if;
   return jsonb_build_object('mode',modev,'initial',case when modev='partner' then public.co_aspa_partner_initial_summary(p_actor) else null end,'profile',case when profile.member_id is null then null else jsonb_build_object('display_name',profile.display_name,'username',profile.username,'mode',profile.mode,'pix_key',profile.pix_key) end,'cycles',coalesce(cycle_rows,'[]'::jsonb),'payouts',coalesce(payout_rows,'[]'::jsonb),'referred_by',(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=p_actor),'member_code' ,m.code,'can_refer',entitled,'confirmed',conf,'earned',case when modev='partner' then 0 else conf/4 end,'used',used,'bonus_available',case when modev='partner' then 0 else greatest(0,conf/4-used) end,'referrals',refs,'orders',detail,
    'available_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved' and s.day>=localday),
    'expired_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='reserved' and s.day<localday),'completed_visits',(select count(*) from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id join public.co_aspa_slots s on s.order_id=b.id where x.member_id=p_actor and b.payment_state='paid' and s.state='completed'),
    'bonuses',coalesce((select jsonb_agg(jsonb_build_object('id',rr.id,'day',s.day,'slot',s.slot,'vehicle',rr.vehicle,'state',rr.state) order by s.day desc) from public.co_aspa_club_redemptions rr join public.co_aspa_slots s on s.id=rr.slot_id where rr.member_id=p_actor),'[]'::jsonb));
 end if;
 if p_action='admin_summary' then
   d:=(p_data->>'day')::date;
   return jsonb_build_object('members',(select count(*) from public.co_aspa_club_members),'confirmed',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='confirmed'),
     'pending',(select count(*) from public.co_aspa_club_referral_states(null) z where z.status='pending'),
     'member_rows',coalesce((select jsonb_agg(to_jsonb(z)) from (select cm.code,public.co_aspa_club_name(cm.user_id) as name,coalesce((select p.mode from public.co_aspa_club_profiles p where p.member_id=cm.user_id),'customer') as mode,(select public.co_aspa_club_name(a.referrer_id) from public.co_aspa_club_attributions a where a.referred_id=cm.user_id) as referred_by,(select count(*) from public.co_aspa_club_referral_states(cm.user_id) z where z.status='confirmed') as confirmed,(select count(*) from public.co_aspa_club_redemptions rr where rr.member_id=cm.user_id and rr.state<>'cancelled') as used from public.co_aspa_club_members cm order by cm.created_at desc limit 100) z),'[]'::jsonb),
     'partners',coalesce((select jsonb_agg(jsonb_build_object('name',p.display_name,'code',cm2.code,'pix_configured',p.pix_key is not null,'initial',public.co_aspa_partner_initial_summary(p.member_id),'cycles',(select coalesce(jsonb_agg(to_jsonb(c) order by c.cycle desc),'[]'::jsonb) from public.co_aspa_partner_cycles(p.member_id) c),'prepared',(select jsonb_build_object('id',y.id,'cycle',y.cycle,'reward_kind',y.reward_kind,'key',y.pix_key,'amount_cents',y.amount_cents) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='prepared'),'history',(select coalesce(jsonb_agg(jsonb_build_object('cycle',y.cycle,'reward_kind',y.reward_kind,'state',y.state,'amount_cents',y.amount_cents,'settled_at',y.settled_at,'bank_reference',y.bank_reference) order by y.created_at desc),'[]'::jsonb) from public.co_aspa_partner_payouts y where y.member_id=p.member_id and y.state='paid'))) from public.co_aspa_club_profiles p join public.co_aspa_club_members cm2 on cm2.user_id=p.member_id where p.mode='partner'),'[]'::jsonb),
     'order_referrals',coalesce((select jsonb_object_agg(x.order_id,public.co_aspa_club_name(x.referrer_id)) from (select co.order_id,a.referrer_id from public.co_aspa_club_orders co join public.co_aspa_club_attributions a on a.referred_id=co.member_id union all select gb.order_id,gb.referrer_id from public.co_aspa_guest_bookings gb where gb.state='pending' and gb.referrer_id is not null and not exists(select 1 from public.co_aspa_club_orders co where co.order_id=gb.order_id)) x join public.co_aspa_orders ord2 on ord2.id=x.order_id where (exists(select 1 from public.co_aspa_slots s where s.order_id=x.order_id and s.day=d) or ord2.state='review' or ord2.payment_state='pending' or (ord2.state='cancelled' and ord2.payment_state='paid'))),'{}'::jsonb),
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
   if ((o.visits=4 and lower(btrim(o.service_title))='pacote mensal') or (o.visits=2 and lower(btrim(o.service_title))='pacote quinzenal')) and nullif(p_data->>'referral_code','') is not null then
      codev:=public.co_aspa_resolve_ref(p_data->>'referral_code');
      select user_id into referrer from public.co_aspa_club_members where code=codev;
      if not found or referrer=p_actor then raise exception 'Indicação inválida ou própria. Retire o link para continuar';end if;
      if exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=referrer and b.paid_at is not null and (b.phone=o.phone or b.plate=o.plate)) then raise exception 'Indicação própria ou dados coincidentes. Retire o link ou fale com a equipe';end if;
      if not public.co_aspa_club_can_refer(referrer) and not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) then raise exception 'Indicador não está elegível. Retire o link para continuar';end if;
      if not exists(select 1 from public.co_aspa_club_attributions a where a.referred_id=p_actor and a.referrer_id=referrer) and (exists(select 1 from public.co_aspa_orders b where (b.phone=o.phone or (o.plate is not null and b.plate=o.plate)) and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal')) and b.paid_at is not null) or exists(select 1 from public.co_aspa_club_orders x join public.co_aspa_orders b on b.id=x.order_id where x.member_id=p_actor and ((b.visits=4 and lower(btrim(b.service_title))='pacote mensal') or (b.visits=2 and lower(btrim(b.service_title))='pacote quinzenal')) and b.paid_at is not null)) then raise exception 'Indicações valem para novos clientes e placas ainda não cadastradas em pacote pago. Retire o link para continuar';end if;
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
   if d is null or sv is null or d<localday or d>localday+60 or public.co_aspa_slot_minute(sv) is null or ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Escolha um horário futuro';end if;
   nm:=btrim(p_data->>'customer_name');ph:=p_data->>'phone';veh:=btrim(p_data->>'vehicle');
   if nm is null or char_length(nm) not between 2 and 100 or ph is null or ph !~ '^55[1-9][0-9][2-9][0-9]{7,8}$' or veh is null or char_length(veh) not between 2 and 100 then raise exception 'Preencha nome, WhatsApp e veículo corretamente';end if;
   update public.co_aspa_slots s set state='cancelled' from public.co_aspa_orders b where s.order_id=b.id and s.state='held' and b.state='hold' and b.hold_expires<=now();
   update public.co_aspa_orders set state='expired' where state='hold' and hold_expires<=now();
   if exists(select 1 from public.co_aspa_slots where day=d and public.co_aspa_slot_range(slot) && public.co_aspa_slot_range(sv) and state in('held','reserved','completed','blocked')) then raise exception 'Horário ocupado. Escolha outro';end if;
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
     if ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')>now() then raise exception 'O atendimento ainda não começou';end if;
     update public.co_aspa_club_redemptions set state='completed' where id=r.id;
   else
     if not is_admin and ((d+make_interval(mins=>public.co_aspa_slot_minute(sv))) at time zone 'America/Sao_Paulo')<=now() then raise exception 'Fale com atendimento para alterar esta reserva';end if;
     update public.co_aspa_club_redemptions set state='cancelled' where id=r.id;
     update public.co_aspa_slots set state='cancelled' where id=r.slot_id;
   end if;
   return jsonb_build_object('ok',true);
 end if;
 raise exception 'Operação inválida';
end;$function$;
DO $$ BEGIN
 IF has_function_privilege('anon','co_aspa_private.guest_referral_first(uuid)','EXECUTE') OR has_function_privilege('authenticated','co_aspa_private.guest_referral_first(uuid)','EXECUTE') OR NOT has_function_privilege('service_role','co_aspa_private.guest_referral_first(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Guest referral helper privileges incorrect'; END IF;
 IF EXISTS(SELECT order_id FROM public.co_aspa_referral_first(NULL) WHERE order_id IS NOT NULL AND status='confirmed' GROUP BY order_id HAVING count(*)>1) THEN RAISE EXCEPTION 'Duplicate confirmed referral order'; END IF;
END $$;
