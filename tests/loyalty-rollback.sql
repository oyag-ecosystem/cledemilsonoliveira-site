-- Synthetic transactions only. No InfinitePay calls and no lasting changes.
begin;
do $test$
declare buyer uuid; owner uuid; svc uuid; svc2 uuid; x uuid; ids uuid[]:='{}'; i int; result jsonb; first_v uuid; second_v uuid; d date; sv int; start_month date:=(date_trunc('month',now() at time zone 'America/Sao_Paulo')-interval '23 months')::date; ld date:=(now() at time zone 'America/Sao_Paulo')::date;
begin
 select u.id into buyer from auth.users u where u.email_confirmed_at is not null and not u.is_anonymous and not exists(select 1 from public.co_aspa_club_members m where m.user_id=u.id) and not exists(select 1 from public.co_portal_admin a where a.user_id=u.id) limit 1;
 select cash_actor into owner from public.co_aspa_settings where singleton;
 select p.id into svc from public.co_portal_prices p join public.co_aspa_service_rules r on r.service_id=p.id where p.area='auto_spa' and lower(p.title)='pacote mensal' and r.visits=4 limit 1;
 select p.id into svc2 from public.co_portal_prices p join public.co_aspa_service_rules r on r.service_id=p.id where p.area='auto_spa' and lower(p.title)='pacote quinzenal' and r.visits=2 limit 1;
 if buyer is null or owner is null or svc is null or svc2 is null then raise exception 'Teste requer conta isolada, administrador e pacotes';end if;
 insert into public.co_aspa_club_members(user_id) values(buyer);
 for i in 1..24 loop
   x:=gen_random_uuid();
   insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,plate,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by) values(x,gen_random_uuid(),svc,'Pacote mensal','Teste Fidelidade Rollback','5514987654891','Teste','ZZF1D21',20000,4,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',owner);
   insert into public.co_aspa_club_orders(order_id,member_id) values(x,buyer);
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',x,'amount',20000,'paid_amount',20000,'transaction','loyaltest-'||x,'slug','loyaltest','method','pix'),null);
   update public.co_aspa_orders set paid_at=(start_month+(i-1)*interval '1 month') at time zone 'America/Sao_Paulo' where id=x;
   ids:=array_append(ids,x);
   result:=public.co_aspa_loyalty('dashboard','{}',buyer);
   if jsonb_array_length(result->'vouchers')<>i/12 then raise exception 'Voucher emitido antes ou após 12 meses: %',i;end if;
 end loop;
 result:=public.co_aspa_loyalty('dashboard','{}',buyer);
 if jsonb_array_length(result->'vouchers')<>2 or (result->>'months')::int<>0 then raise exception 'Dois anos não geraram exatamente 2 vouchers';end if;
 select id into first_v from public.co_aspa_loyalty_vouchers where member_id=buyer order by period_end limit 1;
 select id into second_v from public.co_aspa_loyalty_vouchers where member_id=buyer order by period_end desc limit 1;
 -- Duplicate same month, nonmonthly purchase and pending order never form a new cycle.
 x:=gen_random_uuid();
 insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,plate,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by) values(x,gen_random_uuid(),svc,'Pacote mensal','Teste Fidelidade Rollback','5514987654891','Teste','ZZF1D21',20000,4,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',owner);
 insert into public.co_aspa_club_orders(order_id,member_id) values(x,buyer);
 if (select count(*) from public.co_aspa_loyalty_months(buyer))<>24 then raise exception 'Pagamento pendente contou';end if;
 perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',x,'amount',20000,'paid_amount',20000,'transaction','loyaltest-'||x,'slug','loyaltest','method','pix'),null);
 if (select count(*) from public.co_aspa_loyalty_months(buyer))<>24 then raise exception 'Pagamento duplicado contou duas vezes';end if;
 update public.co_aspa_orders set service_id=svc2,service_title='Pacote quinzenal',visits=2 where id=x;
 if (select count(*) from public.co_aspa_loyalty_months(buyer))<>24 then raise exception 'Quinzenal alterou contagem';end if;
 select ld+g into d from generate_series(1,10) g where not exists(select 1 from public.co_aspa_slots s where s.day=ld+g and s.slot=0 and s.state in('held','reserved','completed','blocked')) limit 1;
 if d is null then raise exception 'Sem horário isolado';end if;
 begin perform public.co_aspa_loyalty('admin_schedule',jsonb_build_object('id',first_v,'day',d,'slot',0),buyer);raise exception 'Cliente agendou sozinho';exception when raise_exception then if SQLERRM not like 'Acesso não autorizado%' then raise;end if;end;
 perform public.co_aspa_loyalty('admin_schedule',jsonb_build_object('id',first_v,'day',d,'slot',0),owner);
 if not exists(select 1 from public.co_aspa_loyalty_vouchers v join public.co_aspa_slots s on s.id=v.slot_id where v.id=first_v and v.state='scheduled' and s.state='blocked') then raise exception 'Agendamento não bloqueou horário';end if;
 begin perform public.co_aspa_loyalty('admin_schedule',jsonb_build_object('id',second_v,'day',d,'slot',0),owner);raise exception 'Horário duplicado';exception when raise_exception then if SQLERRM not like 'Horário ocupado%' then raise;end if;end;
 perform public.co_aspa_loyalty('admin_cancel',jsonb_build_object('id',first_v),owner);
 if exists(select 1 from public.co_aspa_slots where day=d and slot=0 and state='blocked') then raise exception 'Horário não liberado';end if;
 perform public.co_aspa_agenda('refund',jsonb_build_object('id',ids[1]),owner);
 result:=public.co_aspa_loyalty('dashboard','{}',buyer);
 if (result->'vouchers'->1->>'valid')::boolean or not (result->'vouchers'->0->>'valid')::boolean then raise exception 'Estorno não sinalizou revisão';end if;
 begin perform public.co_aspa_loyalty('admin_schedule',jsonb_build_object('id',first_v,'day',d,'slot',0),owner);raise exception 'Voucher estornado liberado';exception when raise_exception then if SQLERRM not like 'Voucher indisponível%' then raise;end if;end;
 if has_function_privilege('anon','public.co_aspa_loyalty(text,jsonb,uuid)','execute') or has_function_privilege('authenticated','public.co_aspa_loyalty(text,jsonb,uuid)','execute') or has_table_privilege('authenticated','public.co_aspa_loyalty_vouchers','select') then raise exception 'Fidelidade exposta';end if;
end $test$;
rollback;
