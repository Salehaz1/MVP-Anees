-- Anees — the three objects missing from the live project.
-- Verified against a throwaway Postgres by scripts/verify-sql.sh.
-- Safe to re-run: 0005 replaces a view, the seed is ON CONFLICT DO UPDATE.
-- 0004 creates a table that does not exist yet.

-- ============ 0004_word_game_questions.sql ============
-- ============================================================================
--  Anees — cached word-game questions
-- ============================================================================
--  Why a cache exists at all.
--
--  The word bank is 100 fixed curated words. Generating a question for one of
--  them costs a model call, and `AneesWordGame` originally spends four or more
--  per question — generate, distractors, verify, sometimes replace. A ten
--  question game would therefore cost forty round trips at the moment a child
--  presses "start", and Groq's free tier returns 429 after a handful.
--
--  But the words never change, so a question generated for شجاع is good for
--  every child who ever meets that word. Generation becomes a one-time cost per
--  word rather than a per-game one, and a warm cache serves a game instantly.
--
--  This is shared reference content, like `achievements`: readable by any
--  signed-in user, written only by the backend's service role. It belongs to no
--  child, so it carries no child_id and no ownership policy.
-- ============================================================================

create table word_game_questions (
    id             uuid        primary key default gen_random_uuid(),
    -- The curated word this question tests, from
    -- datasets/Anees_Curated_Word_Bank.csv.
    word           text        not null,
    meaning        text        not null,
    question       text        not null,
    correct_answer text        not null,
    -- Exactly three, matching the four-option layout the UI renders.
    wrong_answers  text[]      not null
        constraint word_game_questions_three_distractors
        check (array_length(wrong_answers, 1) = 3),
    created_at     timestamptz not null default now(),

    -- Several phrasings per word are wanted — a child meeting شجاع twice should
    -- not see the identical question — but the same phrasing twice is waste.
    constraint word_game_questions_unique_phrasing unique (word, question)
);

create index word_game_questions_word_idx on word_game_questions (word);

alter table word_game_questions enable row level security;

-- Readable by any signed-in user; no insert, update, or delete policy, so a
-- client cannot write to the shared bank even with a valid token. The backend
-- writes with the service role, which bypasses RLS.
create policy "word game questions readable when signed in"
    on word_game_questions for select
    to authenticated
    using (true);

revoke all on word_game_questions from anon;
grant select on word_game_questions to authenticated;

-- ============ 0005_progress_view_extensions.sql ============
-- ============================================================================
--  Anees — extend child_progress for achievements
-- ============================================================================
--  Two of the ten seeded achievement criteria could not be evaluated from the
--  view as it stood:
--
--    {"kind":"game_score","threshold":90}          needs the child's *best*
--                                                  game accuracy, not a count
--    {"kind":"activities_completed","count":1}     needs a total across all
--                                                  six modules
--
--  Adding them here keeps the rule "the dashboard is one read" true. The
--  alternative — a second query per achievement evaluation — would mean the
--  numbers on the dashboard and the numbers the achievements are judged against
--  could come from different instants.
--
--  Also adds `total_points_earned`, which the parent dashboard needs in Phase 17
--  and which is otherwise a sum over daily_progress at display time.
-- ============================================================================

drop view if exists public.child_progress;

create view public.child_progress
with (security_invoker = true)
as
select
    c.id                                       as child_id,
    c.name,
    c.age,
    c.level,
    c.points,
    c.streak_days,
    c.level_progress,
    c.last_active_on,

    (select count(*) from public.writing_attempts w where w.child_id = c.id)
                                               as writing_attempts,
    (select coalesce(round(avg(w.score)), 0) from public.writing_attempts w where w.child_id = c.id)
                                               as writing_average,
    (select count(*) from public.pronunciation_attempts p where p.child_id = c.id)
                                               as pronunciation_attempts,
    (select coalesce(round(avg(p.score)), 0) from public.pronunciation_attempts p where p.child_id = c.id)
                                               as pronunciation_average,
    (select count(*) from public.handwriting_attempts h where h.child_id = c.id)
                                               as handwriting_attempts,
    (select coalesce(round(avg(h.score)), 0) from public.handwriting_attempts h where h.child_id = c.id)
                                               as handwriting_average,

    (select count(*) from public.game_sessions g
      where g.child_id = c.id and g.completed_at is not null)
                                               as games_played,
    -- Best accuracy, not average: "90% في لعبة الكلمات" is an achievement for
    -- reaching that once, and averaging would make it harder the more a child
    -- plays — punishing practice.
    (select coalesce(max(
        case when g.questions_total > 0
             then round(g.questions_correct::numeric / g.questions_total * 100)
             else 0 end), 0)
       from public.game_sessions g
      where g.child_id = c.id and g.completed_at is not null)
                                               as best_game_accuracy,

    (select count(*) from public.stories s where s.child_id = c.id)
                                               as stories_created,
    (select count(*) from public.reading_attempts r where r.child_id = c.id)
                                               as reading_sessions,
    (select coalesce(round(avg(r.score)), 0) from public.reading_attempts r where r.child_id = c.id)
                                               as reading_average,

    -- Across every module. Read from the daily rollup rather than summing six
    -- tables, which is what that table exists for.
    (select coalesce(sum(d.activities_completed), 0)
       from public.daily_progress d where d.child_id = c.id)
                                               as activities_completed,
    (select coalesce(sum(d.points_earned), 0)
       from public.daily_progress d where d.child_id = c.id)
                                               as total_points_earned,
    (select coalesce(sum(d.minutes_spent), 0)
       from public.daily_progress d where d.child_id = c.id)
                                               as total_minutes,

    (select count(*) from public.child_achievements ca where ca.child_id = c.id)
                                               as achievements_earned
from public.children c;

grant select on public.child_progress to authenticated;

-- ============ seed/0001_achievements.sql ============
-- ============================================================================
--  Anees — achievement catalogue
-- ============================================================================
--  Seed data, not user data. Idempotent so it can be re-run after a reset.
--
--  `criteria` is the rule the backend evaluates after each activity. Keeping it
--  as data rather than Swift or Python means adding an achievement is a
--  migration, not a release of two clients.
-- ============================================================================

insert into achievements (code, title, description, icon, criteria, points, position) values
    ('first_story',        'أول قصة',            'أنشأت أول قصة لك مع أنيس',              '⭐',
     '{"kind":"stories_created","count":1}',            50,  1),

    ('ten_stories',        'عشر قصص',            'أكملت عشر قصص كاملة',                    '📚',
     '{"kind":"stories_created","count":10}',           200, 2),

    ('week_streak',        'أسبوع متواصل',       'تعلمت سبعة أيام متتالية',                '🔥',
     '{"kind":"streak_days","count":7}',                150, 3),

    ('month_streak',       'شهر متواصل',         'تعلمت ثلاثين يومًا متتاليًا',            '🏅',
     '{"kind":"streak_days","count":30}',               500, 4),

    ('writing_improved',   'تحسن في الكتابة',    'وصل متوسط كتابتك إلى ٨٠٪ أو أكثر',       '✏️',
     '{"kind":"writing_average","threshold":80}',       150, 5),

    ('pronunciation_star', 'نطق ممتاز',          'وصل متوسط نطقك إلى ٨٥٪ أو أكثر',         '🗣️',
     '{"kind":"pronunciation_average","threshold":85}', 150, 6),

    ('beautiful_script',   'خط جميل',            'وصل متوسط خطك إلى ٨٠٪ أو أكثر',          '✍️',
     '{"kind":"handwriting_average","threshold":80}',   150, 7),

    ('game_master',        'بطل الكلمات',        'حصلت على ٩٠٪ أو أكثر في لعبة الكلمات',   '🎮',
     '{"kind":"game_score","threshold":90}',            200, 8),

    ('first_steps',        'أول خطوة',           'أكملت أول نشاط لك في أنيس',              '🌱',
     '{"kind":"activities_completed","count":1}',       25,  0),

    ('curious_reader',     'قارئ فضولي',         'أكملت عشرين جلسة قراءة',                 '🔍',
     '{"kind":"reading_sessions","count":20}',          200, 9)
on conflict (code) do update set
    title       = excluded.title,
    description = excluded.description,
    icon        = excluded.icon,
    criteria    = excluded.criteria,
    points      = excluded.points,
    position    = excluded.position;
