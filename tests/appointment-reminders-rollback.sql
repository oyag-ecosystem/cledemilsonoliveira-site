begin;
do $test$
declare a uuid; svc uuid; o uuid:=gen_random_uuid(); s uuid; tok uuid; d date:=(now() at time zone 'America/Sao_Paulo')::date+1; ss int; r jsonb; amt bigint;
begin
 select cash_actor into a from public.co_aspa_settings where singleton;
 select p.id,p.price_cents into svc,amt from public.co_portal_prices p join public.co_aspa_service_rules q on q.service_id=p.id where p.area='auto_spa' and q.visits=1 and p.price_cents>0 limit 1;
 select (x->>'slot')::int into ss from jsonb_array_elements(public.co_aspa_free_starts(d)) x where (x->>'free')::boolean limit 1;
 if a is null or svc is null or ss is null then raise exception 'Teste sem dados isolados';end if;
 perform public.co_aspa_booking_plate('manual',jsonb_build_object('id',o,'token',gen_random_uuid(),'service_id',svc,'amount_cents',amt,'customer_name','Teste Rollback','phone','5514987654900','vehicle','Teste','plate','ZZZ1A23','slots',jsonb_build_array(jsonb_build_object('day',d,'slot',ss))),a);
 select id into s from public.co_aspa_slots where order_id=o and state='reserved';
 perform public.co_aspa_reminders('admin_list','{}',a);
 select token into tok from public.co_aspa_appointment_reminders where slot_id=s;
 if tok is null then raise exception 'Lembrete não gerado';end if;
 r:=public.co_aspa_reminders('public_get',jsonb_build_object('token',tok),null);
 if r->>'plate'<>'ZZZ1A23' or r ? 'phone' or r ? 'customer_name' then raise exception 'Dados públicos incorretos';end if;
 perform public.co_aspa_reminders('admin_mark',jsonb_build_object('slot_id',s,'response','sent'),a);
 r:=public.co_aspa_reminders('public_reply',jsonb_build_object('token',tok,'response','confirmed'),null);
 if r->>'response'<>'confirmed' then raise exception 'Confirmação falhou';end if;
 r:=public.co_aspa_reminders('public_reply',jsonb_build_object('token',tok,'response','reschedule'),null);
 if r->>'response'<>'reschedule' or (select state from public.co_aspa_slots where id=s)<>'reserved' then raise exception 'Remarcação alterou reserva';end if;
 if has_function_privilege('anon','public.co_aspa_reminders(text,jsonb,uuid)','execute') or has_table_privilege('authenticated','public.co_aspa_appointment_reminders','select') then raise exception 'Permissão indevida';end if;
end $test$;
rollback;