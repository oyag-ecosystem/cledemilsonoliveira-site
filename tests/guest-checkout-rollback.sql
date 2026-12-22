-- No actual provider requests or transfers; everything is rolled back.
begin;
do $test$
declare member_ids uuid[]; a uuid; buyer uuid; buyer_email text; a_email text; svc uuid; d date; idv uuid; tok uuid; codev uuid; res jsonb; data jsonb; i int; ld date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 select array_agg(id) into member_ids from (select u.id from auth.users u where u.email_confirmed_at is not null and not u.is_anonymous and not exists(select 1 from public.co_aspa_club_members m where m.user_id=u.id) order by u.id limit 2) q;
 if coalesce(cardinality(member_ids),0)<2 then raise exception 'Teste requer duas contas isoladas';end if;
 a:=member_ids[1];buyer:=member_ids[2];
 select email into buyer_email from auth.users where id=buyer;
 select email into a_email from auth.users where id=a;
 select p.id into svc from public.co_portal_prices p join public.co_aspa_service_rules r on r.service_id=p.id where p.area='auto_spa' and lower(p.title)='pacote quinzenal' and r.visits=2 and p.price_cents=12500 limit 1;
 if svc is null then raise exception 'Pacote quinzenal indisponível';end if;
 update public.co_portal_prices set published=true where id=svc;
 update public.co_aspa_settings set online_enabled=true where singleton;
 select ld+g into d from generate_series(28,39) g where not exists(select 1 from public.co_aspa_slots s where s.day=any(array[ld+g,ld+g+15]) and s.state in('held','reserved','completed','blocked')) limit 1;
 if d is null then raise exception 'Sem dias isolados';end if;
 perform public.co_aspa_club('profile',jsonb_build_object('display_name','Parceiro Teste Checkout','username','aspa.guest.rollback','mode','partner','pix_key',gen_random_uuid(),'consent',true),a);
 for i in 1..2 loop
   idv:=gen_random_uuid();tok:=gen_random_uuid();
   data:=jsonb_build_object('id',idv,'token',tok,'service_id',svc,'expected_cents',12500,'headlight_addon',false,'slots',jsonb_build_array(jsonb_build_object('day',d,'slot',i-1),jsonb_build_object('day',d+15,'slot',i-1)),'customer_name','Teste Checkout Rollback','phone','551498765433'||i::text,'vehicle','Teste','fingerprint','guesttest-'||idv,'referral_code','aspa.guest.rollback','plate','ZZG1D4'||i::text,'email',case when i=1 then buyer_email else a_email end);
   res:=public.co_aspa_guest_booking('reserve',data,null);
   if not (res->>'created')::boolean or exists(select 1 from public.co_aspa_club_orders where order_id=idv) then raise exception 'Compra sem login falhou';end if;
   res:=public.co_aspa_guest_booking('claim',jsonb_build_object('email',case when i=1 then buyer_email else a_email end),case when i=1 then buyer else a end);
   if (res->>'claimed')::int<>0 then raise exception 'Pacote não pago vinculado';end if;
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',idv,'amount',12500,'paid_amount',12500,'transaction','guesttest-'||idv,'slug','guesttest','method','pix'),null);
   if i=1 then
     res:=public.co_aspa_guest_booking('claim',jsonb_build_object('email',a_email),a);
     if (res->>'claimed')::int<>0 or (res->>'pending_confirmation')::int<>1 or (public.co_aspa_partner_initial_summary(a)->>'confirmed')::int<>0 then raise exception 'Indicação confirmada sem titular';end if;
   end if;
   res:=public.co_aspa_guest_booking('claim',jsonb_build_object('email',case when i=1 then buyer_email else a_email end),case when i=1 then buyer else a end);
   if (res->>'claimed')::int<>1 or not exists(select 1 from public.co_aspa_club_orders where order_id=idv and member_id=case when i=1 then buyer else a end) then raise exception 'Compra não vinculada';end if;
   if (select referral_state from public.co_aspa_guest_bookings where order_id=idv)<>(case when i=1 then 'attributed' else 'ineligible' end) then raise exception 'Validação da indicação incorreta';end if;
   if (public.co_aspa_partner_initial_summary(a)->>'confirmed')::int<>1 or (public.co_aspa_partner_initial_summary(a)->>'available_cents')::int<>1563 then raise exception 'Autoindicação ou comissões incorretas';end if;
   res:=public.co_aspa_guest_booking('claim',jsonb_build_object('email',case when i=1 then buyer_email else a_email end),case when i=1 then buyer else a end);
   if (res->>'claimed')::int<>0 then raise exception 'Vínculo duplicado';end if;
 end loop;
 if has_function_privilege('anon','public.co_aspa_guest_booking(text,jsonb,uuid)','execute') or has_function_privilege('authenticated','public.co_aspa_guest_booking(text,jsonb,uuid)','execute') or has_table_privilege('anon','public.co_aspa_guest_bookings','select') or has_table_privilege('authenticated','public.co_aspa_guest_bookings','select') then raise exception 'Acesso indevido';end if;
end $test$;
rollback;
