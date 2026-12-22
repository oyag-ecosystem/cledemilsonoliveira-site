-- Current partner rules. Synthetic data only; all writes are rolled back, no PSP calls or transfers.
begin;
do $test$
declare a uuid; members uuid[]; owner uuid; svc uuid; svc2 uuid; servicev uuid; visitsv smallint; centsv bigint; titlev text; older date:=(date_trunc('month',now() at time zone 'America/Sao_Paulo')-interval '2 months')::date; idv uuid; tok uuid; codev uuid; phonev text; platev text; result jsonb; initial jsonb; cyclev date:=date_trunc('month',now() at time zone 'America/Sao_Paulo')::date; prevcycle date:=(date_trunc('month',now() at time zone 'America/Sao_Paulo')-interval '1 month')::date; ld date:=(now() at time zone 'America/Sao_Paulo')::date; days date[]; refs jsonb; data jsonb; i int; cash_before int; prepared_id uuid; first_ids uuid[]:='{}'; next_ids uuid[]:='{}'; rec record; extra uuid;
begin
 select array_agg(id) into members from (select u.id from auth.users u where u.email_confirmed_at is not null and not u.is_anonymous and not exists(select 1 from public.co_aspa_club_members m where m.user_id=u.id) order by u.id limit 5) q;
 if cardinality(members)<5 or members is null then raise exception 'Teste requer 5 contas isoladas';end if;
 a:=members[1];select cash_actor into owner from public.co_aspa_settings where singleton;
 select p.id into svc from public.co_portal_prices p join public.co_aspa_service_rules r on r.service_id=p.id where p.area='auto_spa' and lower(p.title)='pacote mensal' and r.visits=4 and p.price_cents=20000 limit 1;
 if svc is null then raise exception 'Pacote de R$200 indisponível';end if;
 select p.id into svc2 from public.co_portal_prices p join public.co_aspa_service_rules r on r.service_id=p.id where p.area='auto_spa' and lower(p.title)='pacote quinzenal' and r.visits=2 and p.price_cents=12500;
 if svc2 is null then raise exception 'Pacote de R$125 indisponível';end if;
 update public.co_portal_prices set published=true where id=svc2;
 update public.co_aspa_settings set online_enabled=true where singleton;
 select array[ld+g,ld+g+7,ld+g+14,ld+g+21] into days from generate_series(28,39) g where not exists(select 1 from public.co_aspa_slots s where s.day=any(array[ld+g,ld+g+7,ld+g+14,ld+g+15,ld+g+21]) and s.state in('held','reserved','completed','blocked')) limit 1;
 if days is null or cardinality(days)<4 then raise exception 'Sem dias isolados';end if;
 perform public.co_aspa_club('profile',jsonb_build_object('display_name','Parceiro Teste Rollback','username','aspa.teste.rollback','mode','partner','pix_key',gen_random_uuid(),'consent',true),a);
 result:=public.co_aspa_club('dashboard','{}',a);codev:=(result->>'member_code')::uuid;
 if result->>'mode'<>'partner' or not (result->>'can_refer')::boolean or (result->>'bonus_available')::int<>0 then raise exception 'Parceiro sem carro não habilitado';end if;
 if (public.co_aspa_club_lookup(codev)->>'name')<>'Parceiro Teste Rollback' then raise exception 'Nome não disponível';end if;
 if (public.co_aspa_club_lookup_ref('ASPA.TESTE.ROLLBACK')->>'name')<>'Parceiro Teste Rollback' or public.co_aspa_resolve_ref('aspa.teste.rollback')<>codev or public.co_aspa_resolve_ref(codev::text)<>codev or (public.co_aspa_club_lookup_ref('nao-existe-rollback')->>'valid')::boolean then raise exception 'Resolução de link antigo ou amigável incorreta';end if;
 if result->'profile'->>'username'<>'aspa.teste.rollback' then raise exception 'Nome de usuário ausente no perfil';end if;
 begin perform public.co_aspa_club('profile',jsonb_build_object('display_name','Teste duplicado','username','ASPA.TESTE.ROLLBACK','mode','partner','consent',true),members[2]);raise exception 'Duplicado aceito';exception when raise_exception then if SQLERRM not like 'Este nome de usuário já está em uso%' then raise;end if;end;
 begin perform public.co_aspa_club('profile',jsonb_build_object('display_name','Teste reservado','username','admin','mode','partner','consent',true),members[2]);raise exception 'Reservado aceito';exception when raise_exception then if SQLERRM not like 'Escolha um nome de usuário%' then raise;end if;end;
 begin perform public.co_aspa_club('profile',jsonb_build_object('display_name','Parceiro Teste Rollback','username','outro.nome','mode','partner','consent',true),a);raise exception 'Alteração de nome aceita';exception when raise_exception then if SQLERRM not like 'Seu nome de usuário já está definido%' then raise;end if;end;
 if has_function_privilege('anon','public.co_aspa_resolve_ref(text)','execute') or has_function_privilege('authenticated','public.co_aspa_club_lookup_ref(text)','execute') then raise exception 'Resolução indevidamente pública';end if;
 
 for i in 2..5 loop
   visitsv:=case when i in(2,3) then 4 else 2 end; centsv:=case when visitsv=4 then 20000 else 12500 end; servicev:=case when visitsv=4 then svc else svc2 end; titlev:=case when visitsv=4 then 'Pacote mensal' else 'Pacote quinzenal' end;
   idv:=gen_random_uuid();tok:=gen_random_uuid();phonev:='551498765450'||i::text;platev:='ZZP1D2'||i::text;
   if exists(select 1 from public.co_aspa_orders where phone=phonev or plate=platev) then raise exception 'Dados de teste já usados';end if;
   select jsonb_agg(jsonb_build_object('day',day,'slot',i-2)) into refs from unnest(case when visitsv=4 then days else array[days[1],days[1]+15] end) day;
   data:=jsonb_build_object('id',idv,'token',tok,'service_id',servicev,'expected_cents',centsv,'headlight_addon',false,'slots',refs,'customer_name','Teste Parceiro Rollback','phone',phonev,'vehicle','Teste','fingerprint','partnertest-'||idv,'referral_code',case when i=2 then codev::text else 'aspa.teste.rollback' end,'plate',platev);
   if i=2 then
     begin perform public.co_aspa_club('reserve',data,a);raise exception 'Autoindicação aceita';exception when raise_exception then if SQLERRM not like '%própri%' and SQLERRM not like '%próprio%' then raise;end if;end;
     begin perform public.co_aspa_club('reserve',data-'plate',members[i]);raise exception 'Pacote sem placa aceito';exception when raise_exception then if SQLERRM not like 'Informe a placa%' then raise;end if;end;
     begin perform public.co_aspa_club('reserve',data||jsonb_build_object('plate','ERRADO'),members[i]);raise exception 'Placa inválida aceita';exception when raise_exception then if SQLERRM not like 'Informe uma placa%' then raise;end if;end;
   elsif i=3 then
     begin perform public.co_aspa_club('reserve',data||jsonb_build_object('plate','ZZP1D22'),members[i]);raise exception 'Placa repetida aceita como indicação';exception when raise_exception then if SQLERRM not like 'Indicações valem para novos clientes%' then raise;end if;end;
   end if;
   result:=public.co_aspa_club('reserve',data,members[i]);
   initial:=public.co_aspa_partner_initial_summary(a);if (initial->>'confirmed')::int<>i-2 then raise exception 'Pendente contou';end if;
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',idv,'amount',centsv,'paid_amount',centsv,'transaction','partnertest-'||idv,'slug','partnertest','method',case when i%2=0 then 'pix' else 'credit_card' end),null);
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',idv,'amount',centsv,'paid_amount',centsv,'transaction','partnertest-'||idv,'slug','partnertest','method','pix'),null);
   first_ids:=array_append(first_ids,idv);
   if i<5 then
     update public.co_aspa_club_profiles set joined_at=prevcycle::timestamptz where member_id=a;
     update public.co_aspa_club_attributions set attributed_at=prevcycle::timestamptz where referred_id=members[i];
     update public.co_aspa_orders set created_at=prevcycle::timestamptz+interval '2 days',paid_at=prevcycle::timestamptz+interval '2 days' where id=idv;
   end if;
   initial:=public.co_aspa_partner_initial_summary(a);
   if (initial->>'confirmed')::int<>i-1 or (initial->>'available_cents')::int<>(case i when 2 then 2500 when 3 then 5000 when 4 then 6563 when 5 then 8126 end) then raise exception 'Bônus inicial incorreto/duplicado: %',initial;end if;
 end loop;
 result:=public.co_aspa_club('dashboard','{}',members[2]);if result->>'referred_by'<>'Parceiro Teste Rollback' or result->'orders'->0->>'plate'<>'ZZP1D22' then raise exception 'Nome/placa não aparece para titular';end if;
 result:=public.co_aspa_club('dashboard','{}',a);if (result->>'bonus_available')::int<>0 or result->'initial'->>'available_cents'<>'8126' or result->'referrals'->0?'plate' then raise exception 'Recompensa dupla, saldo ou privacidade inválida';end if;
 select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=cyclev;if rec.confirmed<>0 or rec.available_cents<>0 then raise exception 'Primeiro pacote contou renovação';end if;
 -- Initial reward spans months and pays once. No payout on preparation.
 select count(*) into cash_before from public.co_portal_cash;
 for i in 1..4 loop
   result:=public.co_aspa_club('admin_prepare_pix',jsonb_build_object('member_code',codev,'reward_kind','initial'),owner);prepared_id:=(result->>'id')::uuid;
   if (select count(*) from public.co_portal_cash)<>cash_before+i-1 then raise exception 'Preparar movimentou caixa';end if;
   if not exists(select 1 from public.co_aspa_partner_payouts where id=prepared_id and cardinality(qualifying_orders)=1 and amount_cents in(2500,1563)) then raise exception 'Comissão inicial não individual';end if;
   perform public.co_aspa_club('admin_record_pix',jsonb_build_object('id',prepared_id,'bank_reference','E'||repeat('7',30)||i::text,'sent',true),owner);
   perform public.co_aspa_club('admin_record_pix',jsonb_build_object('id',prepared_id,'bank_reference','E'||repeat('7',30)||i::text,'sent',true),owner);
 end loop;
 if (select count(*) from public.co_portal_cash)<>cash_before+4 or (public.co_aspa_partner_initial_summary(a)->>'paid_cents')::int<>8126 or (public.co_aspa_partner_initial_summary(a)->>'available_cents')::int<>0 then raise exception 'Comissão não baixada exatamente uma vez';end if;
 -- Simulate all first purchases in previous month, then renew 4 in current month.
 update public.co_aspa_club_attributions set attributed_at=older::timestamptz where referrer_id=a;
 update public.co_aspa_club_profiles set joined_at=older::timestamptz where member_id=a;
 update public.co_aspa_orders set created_at=older::timestamptz+interval '2 days',paid_at=older::timestamptz+interval '2 days' where id=any(first_ids);
 for i in 2..5 loop
   visitsv:=case when i in(2,3) then 4 else 2 end; centsv:=case when visitsv=4 then 20000 else 12500 end; servicev:=case when visitsv=4 then svc else svc2 end; titlev:=case when visitsv=4 then 'Pacote mensal' else 'Pacote quinzenal' end;
   idv:=gen_random_uuid();phonev:='551498765450'||i::text;platev:='ZZP1D2'||i::text;
   insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,plate,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by) values(idv,gen_random_uuid(),servicev,titlev,'Teste Parceiro Rollback',phonev,'Teste',platev,centsv,visitsv,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',owner);
   insert into public.co_aspa_club_orders(order_id,member_id) values(idv,members[i]);
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',idv,'amount',centsv,'paid_amount',centsv,'transaction','partnertest-'||idv,'slug','partnertest','method','pix'),null);
   update public.co_aspa_orders set created_at=prevcycle::timestamptz+interval '3 days',paid_at=prevcycle::timestamptz+interval '3 days' where id=idv;
   next_ids:=array_append(next_ids,idv);
   select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=prevcycle;
   if rec.confirmed<>i-1 or rec.available_cents<>((i-1)/4)*1500 then raise exception 'Renovação individual inválida: %',rec;end if;
 end loop;
 -- Duplicate renewal does not count twice. Different plate does not count toward recurring referral.
 for i in 1..2 loop
   extra:=gen_random_uuid();platev:=case when i=1 then 'ZZP1D22' else 'ZZY1234' end;
   insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,plate,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by) values(extra,gen_random_uuid(),svc,'Pacote mensal','Teste Parceiro Rollback','5514987654502','Teste',platev,20000,4,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',owner);
   insert into public.co_aspa_club_orders(order_id,member_id) values(extra,members[2]);
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',extra,'amount',20000,'paid_amount',20000,'transaction','partnertest-'||extra,'slug','partnertest','method','pix'),null);
 if i=1 then update public.co_aspa_orders set created_at=prevcycle::timestamptz+interval '4 days',paid_at=prevcycle::timestamptz+interval '4 days' where id=extra;end if;
 end loop;
 select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=prevcycle;if rec.confirmed<>4 or rec.available_cents<>1500 then raise exception 'Renovações deveriam gerar R$15';end if;
 select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=cyclev;if rec.available_cents<>0 then raise exception 'Mês aberto liberou comissão';end if;
 if (public.co_aspa_partner_initial_summary(a)->>'available_cents')::int<>0 then raise exception 'Renovação duplicou bônus inicial';end if;
 select count(*) into cash_before from public.co_portal_cash;
 result:=public.co_aspa_club('admin_prepare_pix',jsonb_build_object('member_code',codev,'cycle',prevcycle,'reward_kind','renewal'),owner);prepared_id:=(result->>'id')::uuid;
 if (select amount_cents from public.co_aspa_partner_payouts where id=prepared_id)<>1500 then raise exception 'Preparo não foi R$15';end if;
 perform public.co_aspa_club('admin_record_pix',jsonb_build_object('id',prepared_id,'bank_reference','E'||repeat('8',31),'sent',true),owner);
 perform public.co_aspa_club('admin_record_pix',jsonb_build_object('id',prepared_id,'bank_reference','E'||repeat('8',31),'sent',true),owner);
 if (select count(*) from public.co_portal_cash)<>cash_before+1 or (select amount_cents from public.co_portal_cash where id=(select cash_id from public.co_aspa_partner_payouts where id=prepared_id))<>1500 then raise exception 'Saída renovação incorreta';end if;
 select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=prevcycle;if rec.paid_cents<>1500 or rec.available_cents<>0 then raise exception 'Pix renovação não baixado';end if;
 perform public.co_aspa_agenda('refund',jsonb_build_object('id',next_ids[4]),owner);
 select * into rec from public.co_aspa_partner_cycles(a) c where c.cycle=prevcycle;if rec.confirmed<>3 or rec.adjustment_cents<>1500 or rec.paid_cents<>1500 then raise exception 'Estorno não sinalizado';end if;
 result:=public.co_aspa_club('admin_summary',jsonb_build_object('day',days[1]),owner);if jsonb_array_length(result->'partners')<1 then raise exception 'Parceiro não aparece no painel';end if;
 if has_function_privilege('anon','public.co_aspa_partner_totals(uuid,text,date)','execute') or has_function_privilege('authenticated','public.co_aspa_partner_groups(uuid,text,date)','execute') or has_table_privilege('authenticated','public.co_aspa_partner_payouts','select') or has_table_privilege('anon','public.co_aspa_club_profiles','select') or has_function_privilege('authenticated','public.co_aspa_partner_admin(text,jsonb,uuid)','execute') or has_function_privilege('anon','public.co_aspa_booking_plate(text,jsonb,uuid)','execute') or has_function_privilege('anon','public.co_aspa_referral_first(uuid)','execute') then raise exception 'ACL insegura';end if;
end $test$;
rollback;
select count(*) as registros_teste_persistidos from public.co_aspa_orders where customer_name='Teste Parceiro Rollback';
