-- Synthetic request/receipt only. No PSP, no real charge, no retained rows.
begin;
do $test$
declare owner uuid; member uuid; r jsonb; before_cash bigint; expiry timestamptz; ref text:='SCALETEST-'||gen_random_uuid()::text; 
begin
 select user_id into owner from public.co_portal_admin where exists(select 1 from auth.users where id=user_id and email_confirmed_at is not null and not is_anonymous) limit 1;
 select id into member from auth.users u where email_confirmed_at is not null and not is_anonymous and not exists(select 1 from public.co_portal_admin where user_id=u.id) and not exists(select 1 from public.co_scale_access where user_id=u.id) limit 1;
 if owner is null or member is null then raise exception 'Teste requer contas isoladas';end if;
 if has_function_privilege('authenticated','public.co_scale_api(text,jsonb,uuid)','execute') or has_function_privilege('anon','public.co_scale_api(text,jsonb,uuid)','execute') or has_table_privilege('authenticated','public.co_scale_payments','select') then raise exception 'Permissões inseguras';end if;
 execute 'set local role service_role';
 r:=public.co_scale_api('status','{}',member);
 if (r->>'active')::boolean or r->>'price_cents'<>'1990' or r->'defaults'<>'{}'::jsonb then raise exception 'Status inicial incorreto';end if;
 begin perform public.co_scale_api('admin_list','{}',member); raise exception 'Usuário comum acessou lista'; exception when raise_exception then if sqlerrm not like 'Acesso administrativo%' then raise;end if;end;
 perform public.co_scale_api('request','{"verified_email":"scale-test@example.invalid"}',member);
 perform public.co_scale_api('request','{"verified_email":"scale-test@example.invalid"}',member);
 r:=public.co_scale_api('status','{}',member);
 if (r->>'active')::boolean or not (r->>'pending')::boolean then raise exception 'Solicitação liberou sem pagamento';end if;
 select count(*) into before_cash from public.co_portal_cash;
 begin perform public.co_scale_api('admin_confirm',jsonb_build_object('user_id',member,'reference',ref,'method','pix','amount_cents',1990,'received',false),owner);raise exception 'Pagamento não recebido aceito';exception when raise_exception then if sqlerrm not like 'Confirme o recebimento%' then raise;end if;end;
 r:=public.co_scale_api('admin_confirm',jsonb_build_object('user_id',member,'reference',ref,'method','pix','amount_cents',1990,'received',true),owner);expiry:=(r->>'active_until')::timestamptz;
 perform public.co_scale_api('admin_confirm',jsonb_build_object('user_id',member,'reference',ref,'method','pix','amount_cents',1990,'received',true),owner);
 if (select count(*) from public.co_portal_cash)<>before_cash+1 then raise exception 'Recebimento duplicado';end if;
 r:=public.co_scale_api('status','{}',member);if not (r->>'active')::boolean or (r->>'pending')::boolean then raise exception 'Ativação incorreta';end if;
 perform public.co_scale_api('request','{"verified_email":"scale-test@example.invalid"}',member);
 r:=public.co_scale_api('admin_confirm',jsonb_build_object('user_id',member,'reference',ref||'-R','method','pix','amount_cents',1990,'received',true),owner);
 if (r->>'active_until')::timestamptz<>expiry+interval '1 month' then raise exception 'Renovação perdeu período';end if;
 perform public.co_scale_api('request','{"verified_email":"scale-test@example.invalid"}',member);perform public.co_scale_api('cancel_request','{}',member);
 r:=public.co_scale_api('status','{}',member);if not (r->>'active')::boolean or (r->>'pending')::boolean then raise exception 'Cancelamento afetou acesso válido';end if;
 update public.co_scale_access set active_until=now()-interval '1 second' where user_id=member;
 if (public.co_scale_api('status','{}',member)->>'active')::boolean then raise exception 'Acesso vencido liberado';end if;
end $test$;
rollback;
select count(*) as test_payments_remaining from public.co_scale_payments where reference like 'SCALETEST-%';
