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
