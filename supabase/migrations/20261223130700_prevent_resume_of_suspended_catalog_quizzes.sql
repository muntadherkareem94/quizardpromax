CREATE SCHEMA IF NOT EXISTS qz_private;
REVOKE ALL ON SCHEMA qz_private FROM PUBLIC;
GRANT USAGE ON SCHEMA qz_private TO authenticated;

CREATE OR REPLACE FUNCTION qz_private.quiz_progress_catalog_available(p_user_id uuid,p_progress jsonb)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $f$
 SELECT (SELECT auth.uid()) IS NOT NULL AND (SELECT auth.uid())=p_user_id
 AND (
   public.qz_catalog_specialty_available('Clinical Pharmacy')
   OR (
     NOT EXISTS (SELECT 1 FROM public.books b WHERE b.speciality='Clinical Pharmacy' AND b.id::text=coalesce(p_progress->>'bookId',p_progress->>'book_id'))
     AND NOT EXISTS (
        SELECT 1
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_progress->'questions')='array' THEN p_progress->'questions' ELSE '[]'::jsonb END) j
        LEFT JOIN public.questions q ON q.id=CASE WHEN coalesce(j->>'id',CASE WHEN jsonb_typeof(j)='string' THEN j#>>'{}' END) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN coalesce(j->>'id',j#>>'{}')::uuid END
        LEFT JOIN public.chapters c ON c.id=CASE WHEN coalesce(j->>'chapterId',j->>'chapter_id') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN coalesce(j->>'chapterId',j->>'chapter_id')::uuid END
        WHERE EXISTS (
          SELECT 1 FROM public.books b
          WHERE b.speciality='Clinical Pharmacy'
            AND (b.id=q.book_id OR b.id=c.book_id OR b.id::text=coalesce(j->>'bookId',j->>'book_id'))
        )
     )
   )
 );
$f$;
REVOKE ALL ON FUNCTION qz_private.quiz_progress_catalog_available(uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION qz_private.quiz_progress_catalog_available(uuid,jsonb) TO authenticated;
CREATE POLICY qz_catalog_availability_quiz_progress ON public.quiz_progress AS RESTRICTIVE FOR SELECT TO authenticated USING (qz_private.quiz_progress_catalog_available(user_id,progress_data));
