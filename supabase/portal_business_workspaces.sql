-- Isolated personal portal business workspaces. No changes to other OYAG tables.
create table public.co_portal_cash (
 id uuid primary key default gen_random_uuid(),
 area text not null references public.co_portal_contacts(slug) check (area in ('auto_spa','digital','escala_prime','oyag','educacao','loja')),
 occurred_on date not null check (occurred_on >= date '2000-01-01' and occurred_on <= date '2100-12-31'),
 direction text not null check(direction in ('entrada','saida')),
 amount_cents bigint not null check(amount_cents between 1 and 999999999999),
 description text not null check(char_length(btrim(description)) between 1 and 240),
 payment_method text not null check(payment_method in ('pix','dinheiro','credito','debito','transferencia','outro')),
 reversal_of uuid unique references public.co_portal_cash(id),
 created_at timestamptz not null default now(),
 created_by uuid not null default auth.uid(),
 check(reversal_of is null or reversal_of<>id)
);
create index co_cash_area_date on public.co_portal_cash(area,occurred_on desc,created_at desc,id);
alter table public.co_portal_cash enable row level security;
revoke all on public.co_portal_cash from anon,authenticated;
grant select on public.co_portal_cash to authenticated;
grant insert(id,area,occurred_on,direction,amount_cents,description,payment_method,reversal_of) on public.co_portal_cash to authenticated;
create policy co_cash_read on public.co_portal_cash for select to authenticated using (exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
create policy co_cash_add on public.co_portal_cash for insert to authenticated with check (exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())) and created_by=(select auth.uid()));
create function public.co_portal_validate_reversal() returns trigger language plpgsql security invoker set search_path=pg_catalog,public as $$
declare original public.co_portal_cash%rowtype;
begin
 if new.reversal_of is not null then
  select * into original from public.co_portal_cash where id=new.reversal_of;
  if not found or original.reversal_of is not null or original.area<>new.area or original.amount_cents<>new.amount_cents or original.direction=new.direction or original.payment_method<>new.payment_method or new.occurred_on<original.occurred_on then
   raise exception 'Estorno inválido' using errcode='23514';
  end if;
 end if;
 return new;
end $$;
revoke all on function public.co_portal_validate_reversal() from public,anon,authenticated;
create trigger co_cash_validate before insert on public.co_portal_cash for each row execute function public.co_portal_validate_reversal();
create function public.co_portal_cash_summary(p_area text,p_start date,p_end date)
returns table(entradas bigint,saidas bigint,saldo_anterior bigint,saldo_final bigint)
language sql stable security invoker set search_path=pg_catalog,public as $$
 select coalesce(sum(amount_cents) filter(where direction='entrada' and occurred_on between p_start and p_end),0)::bigint,
 coalesce(sum(amount_cents) filter(where direction='saida' and occurred_on between p_start and p_end),0)::bigint,
 coalesce(sum(case when direction='entrada' then amount_cents else -amount_cents end) filter(where occurred_on<p_start),0)::bigint,
 coalesce(sum(case when direction='entrada' then amount_cents else -amount_cents end) filter(where occurred_on<=p_end),0)::bigint
 from public.co_portal_cash where area=p_area and exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())) and p_start<=p_end
$$;
revoke all on function public.co_portal_cash_summary(text,date,date) from public,anon,authenticated;
grant execute on function public.co_portal_cash_summary(text,date,date) to authenticated;
create table public.co_portal_prices(
 id uuid primary key default gen_random_uuid(),
 area text not null references public.co_portal_contacts(slug) check(area in ('auto_spa','digital','escala_prime','oyag','educacao','loja')),
 title text not null check(char_length(btrim(title)) between 1 and 100),
 description text not null default '' check(char_length(description)<=500),
 price_cents bigint check(price_cents between 0 and 999999999999),
 published boolean not null default false,
 sort_order integer not null default 0 check(sort_order between 0 and 9999),
 created_at timestamptz not null default now()
);
create index co_prices_area on public.co_portal_prices(area,published,sort_order);
alter table public.co_portal_prices enable row level security;
revoke all on public.co_portal_prices from anon,authenticated;
grant select on public.co_portal_prices to anon,authenticated;
grant insert,update,delete on public.co_portal_prices to authenticated;
create policy co_prices_public_read on public.co_portal_prices for select to anon,authenticated using(published);
create policy co_prices_admin on public.co_portal_prices for all to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))) with check(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
insert into public.co_portal_prices(area,title,description,price_cents,published,sort_order) values
 ('auto_spa','Lavagem avulsa','Cuidado com a limpeza e apresentação do seu veículo.',7000,true,10),
 ('auto_spa','Pacote mensal','Quatro lavagens com pagamento antecipado, para manter o cuidado ao longo do mês.',20000,true,20),
 ('auto_spa','Polimento e cristalização','Tratamento voltado ao acabamento e ao brilho da pintura, conforme avaliação do veículo.',50000,true,30);
create table public.co_portal_gallery(
 id uuid primary key default gen_random_uuid(),
 area text not null references public.co_portal_contacts(slug) check(area in ('auto_spa','digital','escala_prime','oyag','educacao','loja')),
 title text not null check(char_length(btrim(title)) between 1 and 100),
 description text not null default '' check(char_length(description)<=500),
 image_path text not null unique,
 after_path text unique,
 published boolean not null default false,
 created_at timestamptz not null default now(),
 check(image_path ~ ('^'||area||'/[a-f0-9-]{36}[.](jpg|png|webp)$')),
 check(after_path is null or (after_path<>image_path and after_path ~ ('^'||area||'/[a-f0-9-]{36}[.](jpg|png|webp)$')))
);
create index co_gallery_area on public.co_portal_gallery(area,published,created_at desc);
alter table public.co_portal_gallery enable row level security;
revoke all on public.co_portal_gallery from anon,authenticated;
grant select on public.co_portal_gallery to anon,authenticated;
grant insert,update,delete on public.co_portal_gallery to authenticated;
create policy co_gallery_public_read on public.co_portal_gallery for select to anon,authenticated using(published);
create policy co_gallery_admin on public.co_portal_gallery for all to authenticated using(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))) with check(exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('co-portal-gallery','co-portal-gallery',false,5242880,array['image/jpeg','image/png','image/webp']);
create policy co_gallery_storage_admin_insert on storage.objects for insert to authenticated with check(
 bucket_id='co-portal-gallery' and exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())) and name ~ '^(auto_spa|digital|escala_prime|oyag|educacao|loja)/[a-f0-9-]{36}[.](jpg|png|webp)$'
);
create policy co_gallery_storage_admin_read on storage.objects for select to authenticated using(bucket_id='co-portal-gallery' and exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
create policy co_gallery_storage_admin_delete on storage.objects for delete to authenticated using(bucket_id='co-portal-gallery' and exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())));
create policy co_gallery_storage_published_read on storage.objects for select to anon,authenticated using(
 bucket_id='co-portal-gallery' and exists(select 1 from public.co_portal_gallery g where g.published and (g.image_path=name or g.after_path=name))
);
