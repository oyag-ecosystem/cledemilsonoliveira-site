-- Portal Cledemilson Oliveira: estruturas independentes das tabelas OYAG.
-- RASCUNHO NÃO APLICADO. Aguardar autorização explícita para o projeto compartilhado.
-- O contato principal inicia vazio; configurar o número público autorizado na central.
-- A conta administrativa deve ser vinculada separadamente por UUID, após confirmação do titular.
BEGIN;
CREATE TABLE public.co_portal_admin (
  singleton boolean PRIMARY KEY DEFAULT true CHECK (singleton),
  user_id uuid NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT
);
CREATE TABLE public.co_portal_contacts (
  slug text PRIMARY KEY CHECK (slug IN ('geral','auto_spa','digital','oyag','educacao','loja','escala_prime','primora')),
  whatsapp text CHECK (whatsapp IS NULL OR whatsapp ~ '^55[1-9][0-9][2-9][0-9]{7,8}$')
);
CREATE TABLE public.co_portal_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  area text NOT NULL REFERENCES public.co_portal_contacts(slug) ON DELETE RESTRICT,
  title text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 200),
  done boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.co_portal_admin ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.co_portal_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.co_portal_tasks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.co_portal_admin, public.co_portal_contacts, public.co_portal_tasks FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.co_portal_admin TO authenticated;
GRANT SELECT ON public.co_portal_contacts TO anon, authenticated;
GRANT UPDATE (whatsapp) ON public.co_portal_contacts TO authenticated;
GRANT SELECT, DELETE ON public.co_portal_tasks TO authenticated;
GRANT INSERT (title, area), UPDATE (done) ON public.co_portal_tasks TO authenticated;
CREATE POLICY co_admin_self ON public.co_portal_admin FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()));
CREATE POLICY co_contacts_public_read ON public.co_portal_contacts FOR SELECT TO anon, authenticated
  USING (true);
CREATE POLICY co_contacts_owner_update ON public.co_portal_contacts FOR UPDATE TO authenticated
  USING (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())))
  WITH CHECK (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())));
CREATE POLICY co_tasks_owner_read ON public.co_portal_tasks FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())));
CREATE POLICY co_tasks_owner_add ON public.co_portal_tasks FOR INSERT TO authenticated
  WITH CHECK (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())));
CREATE POLICY co_tasks_owner_update ON public.co_portal_tasks FOR UPDATE TO authenticated
  USING (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())))
  WITH CHECK (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())));
CREATE POLICY co_tasks_owner_delete ON public.co_portal_tasks FOR DELETE TO authenticated
  USING (EXISTS (SELECT 1 FROM public.co_portal_admin a WHERE a.user_id = (SELECT auth.uid())));
INSERT INTO public.co_portal_contacts (slug,whatsapp) VALUES
 ('geral',NULL),('auto_spa',NULL),('digital',NULL),('oyag',NULL),('educacao',NULL),('loja',NULL);
COMMIT;
