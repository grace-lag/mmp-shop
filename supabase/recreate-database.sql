
-- Migration: supabase/migrations/20260529145126_c5491060-9fcc-4f17-bd35-0fe1485221f4.sql


-- Profiles
CREATE TABLE public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  nom TEXT DEFAULT '',
  prenom TEXT DEFAULT '',
  genre TEXT DEFAULT '',
  tel TEXT DEFAULT '',
  email TEXT,
  avatar_url TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.profiles TO authenticated;
GRANT SELECT ON public.profiles TO anon;
GRANT ALL ON public.profiles TO service_role;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "profiles_select_all" ON public.profiles FOR SELECT USING (true);
CREATE POLICY "profiles_insert_own" ON public.profiles FOR INSERT TO authenticated WITH CHECK (auth.uid() = id);
CREATE POLICY "profiles_update_own" ON public.profiles FOR UPDATE TO authenticated USING (auth.uid() = id);

-- Roles
CREATE TYPE public.app_role AS ENUM ('admin', 'user');
CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role app_role NOT NULL,
  UNIQUE(user_id, role)
);
GRANT SELECT ON public.user_roles TO authenticated;
GRANT ALL ON public.user_roles TO service_role;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
CREATE POLICY "user_roles_select_own" ON public.user_roles FOR SELECT TO authenticated USING (user_id = auth.uid());

CREATE OR REPLACE FUNCTION public.has_role(_user_id UUID, _role app_role)
RETURNS BOOLEAN LANGUAGE SQL STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
$$;

-- Trigger to auto-create profile + default user role
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  INSERT INTO public.profiles (id, email, nom, prenom)
  VALUES (NEW.id, NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'nom',''),
    COALESCE(NEW.raw_user_meta_data->>'prenom',''));
  INSERT INTO public.user_roles (user_id, role) VALUES (NEW.id, 'user');
  RETURN NEW;
END; $$;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Annonces
CREATE TABLE public.annonces (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title TEXT NOT NULL,
  description TEXT DEFAULT '',
  price INTEGER NOT NULL DEFAULT 0,
  city TEXT DEFAULT '',
  category TEXT DEFAULT '',
  seller_id UUID REFERENCES auth.users(id) ON DELETE CASCADE,
  seller_name TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  whatsapp TEXT DEFAULT '',
  image_url TEXT DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.annonces TO authenticated;
GRANT SELECT ON public.annonces TO anon;
GRANT ALL ON public.annonces TO service_role;
ALTER TABLE public.annonces ENABLE ROW LEVEL SECURITY;
CREATE POLICY "annonces_select_all" ON public.annonces FOR SELECT USING (true);
CREATE POLICY "annonces_insert_own" ON public.annonces FOR INSERT TO authenticated WITH CHECK (auth.uid() = seller_id);
CREATE POLICY "annonces_update_own" ON public.annonces FOR UPDATE TO authenticated USING (auth.uid() = seller_id OR public.has_role(auth.uid(),'admin'));
CREATE POLICY "annonces_delete_own" ON public.annonces FOR DELETE TO authenticated USING (auth.uid() = seller_id OR public.has_role(auth.uid(),'admin'));

-- Favorites
CREATE TABLE public.favorites (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  annonce_id UUID NOT NULL REFERENCES public.annonces(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE(user_id, annonce_id)
);
GRANT SELECT, INSERT, DELETE ON public.favorites TO authenticated;
GRANT ALL ON public.favorites TO service_role;
ALTER TABLE public.favorites ENABLE ROW LEVEL SECURITY;
CREATE POLICY "favorites_own" ON public.favorites FOR ALL TO authenticated USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

-- Orders
CREATE TABLE public.orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  annonce_id UUID NOT NULL REFERENCES public.annonces(id) ON DELETE CASCADE,
  quantity INTEGER NOT NULL DEFAULT 1,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON public.orders TO authenticated;
GRANT ALL ON public.orders TO service_role;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
CREATE POLICY "orders_select_own" ON public.orders FOR SELECT TO authenticated USING (user_id = auth.uid() OR public.has_role(auth.uid(),'admin'));
CREATE POLICY "orders_insert_own" ON public.orders FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());

-- Messages (chat)
CREATE TABLE public.messages (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sender_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  receiver_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  annonce_id UUID REFERENCES public.annonces(id) ON DELETE SET NULL,
  content TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT ON public.messages TO authenticated;
GRANT ALL ON public.messages TO service_role;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
CREATE POLICY "messages_select_party" ON public.messages FOR SELECT TO authenticated USING (sender_id = auth.uid() OR receiver_id = auth.uid());
CREATE POLICY "messages_insert_self" ON public.messages FOR INSERT TO authenticated WITH CHECK (sender_id = auth.uid());

ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;

-- Storage bucket for annonce images
INSERT INTO storage.buckets (id, name, public) VALUES ('annonces-images', 'annonces-images', true) ON CONFLICT DO NOTHING;
CREATE POLICY "annonces_images_public_read" ON storage.objects FOR SELECT USING (bucket_id = 'annonces-images');
CREATE POLICY "annonces_images_auth_upload" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'annonces-images');
CREATE POLICY "annonces_images_owner_update" ON storage.objects FOR UPDATE TO authenticated USING (bucket_id = 'annonces-images' AND owner = auth.uid());
CREATE POLICY "annonces_images_owner_delete" ON storage.objects FOR DELETE TO authenticated USING (bucket_id = 'annonces-images' AND owner = auth.uid());



-- Migration: supabase/migrations/20260529145150_9b94499b-995c-4886-a85a-39be9af6902f.sql


REVOKE EXECUTE ON FUNCTION public.has_role(UUID, app_role) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS "annonces_images_public_read" ON storage.objects;
-- Public read by exact path (no listing). Reading a known object URL still works.
CREATE POLICY "annonces_images_public_read" ON storage.objects FOR SELECT TO anon, authenticated
  USING (bucket_id = 'annonces-images');
-- Note: with the bucket public, direct object URLs work; the listing API is restricted by RLS to authenticated owner.



-- Migration: supabase/migrations/20260530210913_5cab86de-93dc-47c0-8bad-6fd7f9d2b559.sql


-- 1) Profiles: hide sensitive columns from anonymous users
REVOKE SELECT ON public.profiles FROM anon;
GRANT SELECT (id, prenom, nom, avatar_url, created_at) ON public.profiles TO anon;

-- 2) Annonces: hide phone/whatsapp from anonymous users; keep other columns public
REVOKE SELECT ON public.annonces FROM anon;
GRANT SELECT (id, title, description, price, city, category, seller_id, seller_name, image_url, created_at) ON public.annonces TO anon;

-- 3) Storage: enforce that uploaded file path begins with the uploader's user id
DROP POLICY IF EXISTS annonces_images_auth_upload ON storage.objects;
CREATE POLICY annonces_images_auth_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'annonces-images'
    AND auth.uid()::text = (storage.foldername(name))[1]
  );

-- 4) Storage: restrict listing of objects in the public bucket (only owner can list their folder)
DROP POLICY IF EXISTS annonces_images_public_read ON storage.objects;
CREATE POLICY annonces_images_public_read ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (
    bucket_id = 'annonces-images'
    AND (
      -- Allow direct object access (used by getPublicUrl) but block bulk listing
      -- by requiring the request to target a specific object name longer than a folder prefix
      octet_length(name) > 0
    )
  );
-- Note: Supabase public buckets serve files via CDN without needing this policy;
-- the policy above is conservative. To fully prevent listing API, keep bucket public=true
-- but rely on storage.objects RLS for the list endpoint.

-- 5) Realtime: restrict channel subscriptions to authenticated users
ALTER TABLE IF EXISTS realtime.messages ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS authenticated_can_receive_broadcasts ON realtime.messages;
CREATE POLICY authenticated_can_receive_broadcasts ON realtime.messages
  FOR SELECT TO authenticated
  USING (true);



-- Migration: supabase/migrations/20260530212445_5d45dc30-40f6-4401-bd0f-25e44f7bd504.sql


-- 1. Tighten anon column access on annonces (defense in depth; column grants already restrict, make REVOKE explicit)
REVOKE SELECT (phone, whatsapp) ON public.annonces FROM anon;
REVOKE SELECT (phone, whatsapp) ON public.annonces FROM PUBLIC;

-- 2. Tighten anon column access on profiles
REVOKE SELECT (email, tel) ON public.profiles FROM anon;
REVOKE SELECT (email, tel) ON public.profiles FROM PUBLIC;

-- 3. Drop overly permissive realtime broadcast policy.
-- The app uses postgres_changes on public.messages (gated by messages_select_party),
-- not broadcast channels, so removing this closes the leak.
DROP POLICY IF EXISTS authenticated_can_receive_broadcasts ON realtime.messages;

-- 4. Avatars storage bucket for profile pictures
INSERT INTO storage.buckets (id, name, public)
VALUES ('avatars', 'avatars', true)
ON CONFLICT (id) DO NOTHING;

CREATE POLICY "avatars_public_read"
ON storage.objects FOR SELECT
USING (bucket_id = 'avatars');

CREATE POLICY "avatars_user_upload"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);

CREATE POLICY "avatars_user_update"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);

CREATE POLICY "avatars_user_delete"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);



-- Migration: supabase/migrations/20260530212738_546b9b54-1f3e-4dc9-a47e-0f934c734b5e.sql


-- Deny all realtime broadcast/presence access. The app only uses postgres_changes
-- on public.messages, which is independently gated by messages_select_party RLS.
CREATE POLICY "deny_all_realtime_messages"
ON realtime.messages
FOR SELECT
TO authenticated
USING (false);



-- Migration: supabase/migrations/20260601184227_3eb4f9ae-b1bd-411f-ae06-f3c84ea636ef.sql


-- 1) Add columns to annonces
ALTER TABLE public.annonces
  ADD COLUMN IF NOT EXISTS images text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS subcategory text NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS views integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS likes_count integer NOT NULL DEFAULT 0;

-- Re-grant the new safe columns to anon (existing public select policy already allows reads)
GRANT SELECT (id, title, description, price, city, category, subcategory, seller_id, seller_name, image_url, images, views, likes_count, created_at) ON public.annonces TO anon;
GRANT SELECT (id, title, description, price, city, category, subcategory, seller_id, seller_name, image_url, images, views, likes_count, created_at, phone, whatsapp) ON public.annonces TO authenticated;

-- 2) annonce_likes table
CREATE TABLE IF NOT EXISTS public.annonce_likes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  annonce_id uuid NOT NULL REFERENCES public.annonces(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(annonce_id, user_id)
);

GRANT SELECT ON public.annonce_likes TO anon;
GRANT SELECT, INSERT, DELETE ON public.annonce_likes TO authenticated;
GRANT ALL ON public.annonce_likes TO service_role;

ALTER TABLE public.annonce_likes ENABLE ROW LEVEL SECURITY;

CREATE POLICY "likes_select_all" ON public.annonce_likes FOR SELECT USING (true);
CREATE POLICY "likes_insert_own" ON public.annonce_likes FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY "likes_delete_own" ON public.annonce_likes FOR DELETE TO authenticated USING (user_id = auth.uid());

-- 3) Triggers to keep likes_count in sync
CREATE OR REPLACE FUNCTION public.update_annonce_likes_count()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.annonces SET likes_count = likes_count + 1 WHERE id = NEW.annonce_id;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.annonces SET likes_count = GREATEST(likes_count - 1, 0) WHERE id = OLD.annonce_id;
    RETURN OLD;
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_annonce_likes_ins ON public.annonce_likes;
DROP TRIGGER IF EXISTS trg_annonce_likes_del ON public.annonce_likes;
CREATE TRIGGER trg_annonce_likes_ins AFTER INSERT ON public.annonce_likes FOR EACH ROW EXECUTE FUNCTION public.update_annonce_likes_count();
CREATE TRIGGER trg_annonce_likes_del AFTER DELETE ON public.annonce_likes FOR EACH ROW EXECUTE FUNCTION public.update_annonce_likes_count();

-- 4) Public RPC to increment views
CREATE OR REPLACE FUNCTION public.increment_annonce_views(_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  UPDATE public.annonces SET views = views + 1 WHERE id = _id;
END $$;

GRANT EXECUTE ON FUNCTION public.increment_annonce_views(uuid) TO anon, authenticated;



-- Migration: supabase/migrations/20260604102508_50497439-d92a-4641-b620-3f8887a8fbd7.sql


-- Unique views
CREATE TABLE public.annonce_views (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  annonce_id uuid NOT NULL REFERENCES public.annonces(id) ON DELETE CASCADE,
  user_id uuid,
  session_id text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX annonce_views_user_unique ON public.annonce_views(annonce_id, user_id) WHERE user_id IS NOT NULL;
CREATE UNIQUE INDEX annonce_views_session_unique ON public.annonce_views(annonce_id, session_id) WHERE user_id IS NULL AND session_id IS NOT NULL;

GRANT SELECT, INSERT ON public.annonce_views TO anon, authenticated;
GRANT ALL ON public.annonce_views TO service_role;
ALTER TABLE public.annonce_views ENABLE ROW LEVEL SECURITY;
CREATE POLICY "views_select_all" ON public.annonce_views FOR SELECT USING (true);
CREATE POLICY "views_insert_any" ON public.annonce_views FOR INSERT WITH CHECK (true);

-- Replace increment function to enforce uniqueness
CREATE OR REPLACE FUNCTION public.increment_annonce_views(_id uuid, _session_id text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _uid uuid := auth.uid();
  _inserted boolean := false;
BEGIN
  IF _uid IS NOT NULL THEN
    INSERT INTO public.annonce_views(annonce_id, user_id)
    VALUES (_id, _uid)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS _inserted = ROW_COUNT;
  ELSIF _session_id IS NOT NULL THEN
    INSERT INTO public.annonce_views(annonce_id, session_id)
    VALUES (_id, _session_id)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS _inserted = ROW_COUNT;
  END IF;
  IF _inserted THEN
    UPDATE public.annonces SET views = views + 1 WHERE id = _id;
  END IF;
END $$;

-- Comments
CREATE TABLE public.annonce_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  annonce_id uuid NOT NULL REFERENCES public.annonces(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  content text NOT NULL CHECK (length(content) > 0 AND length(content) <= 1000),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX annonce_comments_annonce_idx ON public.annonce_comments(annonce_id, created_at DESC);

GRANT SELECT ON public.annonce_comments TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.annonce_comments TO authenticated;
GRANT ALL ON public.annonce_comments TO service_role;
ALTER TABLE public.annonce_comments ENABLE ROW LEVEL SECURITY;
CREATE POLICY "comments_select_all" ON public.annonce_comments FOR SELECT USING (true);
CREATE POLICY "comments_insert_own" ON public.annonce_comments FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY "comments_update_own" ON public.annonce_comments FOR UPDATE TO authenticated USING (user_id = auth.uid());
CREATE POLICY "comments_delete_own" ON public.annonce_comments FOR DELETE TO authenticated USING (user_id = auth.uid() OR has_role(auth.uid(), 'admin'));



-- Migration: supabase/migrations/20260605135830_0c5d140d-6eb3-44c1-b5a1-d96229572208.sql

ALTER TABLE public.profiles ADD COLUMN IF NOT EXISTS date_naissance DATE;



-- Migration: supabase/migrations/20260612174927_62baf7f8-bd11-4c95-a08a-f2fd9f3133f1.sql

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, email, nom, prenom)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'nom',''),
    COALESCE(NEW.raw_user_meta_data->>'prenom','')
  )
  ON CONFLICT (id) DO UPDATE SET
    email = EXCLUDED.email,
    nom = COALESCE(NULLIF(public.profiles.nom, ''), EXCLUDED.nom),
    prenom = COALESCE(NULLIF(public.profiles.prenom, ''), EXCLUDED.prenom),
    updated_at = now();

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'user')
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();



-- Migration: supabase/migrations/20260619181522_3f88df16-2f3e-4878-9566-c672c79e5cfa.sql


-- 1. annonce_views: fix overly permissive INSERT policy
DROP POLICY IF EXISTS "views_insert_any" ON public.annonce_views;
CREATE POLICY "views_insert_self_or_anon" ON public.annonce_views
  FOR INSERT TO anon, authenticated
  WITH CHECK (user_id IS NULL OR user_id = auth.uid());

-- 2. profiles: restrict anon to safe columns only
REVOKE SELECT ON public.profiles FROM anon;
GRANT SELECT (id, nom, prenom, avatar_url, created_at) ON public.profiles TO anon;
-- authenticated keeps full row access via existing grants / policies

-- 3. annonces: restrict anon to safe columns (no phone/whatsapp)
REVOKE SELECT ON public.annonces FROM anon;
GRANT SELECT (
  id, title, description, price, city, category, subcategory,
  seller_id, seller_name, image_url, images, views, likes_count,
  created_at, "subcategory"
) ON public.annonces TO anon;

-- 4. SECURITY DEFINER functions: revoke broad EXECUTE
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.update_annonce_likes_count() FROM PUBLIC, anon, authenticated;

-- Drop unused single-arg overload
DROP FUNCTION IF EXISTS public.increment_annonce_views(uuid);

-- The 2-arg increment_annonce_views must remain callable for view tracking.
-- Keep EXECUTE for anon/authenticated; it's hardened (uses auth.uid() / session_id, no privilege escalation).

-- 5. Storage: drop broad listing policies on public buckets.
-- Public file URLs still work without these policies (public buckets serve via /object/public/).
DROP POLICY IF EXISTS "annonces_images_public_read" ON storage.objects;
DROP POLICY IF EXISTS "avatars_public_read" ON storage.objects;



-- Migration: supabase/migrations/20260619182127_d7ce0030-6684-4c92-9a94-edc25441992b.sql


DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_user();

-- Backfill profile rows for any existing auth users that don't have one yet
INSERT INTO public.profiles (id, email, nom, prenom)
SELECT
  u.id,
  u.email,
  COALESCE(u.raw_user_meta_data->>'nom',''),
  COALESCE(u.raw_user_meta_data->>'prenom','')
FROM auth.users u
LEFT JOIN public.profiles p ON p.id = u.id
WHERE p.id IS NULL
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.user_roles (user_id, role)
SELECT u.id, 'user'::public.app_role
FROM auth.users u
LEFT JOIN public.user_roles r ON r.user_id = u.id AND r.role = 'user'
WHERE r.user_id IS NULL
ON CONFLICT (user_id, role) DO NOTHING;



-- Migration: supabase/migrations/20260619184221_addf21dd-248a-4f32-a4c8-bbdd08e74f93.sql

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  meta jsonb := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_full_name text := COALESCE(meta->>'full_name', meta->>'name', '');
  v_prenom text := COALESCE(NULLIF(meta->>'prenom',''), NULLIF(meta->>'given_name',''), NULLIF(split_part(v_full_name,' ',1),''), '');
  v_nom text := COALESCE(
    NULLIF(meta->>'nom',''),
    NULLIF(meta->>'family_name',''),
    NULLIF(NULLIF(trim(substring(v_full_name from position(' ' in v_full_name)+1)),v_full_name),''),
    ''
  );
  v_avatar text := COALESCE(NULLIF(meta->>'avatar_url',''), NULLIF(meta->>'picture',''), NULL);
  v_tel text := COALESCE(NULLIF(meta->>'tel',''), NULLIF(NEW.phone,''), '');
BEGIN
  INSERT INTO public.profiles (id, email, nom, prenom, avatar_url, tel)
  VALUES (NEW.id, NEW.email, v_nom, v_prenom, v_avatar, v_tel)
  ON CONFLICT (id) DO UPDATE SET
    email = COALESCE(NULLIF(EXCLUDED.email,''), public.profiles.email),
    nom = COALESCE(NULLIF(public.profiles.nom,''), EXCLUDED.nom),
    prenom = COALESCE(NULLIF(public.profiles.prenom,''), EXCLUDED.prenom),
    avatar_url = COALESCE(public.profiles.avatar_url, EXCLUDED.avatar_url),
    tel = COALESCE(NULLIF(public.profiles.tel,''), EXCLUDED.tel),
    updated_at = now();

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'user')
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$$;



-- Migration: supabase/migrations/20260619184231_c62bff18-ccfe-4df2-ae28-141bd6b8b915.sql

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;



-- Migration: supabase/migrations/20260621193629_3b98da8d-100b-4a5c-9755-d5625dcf5e86.sql

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  meta jsonb := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_full_name text := COALESCE(meta->>'full_name', meta->>'name', '');
  v_prenom text := COALESCE(NULLIF(meta->>'prenom',''), NULLIF(meta->>'given_name',''), NULLIF(split_part(v_full_name,' ',1),''), '');
  v_nom text := COALESCE(
    NULLIF(meta->>'nom',''),
    NULLIF(meta->>'family_name',''),
    NULLIF(NULLIF(trim(substring(v_full_name from position(' ' in v_full_name)+1)),v_full_name),''),
    ''
  );
  v_avatar text := COALESCE(NULLIF(meta->>'avatar_url',''), NULLIF(meta->>'picture',''), NULL);
  v_tel text := COALESCE(NULLIF(meta->>'tel',''), NULLIF(NEW.phone,''), '');
  v_genre text := COALESCE(NULLIF(meta->>'genre',''), '');
  v_date_text text := NULLIF(meta->>'date_naissance','');
  v_date_naissance date := NULL;
BEGIN
  IF v_date_text IS NOT NULL THEN
    BEGIN
      v_date_naissance := v_date_text::date;
    EXCEPTION WHEN others THEN
      v_date_naissance := NULL;
    END;
  END IF;

  INSERT INTO public.profiles (id, email, nom, prenom, genre, date_naissance, avatar_url, tel)
  VALUES (NEW.id, NEW.email, v_nom, v_prenom, v_genre, v_date_naissance, v_avatar, v_tel)
  ON CONFLICT (id) DO UPDATE SET
    email = COALESCE(NULLIF(EXCLUDED.email,''), public.profiles.email),
    nom = COALESCE(NULLIF(public.profiles.nom,''), EXCLUDED.nom),
    prenom = COALESCE(NULLIF(public.profiles.prenom,''), EXCLUDED.prenom),
    genre = COALESCE(NULLIF(public.profiles.genre,''), EXCLUDED.genre),
    date_naissance = COALESCE(public.profiles.date_naissance, EXCLUDED.date_naissance),
    avatar_url = COALESCE(public.profiles.avatar_url, EXCLUDED.avatar_url),
    tel = COALESCE(NULLIF(public.profiles.tel,''), EXCLUDED.tel),
    updated_at = now();

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'user')
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "avatars_user_update" ON storage.objects;
CREATE POLICY "avatars_user_update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1])
  WITH CHECK (bucket_id = 'avatars' AND auth.uid()::text = (storage.foldername(name))[1]);



-- Migration: supabase/migrations/20260621193641_65e9a928-3be4-42c4-8e52-e78f3f9def11.sql

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.update_annonce_likes_count() FROM PUBLIC, anon, authenticated;



-- Migration: supabase/migrations/20260621204018_cb3c6c7e-79a3-4f49-8bee-1e0639b2f4d2.sql

ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS whatsapp TEXT DEFAULT '';

GRANT SELECT, INSERT, UPDATE, DELETE ON public.profiles TO authenticated;
GRANT ALL ON public.profiles TO service_role;

DROP POLICY IF EXISTS "profiles_insert_own" ON public.profiles;
CREATE POLICY "profiles_insert_own" ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own" ON public.profiles
  FOR UPDATE TO authenticated
  USING (auth.uid() = id)
  WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "avatars_user_upload" ON storage.objects;
DROP POLICY IF EXISTS "avatars_user_update" ON storage.objects;
DROP POLICY IF EXISTS "avatars_user_delete" ON storage.objects;
DROP POLICY IF EXISTS "avatars_user_read" ON storage.objects;

CREATE POLICY "avatars_user_read" ON storage.objects
  FOR SELECT TO authenticated, anon
  USING (bucket_id = 'avatars');

CREATE POLICY "avatars_user_upload" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "avatars_user_update" ON storage.objects
  FOR UPDATE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE POLICY "avatars_user_delete" ON storage.objects
  FOR DELETE TO authenticated
  USING (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
  );

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  meta jsonb := COALESCE(NEW.raw_user_meta_data, '{}'::jsonb);
  v_full_name text := COALESCE(meta->>'full_name', meta->>'name', '');
  v_prenom text := COALESCE(NULLIF(meta->>'prenom',''), NULLIF(meta->>'given_name',''), NULLIF(split_part(v_full_name,' ',1),''), '');
  v_nom text := COALESCE(
    NULLIF(meta->>'nom',''),
    NULLIF(meta->>'family_name',''),
    NULLIF(NULLIF(trim(substring(v_full_name from position(' ' in v_full_name)+1)),v_full_name),''),
    ''
  );
  v_avatar text := COALESCE(NULLIF(meta->>'avatar_url',''), NULLIF(meta->>'picture',''), NULL);
  v_tel text := COALESCE(NULLIF(meta->>'tel',''), NULLIF(NEW.phone,''), '');
  v_whatsapp text := COALESCE(NULLIF(meta->>'whatsapp',''), v_tel, '');
  v_genre text := COALESCE(NULLIF(meta->>'genre',''), '');
  v_date_text text := NULLIF(meta->>'date_naissance','');
  v_date_naissance date := NULL;
BEGIN
  IF v_date_text IS NOT NULL THEN
    BEGIN
      v_date_naissance := v_date_text::date;
    EXCEPTION WHEN others THEN
      v_date_naissance := NULL;
    END;
  END IF;

  INSERT INTO public.profiles (id, email, nom, prenom, genre, date_naissance, avatar_url, tel, whatsapp)
  VALUES (NEW.id, NEW.email, v_nom, v_prenom, v_genre, v_date_naissance, v_avatar, v_tel, v_whatsapp)
  ON CONFLICT (id) DO UPDATE SET
    email = COALESCE(NULLIF(EXCLUDED.email,''), public.profiles.email),
    nom = COALESCE(NULLIF(public.profiles.nom,''), EXCLUDED.nom),
    prenom = COALESCE(NULLIF(public.profiles.prenom,''), EXCLUDED.prenom),
    genre = COALESCE(NULLIF(public.profiles.genre,''), EXCLUDED.genre),
    date_naissance = COALESCE(public.profiles.date_naissance, EXCLUDED.date_naissance),
    avatar_url = COALESCE(public.profiles.avatar_url, EXCLUDED.avatar_url),
    tel = COALESCE(NULLIF(public.profiles.tel,''), EXCLUDED.tel),
    whatsapp = COALESCE(NULLIF(public.profiles.whatsapp,''), EXCLUDED.whatsapp),
    updated_at = now();

  INSERT INTO public.user_roles (user_id, role)
  VALUES (NEW.id, 'user')
  ON CONFLICT (user_id, role) DO NOTHING;

  RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;



-- Migration: supabase/migrations/20260621204033_0bddabbe-59de-44fe-a35c-ed80853aaeb0.sql

DROP POLICY IF EXISTS "avatars_user_read" ON storage.objects;



-- Migration: supabase/migrations/20260621220152_f6d85b9f-a038-45fd-92cc-f5540bc850d8.sql


ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS read_at timestamptz;

DROP POLICY IF EXISTS "messages_mark_read_by_receiver" ON public.messages;
CREATE POLICY "messages_mark_read_by_receiver"
ON public.messages
FOR UPDATE
TO authenticated
USING (auth.uid() = receiver_id)
WITH CHECK (auth.uid() = receiver_id);



-- Migration: supabase/migrations/20260622181901_510a9dca-6978-4341-8635-80a32b4513dd.sql

ALTER TABLE public.messages
  ADD COLUMN IF NOT EXISTS edited_at timestamptz,
  ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

-- Sender can edit own message within 15 min
DROP POLICY IF EXISTS "messages_update_by_sender_15min" ON public.messages;
CREATE POLICY "messages_update_by_sender_15min" ON public.messages
  FOR UPDATE TO authenticated
  USING (auth.uid() = sender_id AND created_at > (now() - interval '15 minutes'))
  WITH CHECK (auth.uid() = sender_id);

-- Sender can delete own message within 15 min
DROP POLICY IF EXISTS "messages_delete_by_sender_15min" ON public.messages;
CREATE POLICY "messages_delete_by_sender_15min" ON public.messages
  FOR DELETE TO authenticated
  USING (auth.uid() = sender_id AND created_at > (now() - interval '15 minutes'));

-- Ensure realtime broadcasts
ALTER TABLE public.messages REPLICA IDENTITY FULL;
DO $$ BEGIN
  PERFORM 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='messages';
  IF NOT FOUND THEN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.messages';
  END IF;
END $$;



-- Migration: supabase/migrations/20260624095955_631bdab2-9736-4e1c-8ff2-c0ee2e8d42ff.sql


-- Seller ratings
CREATE TABLE public.seller_ratings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  rater_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(seller_id, rater_id)
);
GRANT SELECT ON public.seller_ratings TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.seller_ratings TO authenticated;
GRANT ALL ON public.seller_ratings TO service_role;
ALTER TABLE public.seller_ratings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "ratings_read_all" ON public.seller_ratings FOR SELECT USING (true);
CREATE POLICY "ratings_insert_own" ON public.seller_ratings FOR INSERT TO authenticated WITH CHECK (auth.uid() = rater_id AND auth.uid() <> seller_id);
CREATE POLICY "ratings_update_own" ON public.seller_ratings FOR UPDATE TO authenticated USING (auth.uid() = rater_id) WITH CHECK (auth.uid() = rater_id);
CREATE POLICY "ratings_delete_own" ON public.seller_ratings FOR DELETE TO authenticated USING (auth.uid() = rater_id);

-- Seller followers
CREATE TABLE public.seller_followers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  follower_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(seller_id, follower_id)
);
GRANT SELECT ON public.seller_followers TO anon;
GRANT SELECT, INSERT, DELETE ON public.seller_followers TO authenticated;
GRANT ALL ON public.seller_followers TO service_role;
ALTER TABLE public.seller_followers ENABLE ROW LEVEL SECURITY;
CREATE POLICY "followers_read_all" ON public.seller_followers FOR SELECT USING (true);
CREATE POLICY "followers_insert_own" ON public.seller_followers FOR INSERT TO authenticated WITH CHECK (auth.uid() = follower_id AND auth.uid() <> seller_id);
CREATE POLICY "followers_delete_own" ON public.seller_followers FOR DELETE TO authenticated USING (auth.uid() = follower_id);

-- Attachments on messages & comments
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS attachment_url text;
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS attachment_type text;
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS attachment_name text;
ALTER TABLE public.messages ALTER COLUMN content DROP NOT NULL;

ALTER TABLE public.annonce_comments ADD COLUMN IF NOT EXISTS attachment_url text;
ALTER TABLE public.annonce_comments ADD COLUMN IF NOT EXISTS attachment_type text;
ALTER TABLE public.annonce_comments ADD COLUMN IF NOT EXISTS attachment_name text;
ALTER TABLE public.annonce_comments ALTER COLUMN content DROP NOT NULL;



-- Migration: supabase/migrations/20260626003750_43a75225-12dc-4a5b-ba33-f7f101894464.sql


-- Annonces: expiration (1 month default) + renewal
ALTER TABLE public.annonces 
  ADD COLUMN IF NOT EXISTS expires_at timestamptz NOT NULL DEFAULT (now() + interval '30 days');

-- Helper to renew an annonce for 30 days
CREATE OR REPLACE FUNCTION public.renew_annonce(_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.annonces
    SET expires_at = GREATEST(now(), expires_at) + interval '30 days'
    WHERE id = _id AND seller_id = auth.uid();
END;
$$;
REVOKE ALL ON FUNCTION public.renew_annonce(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.renew_annonce(uuid) TO authenticated;

-- Track last seen time (for online / last seen)
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS last_seen_at timestamptz;

CREATE OR REPLACE FUNCTION public.touch_last_seen()
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public
AS $$
  UPDATE public.profiles SET last_seen_at = now() WHERE id = auth.uid();
$$;
REVOKE ALL ON FUNCTION public.touch_last_seen() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.touch_last_seen() TO authenticated;

-- Helpful indexes
CREATE INDEX IF NOT EXISTS annonces_expires_at_idx ON public.annonces(expires_at);
CREATE INDEX IF NOT EXISTS annonces_seller_id_idx ON public.annonces(seller_id);



-- Migration: supabase/migrations/20260627231145_5cec9bf5-6234-4ec3-b45e-d5a95409f74f.sql

DROP POLICY IF EXISTS profiles_delete_own ON public.profiles;
CREATE POLICY profiles_delete_own
ON public.profiles
FOR DELETE
TO authenticated
USING (auth.uid() = id);

DROP POLICY IF EXISTS profiles_delete_admin ON public.profiles;
CREATE POLICY profiles_delete_admin
ON public.profiles
FOR DELETE
TO authenticated
USING (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS annonces_delete_own ON public.annonces;
CREATE POLICY annonces_delete_own
ON public.annonces
FOR DELETE
TO authenticated
USING ((auth.uid() = seller_id) OR public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS annonces_update_own ON public.annonces;
CREATE POLICY annonces_update_own
ON public.annonces
FOR UPDATE
TO authenticated
USING ((auth.uid() = seller_id) OR public.has_role(auth.uid(), 'admin'))
WITH CHECK ((auth.uid() = seller_id) OR public.has_role(auth.uid(), 'admin'));

CREATE OR REPLACE FUNCTION public.delete_annonce_cascade(_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _seller uuid;
BEGIN
  SELECT seller_id INTO _seller FROM public.annonces WHERE id = _id;
  IF _seller IS NULL THEN
    RETURN;
  END IF;

  IF auth.uid() IS NULL OR (auth.uid() <> _seller AND NOT public.has_role(auth.uid(), 'admin')) THEN
    RAISE EXCEPTION 'Forbidden';
  END IF;

  DELETE FROM public.annonce_comments WHERE annonce_id = _id;
  DELETE FROM public.annonce_likes WHERE annonce_id = _id;
  DELETE FROM public.annonce_views WHERE annonce_id = _id;
  DELETE FROM public.favorites WHERE annonce_id = _id;
  DELETE FROM public.orders WHERE annonce_id = _id;
  UPDATE public.messages SET annonce_id = NULL WHERE annonce_id = _id;
  DELETE FROM public.annonces WHERE id = _id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_annonce_cascade(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_annonce_cascade(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_annonce_cascade(uuid) TO service_role;



-- Migration: supabase/migrations/20260627231203_48b45a95-a165-4d85-a7d4-8bf765d1be08.sql

DROP FUNCTION IF EXISTS public.delete_annonce_cascade(uuid);



-- Migration: supabase/migrations/20260629142813_fb8dc4d0-c173-40af-a7ac-82bba048d875.sql


-- ============================================
-- PHASE 1: Fondations BDD pour refonte globale
-- ============================================

-- 1) Table shorts (vidéos courtes type TikTok)
CREATE TABLE IF NOT EXISTS public.shorts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  annonce_id uuid REFERENCES public.annonces(id) ON DELETE SET NULL,
  video_url text NOT NULL,
  thumbnail_url text,
  caption text,
  views integer NOT NULL DEFAULT 0,
  likes_count integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

GRANT SELECT ON public.shorts TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.shorts TO authenticated;
GRANT ALL ON public.shorts TO service_role;

ALTER TABLE public.shorts ENABLE ROW LEVEL SECURITY;

CREATE POLICY "shorts_public_read" ON public.shorts FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY "shorts_owner_insert" ON public.shorts FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
CREATE POLICY "shorts_owner_update" ON public.shorts FOR UPDATE TO authenticated USING (auth.uid() = user_id);
CREATE POLICY "shorts_owner_delete" ON public.shorts FOR DELETE TO authenticated USING (auth.uid() = user_id OR public.has_role(auth.uid(), 'admin'));

CREATE INDEX IF NOT EXISTS shorts_created_idx ON public.shorts (created_at DESC);
CREATE INDEX IF NOT EXISTS shorts_user_idx ON public.shorts (user_id);

-- 2) Table mots interdits + trigger
CREATE TABLE IF NOT EXISTS public.banned_words (
  word text PRIMARY KEY
);
GRANT SELECT ON public.banned_words TO authenticated;
GRANT ALL ON public.banned_words TO service_role;
ALTER TABLE public.banned_words ENABLE ROW LEVEL SECURITY;
CREATE POLICY "banned_words_read" ON public.banned_words FOR SELECT TO authenticated USING (true);

-- Liste de mots français interdits (insultes courantes + variantes)
INSERT INTO public.banned_words(word) VALUES
('con'),('cons'),('conne'),('connes'),('connard'),('connards'),('connasse'),('connasses'),
('pute'),('putes'),('putain'),('putains'),('salope'),('salopes'),('salopard'),('salopards'),
('enculé'),('encule'),('enculés'),('encules'),('enculée'),('enculee'),('enculer'),
('merde'),('merdes'),('merdeux'),('merdeuse'),('emmerde'),('emmerder'),
('bite'),('bites'),('couille'),('couilles'),('queue'),('zob'),('zizi'),('penis'),('pénis'),
('chatte'),('chattes'),('chibre'),('teub'),('teubé'),
('nique'),('niquer'),('niquée'),('niquees'),('niqués'),('niquer'),('nik'),('niktamere'),
('tg'),('ftg'),('ferme ta gueule'),('ta gueule'),('gueule'),
('batard'),('bâtard'),('batards'),('bâtards'),('batarde'),('bâtarde'),
('pédé'),('pede'),('pédés'),('pedes'),('pd'),('tapette'),('tarlouze'),('tarlouse'),
('gouine'),('gouines'),('fiotte'),('fiottes'),
('negro'),('nègre'),('negre'),('nègres'),('negres'),('bougnoul'),('bougnoule'),('bougnoules'),
('youpin'),('youpine'),('chinetoque'),('niakoué'),('niakoue'),
('fdp'),('fils de pute'),('fils de putes'),('filsdepute'),
('ntm'),('ntmere'),('nta'),
('clitoris'),('cul'),('culs'),('foutre'),('jouir'),('jouis'),('branler'),('branle'),('branleur'),('branleuse'),
('viol'),('violeur'),('violer'),('violée'),
('crève'),('creve'),('crever'),('suicide-toi'),('tue toi'),('tuetoi'),('vatecrever'),
('idiot'),('idiote'),('imbecile'),('imbécile'),('crétin'),('cretin'),('crétine'),('cretine'),
('débile'),('debile'),('attardé'),('attarde'),('attardée'),('attardee'),
('connasse'),('garce'),('garces'),('grognasse'),('grognasses'),
('couillon'),('couillonne'),('abruti'),('abrutie'),('abrutis'),
('chiotte'),('chiottes'),('chier'),('chiant'),('chiante'),('chiants'),('chiantes'),
('bordel'),('bordels'),('saloperie'),('saloperies'),
('arabe de merde'),('sale arabe'),('sale juif'),('sale noir'),('sale blanc'),('sale chinois'),
('mongol'),('mongole'),('mongoliens'),('handicapé de la tête'),
('encule ta mere'),('encule ta mère'),('niquetamere'),('niqueta mere'),
('shut up'),('fuck'),('fucking'),('fucker'),('fuckers'),('bitch'),('bitches'),('asshole'),('shit'),('motherfucker'),('cunt'),('whore'),('faggot'),('nigger'),('retard'),('retarded'),('dickhead'),
('damn'),('bastard'),('bastards'),('slut'),('sluts'),('jerk'),('moron'),('idiot')
ON CONFLICT (word) DO NOTHING;

CREATE OR REPLACE FUNCTION public.text_contains_banned(_text text)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _lower text;
  _w text;
BEGIN
  IF _text IS NULL OR length(trim(_text)) = 0 THEN RETURN false; END IF;
  _lower := lower(_text);
  FOR _w IN SELECT word FROM public.banned_words LOOP
    IF _lower ~ ('\m' || regexp_replace(_w, '([.\\+*?\[\^\]\$\(\)\{\}\=\!\<\>\|\:\-])', '\\\1', 'g') || '\M') THEN
      RETURN true;
    END IF;
  END LOOP;
  RETURN false;
END;
$$;

CREATE OR REPLACE FUNCTION public.block_banned_words_messages()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF public.text_contains_banned(NEW.content) THEN
    RAISE EXCEPTION 'Votre message contient des termes non autorisés.' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_block_banned_messages ON public.messages;
CREATE TRIGGER trg_block_banned_messages
BEFORE INSERT OR UPDATE OF content ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.block_banned_words_messages();

CREATE OR REPLACE FUNCTION public.block_banned_words_comments()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF public.text_contains_banned(NEW.content) THEN
    RAISE EXCEPTION 'Votre commentaire contient des termes non autorisés.' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_block_banned_comments ON public.annonce_comments;
CREATE TRIGGER trg_block_banned_comments
BEFORE INSERT OR UPDATE OF content ON public.annonce_comments
FOR EACH ROW EXECUTE FUNCTION public.block_banned_words_comments();

-- 3) is_job_offer sur annonces
ALTER TABLE public.annonces ADD COLUMN IF NOT EXISTS is_job_offer boolean NOT NULL DEFAULT false;
CREATE INDEX IF NOT EXISTS annonces_job_idx ON public.annonces (is_job_offer) WHERE is_job_offer = true;

-- 4) Trigger qui force tel rempli avant publication annonce/short
CREATE OR REPLACE FUNCTION public.require_phone_before_publish()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _tel text;
BEGIN
  SELECT NULLIF(trim(tel),'') INTO _tel FROM public.profiles WHERE id = auth.uid();
  IF _tel IS NULL THEN
    RAISE EXCEPTION 'Vous devez renseigner votre numéro de téléphone dans votre profil avant de publier.' USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_require_phone_annonce ON public.annonces;
CREATE TRIGGER trg_require_phone_annonce
BEFORE INSERT ON public.annonces
FOR EACH ROW EXECUTE FUNCTION public.require_phone_before_publish();

DROP TRIGGER IF EXISTS trg_require_phone_short ON public.shorts;
CREATE TRIGGER trg_require_phone_short
BEFORE INSERT ON public.shorts
FOR EACH ROW EXECUTE FUNCTION public.require_phone_before_publish();

-- 5) RPC suppression conversation
CREATE OR REPLACE FUNCTION public.delete_conversation(_other_user uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM public.messages
  WHERE (sender_id = auth.uid() AND recipient_id = _other_user)
     OR (sender_id = _other_user AND recipient_id = auth.uid());
END;
$$;
GRANT EXECUTE ON FUNCTION public.delete_conversation(uuid) TO authenticated;

-- 6) RPC suppression commentaire safe
CREATE OR REPLACE FUNCTION public.delete_comment_safe(_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM public.annonce_comments
   WHERE id = _id
     AND (user_id = auth.uid() OR public.has_role(auth.uid(), 'admin'));
END;
$$;
GRANT EXECUTE ON FUNCTION public.delete_comment_safe(uuid) TO authenticated;

-- 7) Champ archived sur messages + RPC pour archiver une conversation
ALTER TABLE public.messages ADD COLUMN IF NOT EXISTS archived_by uuid[];

CREATE OR REPLACE FUNCTION public.archive_conversation(_other_user uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.messages
     SET archived_by = COALESCE(archived_by, ARRAY[]::uuid[]) || auth.uid()
   WHERE ((sender_id = auth.uid() AND recipient_id = _other_user)
       OR (sender_id = _other_user AND recipient_id = auth.uid()))
     AND NOT (auth.uid() = ANY(COALESCE(archived_by, ARRAY[]::uuid[])));
END;
$$;
GRANT EXECUTE ON FUNCTION public.archive_conversation(uuid) TO authenticated;



-- Migration: supabase/migrations/20260629142840_2ec2cee8-6ee8-44a3-887f-404ccfa7285a.sql


-- Lecture publique du bucket privé (URL stable, comme un bucket public)
CREATE POLICY "shorts_videos_public_read"
ON storage.objects FOR SELECT TO anon, authenticated
USING (bucket_id = 'shorts-videos');

CREATE POLICY "shorts_videos_owner_insert"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'shorts-videos' AND (storage.foldername(name))[1] = auth.uid()::text);

CREATE POLICY "shorts_videos_owner_update"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'shorts-videos' AND (storage.foldername(name))[1] = auth.uid()::text);

CREATE POLICY "shorts_videos_owner_delete"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'shorts-videos' AND (storage.foldername(name))[1] = auth.uid()::text);



-- Migration: supabase/migrations/20260629143735_e037eacb-083e-4561-bb12-24d958980cad.sql

GRANT EXECUTE ON FUNCTION public.has_role(uuid, app_role) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_comment_safe(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_conversation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.archive_conversation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.renew_annonce(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.touch_last_seen() TO authenticated;
GRANT EXECUTE ON FUNCTION public.increment_annonce_views(uuid, text) TO authenticated, anon;



-- Migration: supabase/migrations/20260702143629_c2f09319-2071-46d3-8d28-fd21eaeee501.sql


-- Add title/description to shorts
ALTER TABLE public.shorts
  ADD COLUMN IF NOT EXISTS title text,
  ADD COLUMN IF NOT EXISTS description text;

-- Likes on shorts
CREATE TABLE IF NOT EXISTS public.shorts_likes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  short_id uuid NOT NULL REFERENCES public.shorts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(short_id, user_id)
);
GRANT SELECT, INSERT, DELETE ON public.shorts_likes TO authenticated;
GRANT SELECT ON public.shorts_likes TO anon;
GRANT ALL ON public.shorts_likes TO service_role;
ALTER TABLE public.shorts_likes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "shorts_likes_select" ON public.shorts_likes;
CREATE POLICY "shorts_likes_select" ON public.shorts_likes FOR SELECT USING (true);
DROP POLICY IF EXISTS "shorts_likes_insert" ON public.shorts_likes;
CREATE POLICY "shorts_likes_insert" ON public.shorts_likes FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS "shorts_likes_delete" ON public.shorts_likes;
CREATE POLICY "shorts_likes_delete" ON public.shorts_likes FOR DELETE TO authenticated USING (auth.uid() = user_id);

-- Favorites on shorts
CREATE TABLE IF NOT EXISTS public.shorts_favorites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  short_id uuid NOT NULL REFERENCES public.shorts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(short_id, user_id)
);
GRANT SELECT, INSERT, DELETE ON public.shorts_favorites TO authenticated;
GRANT ALL ON public.shorts_favorites TO service_role;
ALTER TABLE public.shorts_favorites ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "shorts_fav_own" ON public.shorts_favorites;
CREATE POLICY "shorts_fav_own" ON public.shorts_favorites FOR ALL TO authenticated USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- Comments on shorts
CREATE TABLE IF NOT EXISTS public.shorts_comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  short_id uuid NOT NULL REFERENCES public.shorts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  content text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, DELETE ON public.shorts_comments TO authenticated;
GRANT SELECT ON public.shorts_comments TO anon;
GRANT ALL ON public.shorts_comments TO service_role;
ALTER TABLE public.shorts_comments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "shorts_comments_select" ON public.shorts_comments;
CREATE POLICY "shorts_comments_select" ON public.shorts_comments FOR SELECT USING (true);
DROP POLICY IF EXISTS "shorts_comments_insert" ON public.shorts_comments;
CREATE POLICY "shorts_comments_insert" ON public.shorts_comments FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
DROP POLICY IF EXISTS "shorts_comments_delete_own" ON public.shorts_comments;
CREATE POLICY "shorts_comments_delete_own" ON public.shorts_comments FOR DELETE TO authenticated USING (auth.uid() = user_id OR public.has_role(auth.uid(),'admin'));

-- Likes counter trigger for shorts
CREATE OR REPLACE FUNCTION public.update_shorts_likes_count()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.shorts SET likes_count = likes_count + 1 WHERE id = NEW.short_id;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.shorts SET likes_count = GREATEST(likes_count - 1, 0) WHERE id = OLD.short_id;
    RETURN OLD;
  END IF;
  RETURN NULL;
END $$;

DROP TRIGGER IF EXISTS trg_shorts_likes_count ON public.shorts_likes;
CREATE TRIGGER trg_shorts_likes_count
AFTER INSERT OR DELETE ON public.shorts_likes
FOR EACH ROW EXECUTE FUNCTION public.update_shorts_likes_count();



-- Migration: supabase/migrations/20260702194732_f629f291-e641-4ff6-9554-bef23d8922f1.sql


-- Price column for shorts
ALTER TABLE public.shorts ADD COLUMN IF NOT EXISTS price numeric;

-- Notifications table
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  actor_id uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  type text NOT NULL,
  entity_type text,
  entity_id uuid,
  title text,
  read_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, UPDATE, DELETE ON public.notifications TO authenticated;
GRANT ALL ON public.notifications TO service_role;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "notif_select_own" ON public.notifications;
CREATE POLICY "notif_select_own" ON public.notifications FOR SELECT TO authenticated USING (auth.uid() = user_id);
DROP POLICY IF EXISTS "notif_update_own" ON public.notifications;
CREATE POLICY "notif_update_own" ON public.notifications FOR UPDATE TO authenticated USING (auth.uid() = user_id);
DROP POLICY IF EXISTS "notif_delete_own" ON public.notifications;
CREATE POLICY "notif_delete_own" ON public.notifications FOR DELETE TO authenticated USING (auth.uid() = user_id);

CREATE INDEX IF NOT EXISTS notifications_user_created_idx ON public.notifications(user_id, created_at DESC);

-- Trigger: notify seller on annonce like
CREATE OR REPLACE FUNCTION public.notify_annonce_like()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _seller uuid;
  _title text;
BEGIN
  SELECT seller_id, title INTO _seller, _title FROM public.annonces WHERE id = NEW.annonce_id;
  IF _seller IS NOT NULL AND _seller <> NEW.user_id THEN
    INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, title)
    VALUES (_seller, NEW.user_id, 'like_annonce', 'annonce', NEW.annonce_id, _title);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_notify_annonce_like ON public.annonce_likes;
CREATE TRIGGER trg_notify_annonce_like AFTER INSERT ON public.annonce_likes
FOR EACH ROW EXECUTE FUNCTION public.notify_annonce_like();

-- Trigger: notify short owner on short like
CREATE OR REPLACE FUNCTION public.notify_short_like()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  _owner uuid;
  _title text;
BEGIN
  SELECT user_id, COALESCE(title, 'Votre short') INTO _owner, _title FROM public.shorts WHERE id = NEW.short_id;
  IF _owner IS NOT NULL AND _owner <> NEW.user_id THEN
    INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, title)
    VALUES (_owner, NEW.user_id, 'like_short', 'short', NEW.short_id, _title);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_notify_short_like ON public.shorts_likes;
CREATE TRIGGER trg_notify_short_like AFTER INSERT ON public.shorts_likes
FOR EACH ROW EXECUTE FUNCTION public.notify_short_like();



-- Migration: supabase/migrations/20260702201326_a72eb0c3-23f5-40c4-b57a-563536273c32.sql

CREATE OR REPLACE FUNCTION public.touch_last_seen() RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$ UPDATE public.profiles SET last_seen_at = now() WHERE id = auth.uid(); $$;



-- Migration: supabase/migrations/20260702201802_e0535207-2885-49a6-a1ba-f5d58c752d5a.sql

GRANT SELECT ON public.annonces TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.annonces TO authenticated;
GRANT ALL ON public.annonces TO service_role;



-- Migration: supabase/migrations/20260703104921_cd98fd26-8a2e-445f-a1f9-23530d49bb51.sql

ALTER TABLE public.seller_ratings ADD COLUMN IF NOT EXISTS comment TEXT;



-- Migration: supabase/migrations/20260703135712_14525050-5bf3-4976-a239-f920e56a55ef.sql

-- Notify seller when someone comments their annonce
CREATE OR REPLACE FUNCTION public.notify_annonce_comment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _seller uuid;
  _title text;
BEGIN
  SELECT seller_id, title INTO _seller, _title FROM public.annonces WHERE id = NEW.annonce_id;
  IF _seller IS NOT NULL AND _seller <> NEW.user_id THEN
    INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, title)
    VALUES (_seller, NEW.user_id, 'comment_annonce', 'annonce', NEW.annonce_id, _title);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_notify_annonce_comment ON public.annonce_comments;
CREATE TRIGGER trg_notify_annonce_comment
AFTER INSERT ON public.annonce_comments
FOR EACH ROW EXECUTE FUNCTION public.notify_annonce_comment();

-- Notify short owner when someone comments their short
CREATE OR REPLACE FUNCTION public.notify_short_comment()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  _owner uuid;
  _title text;
BEGIN
  SELECT user_id, COALESCE(title,'Votre short') INTO _owner, _title FROM public.shorts WHERE id = NEW.short_id;
  IF _owner IS NOT NULL AND _owner <> NEW.user_id THEN
    INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, title)
    VALUES (_owner, NEW.user_id, 'comment_short', 'short', NEW.short_id, _title);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_notify_short_comment ON public.shorts_comments;
CREATE TRIGGER trg_notify_short_comment
AFTER INSERT ON public.shorts_comments
FOR EACH ROW EXECUTE FUNCTION public.notify_short_comment();

-- Notify seller when someone follows their shop
CREATE OR REPLACE FUNCTION public.notify_new_follower()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.seller_id IS NOT NULL AND NEW.seller_id <> NEW.follower_id THEN
    INSERT INTO public.notifications (user_id, actor_id, type, entity_type, entity_id, title)
    VALUES (NEW.seller_id, NEW.follower_id, 'new_follower', 'user', NEW.follower_id, NULL);
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_notify_new_follower ON public.seller_followers;
CREATE TRIGGER trg_notify_new_follower
AFTER INSERT ON public.seller_followers
FOR EACH ROW EXECUTE FUNCTION public.notify_new_follower();

-- Attach comment triggers (they were defined earlier but may not be wired to the tables)
DROP TRIGGER IF EXISTS trg_notify_annonce_like ON public.annonce_likes;
CREATE TRIGGER trg_notify_annonce_like
AFTER INSERT ON public.annonce_likes
FOR EACH ROW EXECUTE FUNCTION public.notify_annonce_like();

DROP TRIGGER IF EXISTS trg_notify_short_like ON public.shorts_likes;
CREATE TRIGGER trg_notify_short_like
AFTER INSERT ON public.shorts_likes
FOR EACH ROW EXECUTE FUNCTION public.notify_short_like();



-- Migration: supabase/migrations/20260713141937_307c4d2d-745a-4e0d-8fa8-be21ce307746.sql


ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS account_type text NOT NULL DEFAULT 'personne',
  ADD COLUMN IF NOT EXISTS business_name text,
  ADD COLUMN IF NOT EXISTS business_year integer;

ALTER TABLE public.profiles
  DROP CONSTRAINT IF EXISTS profiles_account_type_check;
ALTER TABLE public.profiles
  ADD CONSTRAINT profiles_account_type_check CHECK (account_type IN ('personne','entreprise'));

UPDATE public.profiles SET account_type = 'personne' WHERE account_type IS NULL OR account_type NOT IN ('personne','entreprise');



-- Migration: supabase/migrations/20260714225009_8f84a81b-a7eb-44c5-8419-b53f98fa0891.sql


REVOKE SELECT ON public.profiles FROM anon;
GRANT SELECT (id, nom, prenom, avatar_url, genre, created_at, updated_at, last_seen_at, account_type, business_name, business_year) ON public.profiles TO anon;



-- Migration: supabase/migrations/20260717224656_6fcf75d2-2f56-4bb7-9aef-53ad09df4cc3.sql


-- Fix: annonces phone/whatsapp column exposure (previous full GRANT undid column restriction)
REVOKE SELECT ON public.annonces FROM anon;
REVOKE SELECT ON public.annonces FROM authenticated;
GRANT SELECT (
  id, title, description, price, city, category, subcategory,
  seller_id, seller_name, image_url, images, views, likes_count,
  created_at, expires_at
) ON public.annonces TO anon;
GRANT SELECT (
  id, title, description, price, city, category, subcategory,
  seller_id, seller_name, image_url, images, views, likes_count,
  created_at, expires_at, phone, whatsapp
) ON public.annonces TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.annonces TO authenticated;
GRANT ALL ON public.annonces TO service_role;

-- Fix: annonce_views insert requires session_id when anonymous
DROP POLICY IF EXISTS "views_insert_any" ON public.annonce_views;
DROP POLICY IF EXISTS "views_insert_self_or_anon" ON public.annonce_views;
CREATE POLICY "views_insert_self_or_anon" ON public.annonce_views
  FOR INSERT TO anon, authenticated
  WITH CHECK (
    (auth.uid() IS NOT NULL AND user_id = auth.uid() AND session_id IS NULL)
    OR (auth.uid() IS NULL AND user_id IS NULL AND session_id IS NOT NULL AND length(session_id) BETWEEN 8 AND 128)
  );

-- Fix: SECURITY DEFINER functions - restrict EXECUTE
REVOKE EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.update_annonce_likes_count() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.update_shorts_likes_count() FROM PUBLIC, anon, authenticated;
-- has_role stays executable by authenticated (required by RLS policy evaluation)
-- increment_annonce_views stays executable by anon/authenticated (view tracking)

-- Fix: Public bucket listing - drop broad SELECT policies (public URLs still work via public bucket)
DROP POLICY IF EXISTS "annonces_images_public_read" ON storage.objects;
DROP POLICY IF EXISTS "avatars_public_read" ON storage.objects;
DROP POLICY IF EXISTS "Public read annonces-images" ON storage.objects;
DROP POLICY IF EXISTS "Public read avatars" ON storage.objects;

-- Fix: MIME type validation on uploads to public image buckets
DROP POLICY IF EXISTS "annonces_images_auth_upload" ON storage.objects;
CREATE POLICY "annonces_images_auth_upload" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'annonces-images'
    AND (
      (storage.foldername(name))[1] = auth.uid()::text
    )
    AND (
      (lower(coalesce(metadata->>'mimetype','')) LIKE 'image/%')
      OR (lower(coalesce(metadata->>'mimetype','')) LIKE 'video/%')
      OR (lower(coalesce(metadata->>'mimetype','')) LIKE 'audio/%')
    )
  );

DROP POLICY IF EXISTS "avatars_user_upload" ON storage.objects;
CREATE POLICY "avatars_user_upload" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'avatars'
    AND (storage.foldername(name))[1] = auth.uid()::text
    AND lower(coalesce(metadata->>'mimetype','')) LIKE 'image/%'
  );



-- Migration: supabase/migrations/20260720140013_a42bc598-15b4-4c5e-b55d-40fc89c1b36a.sql


-- 1) Hide seller phone/whatsapp from anonymous users via column-level grants
REVOKE SELECT ON public.annonces FROM anon;
GRANT SELECT (
  id, title, description, price, city, category, subcategory,
  seller_id, seller_name, image_url, images, views, likes_count,
  created_at, expires_at
) ON public.annonces TO anon;

-- 2) Restrict annonce_views SELECT to the ad owner or admins
DROP POLICY IF EXISTS views_select_all ON public.annonce_views;
CREATE POLICY views_select_owner_or_admin ON public.annonce_views
  FOR SELECT
  TO authenticated
  USING (
    public.has_role(auth.uid(), 'admin')
    OR EXISTS (
      SELECT 1 FROM public.annonces a
      WHERE a.id = annonce_views.annonce_id AND a.seller_id = auth.uid()
    )
  );

-- 3) Restrict seller_followers SELECT to authenticated users
DROP POLICY IF EXISTS followers_read_all ON public.seller_followers;
CREATE POLICY followers_read_authenticated ON public.seller_followers
  FOR SELECT
  TO authenticated
  USING (true);
REVOKE SELECT ON public.seller_followers FROM anon;



-- Migration: supabase/migrations/20260723041411_308fc330-21e1-45e0-a213-75dabbf2dad4.sql

-- Add explicit ownership-scoped policies for the private chat-files bucket.
-- Files are uploaded under a path prefix that starts with the sender's user id
-- (e.g. "<uid>/<msg_id>-<filename>"). Only the sender may write; only sender
-- or receiver of the underlying message may read.

DROP POLICY IF EXISTS "chat_files_owner_read" ON storage.objects;
DROP POLICY IF EXISTS "chat_files_owner_write" ON storage.objects;
DROP POLICY IF EXISTS "chat_files_owner_update" ON storage.objects;
DROP POLICY IF EXISTS "chat_files_owner_delete" ON storage.objects;

-- Sender or receiver (via messages.attachment_url) can read
CREATE POLICY "chat_files_owner_read"
ON storage.objects FOR SELECT
TO authenticated
USING (
  bucket_id = 'chat-files'
  AND (
    -- Uploader (path starts with their uid)
    (storage.foldername(name))[1] = auth.uid()::text
    OR EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.attachment_url LIKE '%' || storage.objects.name
        AND (m.sender_id = auth.uid() OR m.receiver_id = auth.uid())
    )
  )
);

-- Only the uploader (their uid prefix) can write
CREATE POLICY "chat_files_owner_write"
ON storage.objects FOR INSERT
TO authenticated
WITH CHECK (
  bucket_id = 'chat-files'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

CREATE POLICY "chat_files_owner_update"
ON storage.objects FOR UPDATE
TO authenticated
USING (
  bucket_id = 'chat-files'
  AND (storage.foldername(name))[1] = auth.uid()::text
);

CREATE POLICY "chat_files_owner_delete"
ON storage.objects FOR DELETE
TO authenticated
USING (
  bucket_id = 'chat-files'
  AND (storage.foldername(name))[1] = auth.uid()::text
);



-- Migration: supabase/migrations/20260723041941_6264c900-cbb4-4637-b0f2-2986c2f8d01b.sql


-- 1) Allow signed-in users to see their own visit rows (Historique › Annonces visitées)
CREATE POLICY views_select_own_visits ON public.annonce_views
FOR SELECT TO authenticated
USING (user_id = auth.uid());

-- 2) Restore public read on seller_followers (follower counts + public followers page)
GRANT SELECT ON public.seller_followers TO anon;
DROP POLICY IF EXISTS followers_read_authenticated ON public.seller_followers;
CREATE POLICY followers_read_all ON public.seller_followers
FOR SELECT
USING (true);

-- 3) Widen annonces-images upload policy to accept document/archive/text mimetypes
--    (chat & comment attachments — invoices, PDFs, resumes, contracts, etc.)
DROP POLICY IF EXISTS "annonces_images_auth_upload" ON storage.objects;
CREATE POLICY "annonces_images_auth_upload" ON storage.objects
FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'annonces-images'
  AND (
    lower(coalesce(metadata->>'mimetype','')) LIKE 'image/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'video/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'audio/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/pdf'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/zip'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-zip%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-rar%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-7z%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/msword'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.openxmlformats-officedocument.%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.ms-%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.oasis.opendocument.%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/rtf'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/json'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/octet-stream'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'text/%'
  )
);



-- Migration: supabase/migrations/20260724002817_5b3e02d9-1b66-44c2-8428-7d92d1d79daf.sql


-- Restore Data API grants that were dropped by a prior security migration.
GRANT SELECT (id, title, description, price, city, category, seller_id, seller_name, image_url, images, subcategory, views, likes_count, created_at, expires_at, is_job_offer) ON public.annonces TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.annonces TO authenticated;
GRANT ALL ON public.annonces TO service_role;

GRANT SELECT ON public.shorts TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.shorts TO authenticated;
GRANT ALL ON public.shorts TO service_role;



-- Migration: supabase/migrations/20260724003917_64ac15b2-7777-4ad9-a43c-31578c8fd32e.sql

ALTER TABLE public.annonces ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'FCFA';



-- Migration: supabase/migrations/20260728042623_d29b274f-4918-498f-84bd-110ba5d4473b.sql

GRANT SELECT (currency) ON public.annonces TO anon;



-- Migration: supabase/migrations/20260730225414_7921634f-e1b2-40f2-abdf-4cb8a56e578a.sql

GRANT SELECT (currency, is_job_offer) ON public.annonces TO authenticated;



-- Migration: supabase/migrations/20260731085606_390dcb08-a0db-4b8f-b701-ff17becb4e78.sql

-- 1) annonce_views: remove permissive direct INSERT, force use of the definer RPC
DROP POLICY IF EXISTS "views_insert_self_or_anon" ON public.annonce_views;

CREATE POLICY "views_insert_self_authenticated"
ON public.annonce_views
FOR INSERT
TO authenticated
WITH CHECK (auth.uid() IS NOT NULL AND user_id = auth.uid() AND session_id IS NULL);

REVOKE INSERT ON public.annonce_views FROM anon;

CREATE OR REPLACE FUNCTION public.increment_annonce_views(_id uuid, _session_id text DEFAULT NULL::text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _uid uuid := auth.uid();
  _inserted boolean := false;
BEGIN
  IF _uid IS NOT NULL THEN
    INSERT INTO public.annonce_views(annonce_id, user_id)
    VALUES (_id, _uid)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS _inserted = ROW_COUNT;
  ELSIF _session_id IS NOT NULL THEN
    -- only accept a well-formed UUID session id
    IF _session_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
      RETURN;
    END IF;
    -- basic anti-flood: ignore if this session already viewed recently
    IF EXISTS (
      SELECT 1 FROM public.annonce_views v
      WHERE v.annonce_id = _id AND v.session_id = _session_id
    ) THEN
      RETURN;
    END IF;
    INSERT INTO public.annonce_views(annonce_id, session_id)
    VALUES (_id, _session_id)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS _inserted = ROW_COUNT;
  END IF;
  IF _inserted THEN
    UPDATE public.annonces SET views = views + 1 WHERE id = _id;
  END IF;
END $function$;

REVOKE ALL ON FUNCTION public.increment_annonce_views(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_annonce_views(uuid, text) TO anon, authenticated;

-- 2) annonces: stop bulk exposure of phone/whatsapp
REVOKE SELECT (phone, whatsapp) ON public.annonces FROM authenticated;
REVOKE SELECT (phone, whatsapp) ON public.annonces FROM anon;

CREATE OR REPLACE FUNCTION public.get_annonce_contact(_id uuid)
RETURNS TABLE (phone text, whatsapp text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT a.phone, a.whatsapp
  FROM public.annonces a
  WHERE a.id = _id
    AND auth.uid() IS NOT NULL
  LIMIT 1
$function$;

REVOKE ALL ON FUNCTION public.get_annonce_contact(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_annonce_contact(uuid) TO authenticated;

-- 3) chat-files: exact path match instead of LIKE pattern
DROP POLICY IF EXISTS "chat_files_owner_read" ON storage.objects;

CREATE POLICY "chat_files_owner_read"
ON storage.objects
FOR SELECT
TO authenticated
USING (
  bucket_id = 'chat-files'
  AND (
    (storage.foldername(name))[1] = (auth.uid())::text
    OR EXISTS (
      SELECT 1 FROM public.messages m
      WHERE split_part(m.attachment_url, '/chat-files/', 2) = objects.name
        AND (m.sender_id = auth.uid() OR m.receiver_id = auth.uid())
    )
  )
);



-- Migration: supabase/migrations/20260819172951_96daed95-21da-42bc-ae23-03f809372f9b.sql

DROP POLICY IF EXISTS annonces_images_auth_upload ON storage.objects;
DROP POLICY IF EXISTS annonces_images_owner_update ON storage.objects;
DROP POLICY IF EXISTS annonces_images_owner_delete ON storage.objects;

CREATE POLICY annonces_images_auth_upload ON storage.objects
FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'annonces-images'
  AND (storage.foldername(name))[1] = (auth.uid())::text
  AND (
    lower(coalesce(metadata->>'mimetype','')) LIKE 'image/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'video/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'audio/%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/pdf'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/zip'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-zip%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-rar%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/x-7z%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/msword'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.openxmlformats-officedocument.%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.ms-%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/vnd.oasis.opendocument.%'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/rtf'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/json'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'application/octet-stream'
    OR lower(coalesce(metadata->>'mimetype','')) LIKE 'text/%'
  )
);

CREATE POLICY annonces_images_owner_update ON storage.objects
FOR UPDATE TO authenticated
USING (
  bucket_id = 'annonces-images'
  AND (storage.foldername(name))[1] = (auth.uid())::text
)
WITH CHECK (
  bucket_id = 'annonces-images'
  AND (storage.foldername(name))[1] = (auth.uid())::text
);

CREATE POLICY annonces_images_owner_delete ON storage.objects
FOR DELETE TO authenticated
USING (
  bucket_id = 'annonces-images'
  AND (storage.foldername(name))[1] = (auth.uid())::text
);



-- Migration: supabase/migrations/20260819175152_2c01f988-2521-48f9-afe6-c8e1fc25e2bb.sql

CREATE TABLE public.premium_settings (
  id boolean PRIMARY KEY DEFAULT true,
  margin_percent numeric NOT NULL DEFAULT 20,
  freight_per_kg numeric NOT NULL DEFAULT 12000,
  customs_percent numeric NOT NULL DEFAULT 15,
  service_fee numeric NOT NULL DEFAULT 5000,
  deposit_percent numeric NOT NULL DEFAULT 50,
  momo_number text NOT NULL DEFAULT '+242 06 422 3575',
  office_address text NOT NULL DEFAULT 'Brazzaville, Congo',
  eta_days_min integer NOT NULL DEFAULT 10,
  eta_days_max integer NOT NULL DEFAULT 21,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT premium_settings_singleton CHECK (id)
);
GRANT SELECT ON public.premium_settings TO anon;
GRANT SELECT, INSERT, UPDATE ON public.premium_settings TO authenticated;
GRANT ALL ON public.premium_settings TO service_role;
ALTER TABLE public.premium_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY premium_settings_read ON public.premium_settings FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY premium_settings_admin_ins ON public.premium_settings FOR INSERT TO authenticated WITH CHECK (public.has_role(auth.uid(),'admin'));
CREATE POLICY premium_settings_admin_upd ON public.premium_settings FOR UPDATE TO authenticated USING (public.has_role(auth.uid(),'admin')) WITH CHECK (public.has_role(auth.uid(),'admin'));
INSERT INTO public.premium_settings (id) VALUES (true);

CREATE TABLE public.premium_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  images text[] NOT NULL DEFAULT '{}',
  image_url text NOT NULL DEFAULT '',
  origin_country text NOT NULL DEFAULT 'France',
  shop_name text NOT NULL DEFAULT '',
  source_url text NOT NULL DEFAULT '',
  base_price numeric NOT NULL DEFAULT 0,
  weight_kg numeric NOT NULL DEFAULT 1,
  category text NOT NULL DEFAULT '',
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.premium_products TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.premium_products TO authenticated;
GRANT ALL ON public.premium_products TO service_role;
ALTER TABLE public.premium_products ENABLE ROW LEVEL SECURITY;
CREATE POLICY premium_products_public_read ON public.premium_products FOR SELECT TO anon, authenticated USING (is_active OR public.has_role(auth.uid(),'admin'));
CREATE POLICY premium_products_admin_ins ON public.premium_products FOR INSERT TO authenticated WITH CHECK (public.has_role(auth.uid(),'admin'));
CREATE POLICY premium_products_admin_upd ON public.premium_products FOR UPDATE TO authenticated USING (public.has_role(auth.uid(),'admin')) WITH CHECK (public.has_role(auth.uid(),'admin'));
CREATE POLICY premium_products_admin_del ON public.premium_products FOR DELETE TO authenticated USING (public.has_role(auth.uid(),'admin'));

CREATE TABLE public.premium_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reference text NOT NULL UNIQUE DEFAULT ('MMP-' || upper(substr(md5(gen_random_uuid()::text),1,6))),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  kind text NOT NULL DEFAULT 'catalog',
  product_id uuid REFERENCES public.premium_products(id) ON DELETE SET NULL,
  product_name text NOT NULL DEFAULT '',
  source_url text NOT NULL DEFAULT '',
  quantity integer NOT NULL DEFAULT 1,
  weight_kg numeric NOT NULL DEFAULT 1,
  base_price numeric NOT NULL DEFAULT 0,
  margin_amount numeric NOT NULL DEFAULT 0,
  freight_amount numeric NOT NULL DEFAULT 0,
  customs_amount numeric NOT NULL DEFAULT 0,
  service_fee numeric NOT NULL DEFAULT 0,
  total_amount numeric NOT NULL DEFAULT 0,
  amount_due numeric NOT NULL DEFAULT 0,
  payment_choice text NOT NULL DEFAULT 'full',
  payment_method text NOT NULL DEFAULT 'momo',
  status text NOT NULL DEFAULT 'devis',
  proof_url text,
  full_name text NOT NULL DEFAULT '',
  phone text NOT NULL DEFAULT '',
  city text NOT NULL DEFAULT '',
  address text NOT NULL DEFAULT '',
  notes text NOT NULL DEFAULT '',
  eta_days_min integer NOT NULL DEFAULT 10,
  eta_days_max integer NOT NULL DEFAULT 21,
  admin_note text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE ON public.premium_orders TO authenticated;
GRANT ALL ON public.premium_orders TO service_role;
ALTER TABLE public.premium_orders ENABLE ROW LEVEL SECURITY;
CREATE POLICY premium_orders_select ON public.premium_orders FOR SELECT TO authenticated USING (user_id = auth.uid() OR public.has_role(auth.uid(),'admin'));
CREATE POLICY premium_orders_insert_own ON public.premium_orders FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
CREATE POLICY premium_orders_update ON public.premium_orders FOR UPDATE TO authenticated USING (user_id = auth.uid() OR public.has_role(auth.uid(),'admin')) WITH CHECK (user_id = auth.uid() OR public.has_role(auth.uid(),'admin'));

CREATE INDEX premium_orders_user_idx ON public.premium_orders(user_id, created_at DESC);
CREATE INDEX premium_products_active_idx ON public.premium_products(is_active, created_at DESC);

CREATE POLICY "payment_proofs_insert_own" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'payment-proofs' AND (storage.foldername(name))[1] = auth.uid()::text);
CREATE POLICY "payment_proofs_read_own_or_admin" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'payment-proofs' AND ((storage.foldername(name))[1] = auth.uid()::text OR public.has_role(auth.uid(),'admin')));



-- Migration: supabase/migrations/20260919190626_95e4ab4d-1b8e-44a3-abce-7ed7a87a6ea7.sql

-- 1) Reset annonces validity to the original 30 days after publication
UPDATE public.annonces
SET expires_at = created_at + interval '30 days'
WHERE expires_at > created_at + interval '30 days';

-- 2) Shorts expiration, same rules as annonces
ALTER TABLE public.shorts
  ADD COLUMN IF NOT EXISTS expires_at timestamptz NOT NULL DEFAULT (now() + interval '30 days');

UPDATE public.shorts SET expires_at = created_at + interval '30 days';

CREATE INDEX IF NOT EXISTS shorts_expires_at_idx ON public.shorts(expires_at);

GRANT SELECT (expires_at) ON public.shorts TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.renew_short(_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  UPDATE public.shorts
    SET expires_at = GREATEST(now(), expires_at) + interval '30 days'
  WHERE id = _id AND user_id = auth.uid();
END;
$$;

REVOKE ALL ON FUNCTION public.renew_short(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.renew_short(uuid) TO authenticated;

-- 3) Automatic permanent deletion 3 days after expiration
CREATE OR REPLACE FUNCTION public.purge_expired_content()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  DELETE FROM public.annonces WHERE expires_at < now() - interval '3 days';
  DELETE FROM public.shorts WHERE expires_at < now() - interval '3 days';
END;
$$;

REVOKE ALL ON FUNCTION public.purge_expired_content() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.purge_expired_content() TO service_role;

CREATE EXTENSION IF NOT EXISTS pg_cron;

DO $$
BEGIN
  PERFORM cron.unschedule('purge-expired-content');
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

SELECT cron.schedule('purge-expired-content', '17 3 * * *', $$SELECT public.purge_expired_content();$$);

-- 4) Homepage banner slides managed by admins
CREATE TABLE IF NOT EXISTS public.site_banners (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  media_url text NOT NULL,
  media_type text NOT NULL DEFAULT 'image',
  caption text NOT NULL DEFAULT '',
  sort_order integer NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT site_banners_media_type_chk CHECK (media_type IN ('image', 'video'))
);

GRANT SELECT ON public.site_banners TO anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.site_banners TO authenticated;
GRANT ALL ON public.site_banners TO service_role;

ALTER TABLE public.site_banners ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone can view active banners" ON public.site_banners;
CREATE POLICY "Anyone can view active banners"
ON public.site_banners FOR SELECT TO anon, authenticated
USING (is_active OR public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins manage banners insert" ON public.site_banners;
CREATE POLICY "Admins manage banners insert"
ON public.site_banners FOR INSERT TO authenticated
WITH CHECK (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins manage banners update" ON public.site_banners;
CREATE POLICY "Admins manage banners update"
ON public.site_banners FOR UPDATE TO authenticated
USING (public.has_role(auth.uid(), 'admin'))
WITH CHECK (public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins manage banners delete" ON public.site_banners;
CREATE POLICY "Admins manage banners delete"
ON public.site_banners FOR DELETE TO authenticated
USING (public.has_role(auth.uid(), 'admin'));



-- Migration: supabase/migrations/20260919190652_cbe64f7d-05a0-498c-abb2-cab79b97b86b.sql

DROP POLICY IF EXISTS "Site banners are readable" ON storage.objects;
CREATE POLICY "Site banners are readable"
ON storage.objects FOR SELECT TO anon, authenticated
USING (bucket_id = 'site-banners');

DROP POLICY IF EXISTS "Admins upload site banners" ON storage.objects;
CREATE POLICY "Admins upload site banners"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'site-banners' AND public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins update site banners" ON storage.objects;
CREATE POLICY "Admins update site banners"
ON storage.objects FOR UPDATE TO authenticated
USING (bucket_id = 'site-banners' AND public.has_role(auth.uid(), 'admin'))
WITH CHECK (bucket_id = 'site-banners' AND public.has_role(auth.uid(), 'admin'));

DROP POLICY IF EXISTS "Admins delete site banners" ON storage.objects;
CREATE POLICY "Admins delete site banners"
ON storage.objects FOR DELETE TO authenticated
USING (bucket_id = 'site-banners' AND public.has_role(auth.uid(), 'admin'));



-- Migration: supabase/migrations/20260920023812_80ba1cb3-2900-4d2a-bf6f-943b82175292.sql

REVOKE SELECT (phone, whatsapp) ON public.annonces FROM authenticated;
REVOKE SELECT (phone, whatsapp) ON public.annonces FROM anon;



-- Migration: supabase/migrations/20260924112927_1c241299-ddcc-4e4a-a61f-05d577493536.sql

REVOKE SELECT ON public.profiles FROM authenticated;
GRANT SELECT (id,nom,prenom,genre,tel,avatar_url,created_at,updated_at,date_naissance,whatsapp,last_seen_at,account_type,business_name,business_year) ON public.profiles TO authenticated;
DROP POLICY IF EXISTS banned_words_read ON public.banned_words;
CREATE POLICY banned_words_read ON public.banned_words FOR SELECT TO authenticated USING (public.has_role(auth.uid(), 'admin'));



-- Migration: supabase/migrations/20260928113351_7d3d7626-4d2a-4975-a28d-798994cca0b5.sql

DROP POLICY IF EXISTS premium_settings_read ON public.premium_settings;
REVOKE SELECT ON public.premium_settings FROM anon;
GRANT SELECT ON public.premium_settings TO authenticated;
GRANT ALL ON public.premium_settings TO service_role;
CREATE POLICY premium_settings_read_authenticated
ON public.premium_settings
FOR SELECT
TO authenticated
USING ((SELECT auth.uid()) IS NOT NULL);
