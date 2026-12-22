-- Never persists synthetic preferences or payments.
begin;
do $test$
declare owner uuid; member uuid; s jsonb; r jsonb;
begin
 select user_id into owner from public.co_portal_admin where exists(select 1 from auth.users where id=user_id and email_confirmed_at is not null and not is_anonymous) and not exists(select 1 from public.co_scale_preferences where user_id=co_portal_admin.user_id) limit 1;
 select id into member from auth.users u where email_confirmed_at is not null and not is_anonymous and not exists(select 1 from public.co_portal_admin where user_id=u.id) and not exists(select 1 from public.co_scale_access where user_id=u.id) and not exists(select 1 from public.co_scale_preferences where user_id=u.id) limit 1;
 if owner is null or member is null then raise exception 'Requires isolated test accounts';end if;
 if has_function_privilege('authenticated','public.co_scale_preferences_api(text,jsonb,uuid)','execute') or has_function_privilege('anon','public.co_scale_preferences_api(text,jsonb,uuid)','execute') or has_table_privilege('authenticated','public.co_scale_preferences','select') or has_table_privilege('anon','public.co_scale_preferences','select') then raise exception 'Unsafe privileges';end if;
 execute 'set local role service_role';
 s:='{"hours":8,"hourly":30,"target":10000,"netRate":0,"categories":[{"name":"SCALE_PREF_TEST","kind":"expense","mode":"percent","value":8,"basePercent":100}]}'::jsonb;
 begin perform public.co_scale_preferences_api('save',jsonb_build_object('settings',s),member);raise exception 'Expired/unpaid account accepted';exception when raise_exception then if sqlerrm not like 'Ative ou renove%' then raise;end if;end;
 insert into public.co_scale_access(user_id,email,active_until) values(member,'test@example.invalid',now()+interval '1 day');
 perform public.co_scale_preferences_api('save',jsonb_build_object('settings',s),member);
 if (public.co_scale_preferences_api('load','{}',member)->'settings') is distinct from s then raise exception 'Save/load mismatch';end if;
 if public.co_scale_preferences_api('load',jsonb_build_object('user_id',member),owner)->'settings' is distinct from 'null'::jsonb then raise exception 'Cross-account access';end if;
 perform public.co_scale_preferences_api('save',jsonb_build_object('settings',s||'{"categories":[]}'::jsonb),owner);
 if public.co_scale_preferences_api('load','{}',owner)->'settings'->'categories' is distinct from '[]'::jsonb then raise exception 'Empty categories did not persist';end if;
 if public.co_scale_preferences_api('load','{}',member)->'settings' is distinct from s then raise exception 'Cross-account modification';end if;
 perform public.co_scale_preferences_api('delete',jsonb_build_object('user_id',member),owner);
 if public.co_scale_preferences_api('load','{}',member)->'settings' is distinct from s then raise exception 'Cross-account deletion';end if;
 perform public.co_scale_preferences_api('delete','{}',member);
 if public.co_scale_preferences_api('load','{}',member)->'settings' is distinct from 'null'::jsonb then raise exception 'Delete failed';end if;
end $test$;
rollback;
select count(*) as test_preferences_remaining from public.co_scale_preferences where settings::text like '%SCALE_PREF_TEST%';
