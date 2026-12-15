
-- Limit public catalogue/question image mutation to authorized staff.
-- Existing files are retained; legacy ownerless files can be managed by the super admin.
DROP POLICY "Allow image deletes from book_covers" ON storage.objects;
DROP POLICY "Allow image updates to book_covers" ON storage.objects;
DROP POLICY "Allow image uploads to book_covers" ON storage.objects;
DROP POLICY "discipline_icons_delete" ON storage.objects;
DROP POLICY "discipline_icons_update" ON storage.objects;
DROP POLICY "discipline_icons_insert" ON storage.objects;
DROP POLICY "question_images_delete" ON storage.objects;
DROP POLICY "question_images_update" ON storage.objects;
DROP POLICY "question_images_insert" ON storage.objects;
CREATE POLICY qz_catalog_images_staff_insert ON storage.objects FOR INSERT TO authenticated
 WITH CHECK(bucket_id IN ('book_covers','discipline_icons','question_images') AND (public.qz_is_super_admin() OR public.is_specialty_admin()));
CREATE POLICY qz_catalog_images_staff_update ON storage.objects FOR UPDATE TO authenticated
 USING(bucket_id IN ('book_covers','discipline_icons','question_images') AND (public.qz_is_super_admin() OR (public.is_specialty_admin() AND owner=(SELECT auth.uid()))))
 WITH CHECK(bucket_id IN ('book_covers','discipline_icons','question_images') AND (public.qz_is_super_admin() OR (public.is_specialty_admin() AND owner=(SELECT auth.uid()))));
CREATE POLICY qz_catalog_images_staff_delete ON storage.objects FOR DELETE TO authenticated
 USING(bucket_id IN ('book_covers','discipline_icons','question_images') AND (public.qz_is_super_admin() OR (public.is_specialty_admin() AND owner=(SELECT auth.uid()))));
-- Existing own-profile path policy remains in place.
DROP POLICY "Allow authenticated uploads 1pmf6kr_0" ON storage.objects;
