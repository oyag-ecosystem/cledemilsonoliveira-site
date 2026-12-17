-- Optional promotional artwork; existing offers retain all values.
alter table public.co_portal_promotions
 add column image_path text,
 add constraint co_promos_image_path_check check(image_path is null or image_path ~ ('^'||area||'/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.](jpg|png|webp)$')),
 add constraint co_promos_image_path_unique unique(image_path);

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('co-portal-promotions','co-portal-promotions',false,5242880,array['image/jpeg','image/png','image/webp']);

create policy co_promo_storage_admin_insert on storage.objects for insert to authenticated with check (
 bucket_id='co-portal-promotions' and exists(select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
 and name ~ '^(auto_spa|digital|escala_prime|oyag|educacao|loja)/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.](jpg|png|webp)$'
);
create policy co_promo_storage_admin_read on storage.objects for select to authenticated using (
 bucket_id='co-portal-promotions' and exists(select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
);
create policy co_promo_storage_admin_delete on storage.objects for delete to authenticated using (
 bucket_id='co-portal-promotions' and exists(select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
 and not exists(select 1 from public.co_portal_promotions p where p.image_path=storage.objects.name)
);
create policy co_promo_storage_published_read on storage.objects for select to anon,authenticated using (
 bucket_id='co-portal-promotions' and exists(select 1 from public.co_portal_promotions p
  where p.image_path=storage.objects.name and p.published
  and (now() at time zone 'America/Sao_Paulo')::date between p.start_on and p.end_on)
);
