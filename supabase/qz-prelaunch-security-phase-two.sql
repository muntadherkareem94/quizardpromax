
-- Phase 2: enforce specialty ownership, protect video content and internal RPCs.
DROP POLICY "Enable insert for authenticated users only" ON public.active_sessions;
CREATE POLICY qz_sessions_own_insert ON public.active_sessions FOR INSERT TO authenticated WITH CHECK(user_id=(SELECT auth.uid()));

DROP POLICY "Specialty Admin Delete Books" ON public.books;
DROP POLICY "Specialty Admin Insert Books" ON public.books;
DROP POLICY "Specialty Admin Update Books" ON public.books;
DROP POLICY "Specialty Admin Delete Chapters" ON public.chapters;
DROP POLICY "Specialty Admin Insert Chapters" ON public.chapters;
DROP POLICY "Specialty Admin Update Chapters" ON public.chapters;
DROP POLICY "Specialty Admin Delete Disciplines" ON public.disciplines;
DROP POLICY "Specialty Admin Insert Disciplines" ON public.disciplines;
DROP POLICY "Specialty Admin Update Disciplines" ON public.disciplines;

-- Use the parent book specialty, since legacy chapter specialty is usually NULL.
DROP POLICY "Specialty Admins can manage their own chapters" ON public.chapters;
CREATE POLICY qz_specialty_admin_chapters ON public.chapters FOR ALL TO authenticated
 USING(public.is_specialty_admin() AND EXISTS(SELECT 1 FROM public.books b WHERE b.id=chapters.book_id AND b.speciality=public.get_my_speciality()))
 WITH CHECK(public.is_specialty_admin() AND EXISTS(SELECT 1 FROM public.books b WHERE b.id=chapters.book_id AND b.speciality=public.get_my_speciality()));
DROP POLICY "Specialty Admins can manage questions in their specialty" ON public.questions;
CREATE POLICY qz_specialty_admin_questions ON public.questions FOR ALL TO authenticated
 USING(public.is_specialty_admin() AND EXISTS(SELECT 1 FROM public.books b JOIN public.chapters c ON c.book_id=b.id WHERE b.id=questions.book_id AND c.id=questions.chapter_id AND b.speciality=public.get_my_speciality()))
 WITH CHECK(public.is_specialty_admin() AND EXISTS(SELECT 1 FROM public.books b JOIN public.chapters c ON c.book_id=b.id WHERE b.id=questions.book_id AND c.id=questions.chapter_id AND b.speciality=public.get_my_speciality()));

-- Catalogue metadata remains available to authenticated users, not test books or chapters.
DROP POLICY "Users can access books based on their rights" ON public.books;
DROP POLICY "hide_ai_test_books_from_students" ON public.books;
CREATE POLICY qz_books_catalog_read ON public.books FOR SELECT TO authenticated USING(access_level IS DISTINCT FROM 'test');
DROP POLICY "Allow authenticated users to read chapters" ON public.chapters;
DROP POLICY "hide_ai_test_chapters_from_students" ON public.chapters;
CREATE POLICY qz_chapters_catalog_read ON public.chapters FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.books b WHERE b.id=chapters.book_id AND b.access_level IS DISTINCT FROM 'test'));

-- Preserve legacy video memberships, require valid expiry or individual purchase.
CREATE OR REPLACE FUNCTION public.check_video_course_access(p_course_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RETURN false; END IF;
 RETURN EXISTS(
 SELECT 1 FROM public.video_courses v WHERE v.id=p_course_id AND (
 public.qz_is_super_admin() OR v.access_level='free' OR
 (v.access_level='premium' AND EXISTS(SELECT 1 FROM public.users u WHERE u.id=auth.uid() AND u.account_type='premium' AND (u.premium_expires_at IS NULL OR u.premium_expires_at>now()))) OR
 EXISTS(SELECT 1 FROM public.user_video_purchases p WHERE p.user_id=auth.uid() AND p.course_id=v.id AND (p.expires_at IS NULL OR p.expires_at>now()))
 ));
END $$;
DROP POLICY "All users can view video courses" ON public.video_lessons;
CREATE POLICY qz_video_lessons_entitled_read ON public.video_lessons FOR SELECT TO authenticated USING(public.check_video_course_access(course_id));
REVOKE EXECUTE ON FUNCTION public.check_video_course_access(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.check_video_course_access(uuid) TO authenticated,service_role;

-- Peer answer statistics may only be updated for a question the caller can access.
CREATE OR REPLACE FUNCTION public.increment_peer_response(p_question_id uuid,p_option_index integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 UPDATE public.questions q
 SET peer_responses=jsonb_set(coalesce(q.peer_responses,'{}'::jsonb),ARRAY[p_option_index::text],(coalesce((q.peer_responses->>p_option_index::text)::int,0)+1)::text::jsonb)
 WHERE q.id=p_question_id AND p_option_index>=0 AND p_option_index<cardinality(q.options)
 AND public.qz_can_access_book(q.book_id::text)
 AND EXISTS(SELECT 1 FROM public.books b WHERE b.id=q.book_id AND (b.access_level IS DISTINCT FROM 'test' OR public.qz_is_super_admin()));
 IF NOT FOUND THEN RAISE EXCEPTION 'Question or option not accessible' USING ERRCODE='42501'; END IF;
END $$;
REVOKE EXECUTE ON FUNCTION public.increment_peer_response(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.increment_peer_response(uuid,integer) TO authenticated,service_role;

-- Internal notifications are still callable by existing privileged triggers/RPCs.
REVOKE EXECUTE ON FUNCTION public.create_notification_for_user(uuid,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.create_notification_for_user(uuid,text,text,text) TO service_role;
ALTER FUNCTION public.create_notification_for_user(uuid,text,text,text) SET search_path=pg_catalog,public;
REVOKE UPDATE ON public.user_notifications FROM PUBLIC,anon,authenticated;
GRANT UPDATE(is_read,read_at) ON public.user_notifications TO authenticated;

-- Trigger routines are not client-facing RPCs.
DO $guard$
DECLARE f record;
BEGIN
 FOR f IN SELECT p.proname,pg_get_function_identity_arguments(p.oid) args FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('distribute_notification','notify_users_of_new_book','notify_users_of_new_course','handle_book_access_level_change','handle_video_course_access_level_change')
 LOOP
 EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%I(%s) FROM PUBLIC,anon,authenticated',f.proname,f.args);
 EXECUTE format('GRANT EXECUTE ON FUNCTION public.%I(%s) TO service_role',f.proname,f.args);
 EXECUTE format('ALTER FUNCTION public.%I(%s) SET search_path=pg_catalog,public',f.proname,f.args);
 END LOOP;
END $guard$;
ALTER FUNCTION public.is_specialty_admin() SET search_path=pg_catalog,public;
ALTER FUNCTION public.get_my_speciality() SET search_path=pg_catalog,public;
REVOKE EXECUTE ON FUNCTION public.qz_review_order(uuid,boolean),public.qz_save_specialty_configuration(text,jsonb,jsonb,jsonb),public.qz_claim_free_book(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.qz_review_order(uuid,boolean),public.qz_save_specialty_configuration(text,jsonb,jsonb,jsonb),public.qz_claim_free_book(uuid) TO authenticated,service_role;
