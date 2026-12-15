-- Improve common quiz and dashboard lookups without changing data or RLS.
SET LOCAL lock_timeout='3s';
CREATE INDEX IF NOT EXISTS qz_questions_chapter_number_id_idx ON public.questions(chapter_id,"questionNumber",id);
CREATE INDEX IF NOT EXISTS qz_questions_book_id_idx ON public.questions(book_id,id);
CREATE INDEX IF NOT EXISTS qz_questions_discipline_chapter_number_idx ON public.questions(discipline_id,chapter_id,"questionNumber",id);
CREATE INDEX IF NOT EXISTS qz_chapters_book_idx ON public.chapters(book_id);
CREATE INDEX IF NOT EXISTS qz_chapters_discipline_idx ON public.chapters(discipline_id);
CREATE INDEX IF NOT EXISTS qz_user_notifications_recipient_idx ON public.user_notifications(recipient_id,created_at DESC);
CREATE INDEX IF NOT EXISTS qz_user_notifications_notification_recipient_idx ON public.user_notifications(notification_id,recipient_id);
CREATE INDEX IF NOT EXISTS qz_flashcards_user_chapter_idx ON public.user_flashcards(user_id,chapter_id);
CREATE INDEX IF NOT EXISTS qz_history_user_chapter_idx ON public."userQuestionHistory"("userId","chapterId");
ANALYZE public.questions;
ANALYZE public.chapters;
ANALYZE public.user_notifications;
ANALYZE public.user_flashcards;
ANALYZE public."userQuestionHistory";