
-- Phase 1: profile privilege protection and authenticated administration.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 INSERT INTO public.users(id,username,speciality,role,account_type)
 VALUES(NEW.id,coalesce(nullif(NEW.raw_user_meta_data->>'username',''),split_part(NEW.email,'@',1)),nullif(NEW.raw_user_meta_data->>'speciality',''),'user','free')
 ON CONFLICT(id) DO NOTHING;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION public.qz_guard_profile_privileges()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
 IF current_user IN ('anon','authenticated') AND NOT public.qz_is_super_admin() THEN
  IF TG_OP='INSERT' THEN
   IF NEW.id IS DISTINCT FROM auth.uid() OR NEW.role IS DISTINCT FROM 'user' OR NEW.account_type IS DISTINCT FROM 'free' OR NEW.premium_expires_at IS NOT NULL THEN
    RAISE EXCEPTION 'Profile privileges are managed by the server' USING ERRCODE='42501';
   END IF;
  ELSIF NEW.id IS DISTINCT FROM OLD.id OR NEW.role IS DISTINCT FROM OLD.role OR NEW.account_type IS DISTINCT FROM OLD.account_type OR NEW.premium_expires_at IS DISTINCT FROM OLD.premium_expires_at OR (OLD.role='specialty_admin' AND NEW.speciality IS DISTINCT FROM OLD.speciality) THEN
   RAISE EXCEPTION 'Profile privileges are managed by the server' USING ERRCODE='42501';
  END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS qz_guard_profile_privileges ON public.users;
CREATE TRIGGER qz_guard_profile_privileges BEFORE INSERT OR UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.qz_guard_profile_privileges();
REVOKE EXECUTE ON FUNCTION public.qz_guard_profile_privileges() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
DROP POLICY "Enable insert for authenticated users only" ON public.users;
DROP POLICY "Allow users to insert their own profile" ON public.users;
CREATE POLICY qz_own_free_profile_insert ON public.users FOR INSERT TO authenticated WITH CHECK(id=(select auth.uid()) AND role='user' AND account_type='free' AND premium_expires_at IS NULL);
CREATE OR REPLACE FUNCTION public.is_admin() RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT public.qz_is_super_admin(); $$;
CREATE OR REPLACE FUNCTION public.get_my_role() RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path='' AS $$ SELECT coalesce((SELECT role FROM public.users WHERE id=auth.uid()),'user'); $$;
DROP POLICY "Admins can update any user" ON public.users;
CREATE POLICY qz_admin_profile_update ON public.users FOR UPDATE TO authenticated USING(public.qz_is_super_admin()) WITH CHECK(public.qz_is_super_admin());
-- Existing admin RPCs retain signatures and effects, but require a real admin.
DO $guard$
DECLARE f record; definition text;
BEGIN
 FOR f IN SELECT p.oid,p.proname,pg_get_function_identity_arguments(p.oid) AS args FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('admin_force_logout','admin_get_all_sessions','admin_demote_user_to_free','admin_revoke_purchase','admin_grant_purchase','admin_grant_video_purchase','admin_revoke_video_purchase','get_user_purchases_for_admin','get_all_users_with_details','create_premium_notification')
 LOOP
  definition:=pg_get_functiondef(f.oid);
  definition:=regexp_replace(definition,'\mbegin\M','BEGIN IF NOT public.qz_is_super_admin() THEN RAISE EXCEPTION ''Administrator required'' USING ERRCODE=''42501''; END IF;','i');
  EXECUTE definition;
  EXECUTE format('ALTER FUNCTION public.%I(%s) SET search_path = pg_catalog, public',f.proname,f.args);
  EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%I(%s) FROM PUBLIC, anon',f.proname,f.args);
  EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO authenticated, service_role',f.proname,f.args);
 END LOOP;
END $guard$;
CREATE OR REPLACE FUNCTION public.get_all_user_emails() RETURNS TABLE(id uuid,email text) LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF NOT public.qz_is_super_admin() THEN RAISE EXCEPTION 'Administrator required' USING ERRCODE='42501'; END IF;
 RETURN QUERY SELECT u.id,u.email::text FROM auth.users u;
END $$;
REVOKE EXECUTE ON FUNCTION public.get_all_user_emails() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_all_user_emails() TO authenticated,service_role;
-- Free claims use the existing server-validated RPC. No self-issued paid licences.
DROP POLICY "Enable insert for users based on user_id" ON public.user_purchases;
DROP POLICY "Enable insert for users based on user_id" ON public.user_video_purchases;
CREATE POLICY qz_claim_free_video_only ON public.user_video_purchases FOR INSERT TO authenticated WITH CHECK(user_id=(select auth.uid()) AND EXISTS(SELECT 1 FROM public.video_courses v WHERE v.id=course_id AND v.access_level='free'));
-- Enforce book entitlement at the database, not merely in UI.
DROP POLICY "Enable read access for all users" ON public.questions;
DROP POLICY "hide_ai_test_questions_from_students" ON public.questions;
CREATE POLICY qz_questions_entitled_read ON public.questions FOR SELECT TO authenticated USING(public.qz_can_access_book(book_id::text) AND EXISTS(SELECT 1 FROM public.books b WHERE b.id=book_id AND b.access_level IS DISTINCT FROM 'test'));
DROP POLICY "Specialty Admin Delete Questions" ON public.questions;
DROP POLICY "Specialty Admin Insert Questions" ON public.questions;
DROP POLICY "Specialty Admin Update Questions" ON public.questions;
