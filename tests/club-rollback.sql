-- Only run before launch / in isolated staging. Synthetic purchases and rewards, no PSP calls; rollback.
begin;
do $test$
declare members uuid[]; a uuid; owner uuid; svc uuid; price bigint; days date[]; localday date:=(now() at time zone 'America/Sao_Paulo')::date; codev uuid; oid uuid; tok uuid; p text; i int; result jsonb; refs jsonb; reward uuid; bday date; bslot int; before_cash bigint; after_cash bigint; last_order uuid;
begin
 select array_agg(id) into members from (select id from auth.users where email_confirmed_at is not null and not is_anonymous order by id limit 5) z;
 if coalesce(array_length(members,1),0)<5 then raise exception 'Teste requer cinco contas confirmadas';end if;
 if exists(select 1 from public.co_aspa_club_members where user_id=any(members)) then raise exception 'Teste não deve usar contas Club existentes';end if;
 a:=members[1];select cash_actor into owner from public.co_aspa_settings where singleton;
 select p0.id,p0.price_cents into svc,price from public.co_portal_prices p0 join public.co_aspa_service_rules x on x.service_id=p0.id where p0.area='auto_spa' and lower(p0.title)='pacote mensal' and x.visits=4 limit 1;
 if svc is null then raise exception 'Pacote não encontrado';end if;
 select array_agg(day order by day) into days from (select localday+g as day from generate_series(40,59) g where not exists(select 1 from public.co_aspa_slots s where s.day=localday+g and s.state in('held','reserved','completed','blocked')) order by g limit 5) z;
 if coalesce(array_length(days,1),0)<5 then raise exception 'Sem horários isolados disponíveis';end if;
 result:=public.co_aspa_club('dashboard','{}',a);codev:=(result->>'member_code')::uuid;
 if (result->>'can_refer')::boolean then raise exception 'Conta sem pacote ficou elegível';end if;
 -- Referrer has one genuinely registered payment state, all temporary.
 oid:=gen_random_uuid();tok:=gen_random_uuid();p:='5514987654000';
 if exists(select 1 from public.co_aspa_orders where phone=p) then raise exception 'Telefone de teste em uso';end if;
 insert into public.co_aspa_orders(id,token,service_id,service_title,customer_name,phone,vehicle,amount_cents,visits,source,state,checkout_expires,hold_expires,created_by)
 values(oid,tok,svc,'Pacote mensal','Teste Club rollback',p,'Veículo teste',price,4,'online','hold',now()+interval '15 minutes',now()+interval '18 minutes',owner);
 insert into public.co_aspa_club_orders(order_id,member_id) values(oid,a);
 perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',oid,'amount',price,'paid_amount',price,'transaction','clubtest-'||oid,'slug','clubtest','method','pix'),null);
 result:=public.co_aspa_club('dashboard','{}',a);if not (result->>'can_refer')::boolean then raise exception 'Indicador pago não recebeu link';end if;
 for i in 2..5 loop
   oid:=gen_random_uuid();tok:=gen_random_uuid();p:='551498765400'||i::text;
   if exists(select 1 from public.co_aspa_orders where phone=p) then raise exception 'Telefone de teste em uso';end if;
   select jsonb_agg(jsonb_build_object('day',day,'slot',i-2)) into refs from unnest(days[1:4]) day;
   result:=public.co_aspa_club('reserve',jsonb_build_object('id',oid,'token',tok,'service_id',svc,'expected_cents',price,'headlight_addon',false,'slots',refs,'customer_name','Teste Club rollback','phone',p,'vehicle','Veículo teste','plate','ZZV123'||i::text,'fingerprint','clubtest-'||oid,'referral_code',codev),members[i]);
   if not (result->>'created')::boolean then raise exception 'Reserva não criada';end if;
   result:=public.co_aspa_club('dashboard','{}',a);if (result->>'confirmed')::int<>i-2 then raise exception 'Indicação pendente contou crédito';end if;
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',oid,'amount',price,'paid_amount',price,'transaction','clubtest-'||oid,'slug','clubtest','method',case when i%2=0 then 'pix' else 'credit_card' end),null);
   perform public.co_aspa_agenda('verified_payment',jsonb_build_object('id',oid,'amount',price,'paid_amount',price,'transaction','clubtest-'||oid,'slug','clubtest','method','pix'),null);
   result:=public.co_aspa_club('dashboard','{}',a);
   if (result->>'confirmed')::int<>i-1 or (result->>'bonus_available')::int<>(i-1)/4 then raise exception 'Recompensa inválida ou duplicada: %',result->>'confirmed';end if;
   last_order:=oid;
 end loop;
 -- Bonus appears after 4 verified distinct accounts. No financial entry.
 select count(*) into before_cash from public.co_portal_cash;
 bday:=days[5];bslot:=0;reward:=gen_random_uuid();
 result:=public.co_aspa_club('book_bonus',jsonb_build_object('id',reward,'day',bday,'slot',bslot,'customer_name','Teste Club rollback','phone','5514987654000','vehicle','Veículo teste'),a);
 perform public.co_aspa_club('book_bonus',jsonb_build_object('id',reward,'day',bday,'slot',bslot,'customer_name','Teste Club rollback','phone','5514987654000','vehicle','Veículo teste'),a);
 result:=public.co_aspa_club('dashboard','{}',a);if (result->>'bonus_available')::int<>0 or (result->>'used')::int<>1 then raise exception 'Resgate não idempotente';end if;
 select count(*) into after_cash from public.co_portal_cash;if before_cash<>after_cash then raise exception 'Resgate movimentou caixa';end if;
 begin perform public.co_aspa_club('cancel_bonus',jsonb_build_object('id',reward),members[2]);raise exception 'Outro usuário cancelou bônus';exception when raise_exception then if SQLERRM<>'Reserva não encontrada' then raise;end if;end;
 begin update public.co_aspa_slots set state='cancelled' where id=(select slot_id from public.co_aspa_club_redemptions where id=reward);raise exception 'Desbloqueio indevido permitido';exception when raise_exception then if SQLERRM<>'Horário do Club: use a ação de cancelamento do bônus' then raise;end if;end;
 perform public.co_aspa_club('cancel_bonus',jsonb_build_object('id',reward),a);
 result:=public.co_aspa_club('dashboard','{}',a);if (result->>'bonus_available')::int<>1 then raise exception 'Cancelamento não devolveu bônus';end if;
 perform public.co_aspa_agenda('refund',jsonb_build_object('id',last_order),owner);
 result:=public.co_aspa_club('dashboard','{}',a);if (result->>'confirmed')::int<>3 or (result->>'bonus_available')::int<>0 then raise exception 'Estorno não recalculou bônus';end if;
 result:=public.co_aspa_club('dashboard','{}',members[2]);if (result->>'confirmed')::int<>0 or jsonb_array_length(result->'orders')<>1 then raise exception 'Histórico vazou ou contagem errada';end if;
 result:=public.co_aspa_club('admin_summary',jsonb_build_object('day',bday),owner);
 if (result->>'confirmed')::int<>3 or (result->>'members')::int<>5 then raise exception 'Painel interno divergente';end if;
 if has_function_privilege('anon','public.co_aspa_club(text,jsonb,uuid)','execute') or has_function_privilege('authenticated','public.co_aspa_club(text,jsonb,uuid)','execute') or has_table_privilege('authenticated','public.co_aspa_club_orders','select') or has_table_privilege('anon','public.co_aspa_club_attributions','select') then raise exception 'Permissões inseguras';end if;
end $test$;
rollback;
select count(*) as registros_teste_persistidos from public.co_aspa_orders where customer_name='Teste Club rollback';
