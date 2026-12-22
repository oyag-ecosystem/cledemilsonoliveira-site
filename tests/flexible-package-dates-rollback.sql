begin;
do $test$
declare a uuid; svc uuid; svc2 uuid; idv uuid; d date; d2 date; amt bigint; p jsonb; r jsonb; ld date:=(now() at time zone 'America/Sao_Paulo')::date; i int; rejected boolean;
begin
 select cash_actor into a from public.co_aspa_settings where singleton;
 select p.id,p.price_cents into svc,amt from public.co_portal_prices p join public.co_aspa_service_rules rr on rr.service_id=p.id where p.area='auto_spa' and rr.visits=4 and p.price_cents>0 limit 1;
 select p.id into svc2 from public.co_portal_prices p join public.co_aspa_service_rules rr on rr.service_id=p.id where p.area='auto_spa' and rr.visits=2 and p.price_cents>0 limit 1;
 select ld+g into d from generate_series(3,27) g where not exists(select 1 from public.co_aspa_slots s where s.day between ld+g and ld+g+5 and s.state<>'cancelled') limit 1;
 if a is null or svc is null or svc2 is null or d is null then raise exception 'Dados insuficientes';end if;
 idv:=gen_random_uuid();
 p:=jsonb_build_object('id',idv,'token',gen_random_uuid(),'service_id',svc,'amount_cents',amt,'customer_name','Teste Datas Livres','phone','5514987654901','vehicle','Teste','plate','ZZZ1A24','slots',jsonb_build_array(jsonb_build_object('day',d,'slot',48),jsonb_build_object('day',d+1,'slot',48),jsonb_build_object('day',d+2,'slot',48),jsonb_build_object('day',d+3,'slot',48)));
 perform public.co_aspa_booking_plate('manual',p,a);
 if (select count(*) from public.co_aspa_slots where order_id=idv and state='reserved')<>4 then raise exception 'Mensal falhou';end if;
 select (p.price_cents) into amt from public.co_portal_prices p where id=svc2;
 idv:=gen_random_uuid();
 p:=jsonb_build_object('id',idv,'token',gen_random_uuid(),'service_id',svc2,'amount_cents',amt,'customer_name','Teste Datas Livres','phone','5514987654902','vehicle','Teste','plate','ZZZ1A25','slots',jsonb_build_array(jsonb_build_object('day',d,'slot',63),jsonb_build_object('day',d+4,'slot',63)));
 perform public.co_aspa_booking_plate('manual',p,a);
 if (select count(*) from public.co_aspa_slots where order_id=idv and state='reserved')<>2 then raise exception 'Quinzenal falhou';end if;
 rejected:=false;begin perform public.co_aspa_booking_plate('manual',p||jsonb_build_object('id',gen_random_uuid(),'token',gen_random_uuid(),'slots',jsonb_build_array(jsonb_build_object('day',d,'slot',80),jsonb_build_object('day',d+31,'slot',80))),a);exception when others then rejected:=true;end;
 if not rejected then raise exception 'Limite de 30 dias ignorado';end if;
end $test$;
rollback;