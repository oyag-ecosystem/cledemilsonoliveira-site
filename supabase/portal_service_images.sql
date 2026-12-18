-- Catálogo de serviços: foto opcional por item, com armazenamento privado.
alter table public.co_portal_prices
  add column image_path text,
  add constraint co_prices_image_path_unique unique (image_path),
  add constraint co_prices_image_path_format check (
    image_path is null or
    (split_part(image_path,'/',1) = area and image_path ~ '^(auto_spa|digital|escala_prime|oyag|educacao|loja)/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.](jpg|png|webp)$')
  );
insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('co-portal-services','co-portal-services',false,5242880,array['image/jpeg','image/png','image/webp']);
create policy co_services_storage_admin_insert on storage.objects for insert to authenticated with check (
  bucket_id='co-portal-services' and
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())) and
  name ~ '^(auto_spa|digital|escala_prime|oyag|educacao|loja)/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}[.](jpg|png|webp)$'
);
create policy co_services_storage_admin_read on storage.objects for select to authenticated using (
  bucket_id='co-portal-services' and
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid()))
);
create policy co_services_storage_published_read on storage.objects for select to anon,authenticated using (
  bucket_id='co-portal-services' and
  exists (select 1 from public.co_portal_prices p where p.image_path=objects.name and p.published)
);
create policy co_services_storage_admin_delete on storage.objects for delete to authenticated using (
  bucket_id='co-portal-services' and
  exists (select 1 from public.co_portal_admin a where a.user_id=(select auth.uid())) and
  not exists (select 1 from public.co_portal_prices p where p.image_path=objects.name)
);