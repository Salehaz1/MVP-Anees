-- ============================================================================
--  Anees — functions, triggers, and derived views
-- ============================================================================

-- ----------------------------------------------------------------------------
--  updated_at maintenance
-- ----------------------------------------------------------------------------

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
    new.updated_at := now();
    return new;
end;
$$;

create trigger parents_set_updated_at
    before update on parents
    for each row execute function public.set_updated_at();

create trigger children_set_updated_at
    before update on children
    for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
--  Provision a parent row on signup
-- ----------------------------------------------------------------------------
--  Runs as definer because the new user has no session yet at insert time, so
--  no policy on `parents` could allow the write. Doing it in a trigger rather
--  than from the client also means a parent row cannot be missing — there is no
--  window where an authenticated user exists without their profile.
--
--  `name` comes from the sign-up metadata the app sends as `data: {name: …}`;
--  the fallback keeps the NOT NULL and length checks satisfiable if it is absent.

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
    insert into public.parents (id, name, email)
    values (
        new.id,
        coalesce(nullif(btrim(new.raw_user_meta_data ->> 'name'), ''), 'ولي الأمر'),
        new.email
    )
    on conflict (id) do nothing;

    return new;
end;
$$;

create trigger on_auth_user_created
    after insert on auth.users
    for each row execute function public.handle_new_user();

-- ----------------------------------------------------------------------------
--  Streak maintenance
-- ----------------------------------------------------------------------------
--  Called by the backend when a child completes any activity.
--
--  The streak rule: same day is a no-op, the next calendar day extends, any
--  larger gap resets to 1. Computing it here rather than in application code
--  means the six modules cannot each implement it slightly differently.

create or replace function public.touch_child_activity(
    target_child  uuid,
    kind          activity_kind,
    earned_points integer  default 0,
    spent_minutes smallint default 0
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    today          date := current_date;
    previous       date;
    current_streak integer;
    next_streak    integer;
begin
    -- Parameters are named `earned_points` / `spent_minutes` rather than
    -- `points` / `minutes` because plpgsql resolves a bare identifier to the
    -- parameter *and* the column of the same name, and errors out as ambiguous.
    select last_active_on, streak_days
      into previous, current_streak
      from public.children
     where id = target_child
       for update;

    if not found then
        raise exception 'unknown child %', target_child;
    end if;

    if previous is null or previous < today - 1 then
        next_streak := 1;
    elsif previous = today - 1 then
        next_streak := current_streak + 1;
    else
        -- Already active today; the streak already counts it.
        next_streak := current_streak;
    end if;

    update public.children c
       set streak_days    = next_streak,
           last_active_on = today,
           points         = c.points + greatest(earned_points, 0)
     where c.id = target_child;

    insert into public.daily_progress as dp
        (child_id, day, activities_completed, points_earned, minutes_spent, modules)
    values
        (target_child, today, 1, greatest(earned_points, 0), greatest(spent_minutes, 0::smallint), array[kind])
    on conflict (child_id, day) do update
    set activities_completed = dp.activities_completed + 1,
        points_earned        = dp.points_earned + greatest(earned_points, 0),
        minutes_spent        = dp.minutes_spent + greatest(spent_minutes, 0::smallint),
        modules              = (
            select array_agg(distinct m)
              from unnest(dp.modules || array[kind]) as m
        );
end;
$$;

revoke all on function public.touch_child_activity(uuid, activity_kind, integer, smallint) from public, anon;

-- ----------------------------------------------------------------------------
--  reading_progress
-- ----------------------------------------------------------------------------
--  A view, not a table.
--
--  The build spec lists `reading_progress` alongside `reading_attempts`, but the
--  aggregate is fully determined by the attempts. Storing both invites the two
--  to disagree after any partial write, and every fix would have to update two
--  places. As a view it cannot drift.
--
--  `security_invoker` makes the view run under the caller's permissions, so the
--  RLS policies on `reading_attempts` still apply. Without it a view is a hole
--  straight through RLS.

create view public.reading_progress
with (security_invoker = true)
as
select
    child_id,
    count(*)                                              as sessions,
    count(distinct story_id) filter (where story_id is not null) as stories_read,
    coalesce(round(avg(score)), 0)::smallint              as average_score,
    coalesce(sum(questions_correct), 0)                   as questions_correct,
    coalesce(sum(questions_total), 0)                     as questions_total,
    coalesce(sum(duration_seconds), 0)                    as total_seconds,
    max(completed_at)                                     as last_read_at
from public.reading_attempts
group by child_id;

grant select on public.reading_progress to authenticated;

-- ----------------------------------------------------------------------------
--  child_progress — the parent dashboard in one read
-- ----------------------------------------------------------------------------
--  Every figure on لوحة الأهل comes from here, so the dashboard is one query
--  rather than seven.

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
    (select count(*) from public.writing_attempts w where w.child_id = c.id)
                                               as writing_attempts,
    (select coalesce(round(avg(w.score)), 0) from public.writing_attempts w where w.child_id = c.id)
                                               as writing_average,
    (select coalesce(round(avg(p.score)), 0) from public.pronunciation_attempts p where p.child_id = c.id)
                                               as pronunciation_average,
    (select coalesce(round(avg(h.score)), 0) from public.handwriting_attempts h where h.child_id = c.id)
                                               as handwriting_average,
    (select count(*) from public.game_sessions g where g.child_id = c.id and g.completed_at is not null)
                                               as games_played,
    (select count(*) from public.stories s where s.child_id = c.id)
                                               as stories_created,
    (select count(*) from public.reading_attempts r where r.child_id = c.id)
                                               as reading_sessions,
    (select count(*) from public.child_achievements ca where ca.child_id = c.id)
                                               as achievements_earned
from public.children c;

grant select on public.child_progress to authenticated;

-- ----------------------------------------------------------------------------
--  common_writing_errors — "أكثر الأخطاء تكرارًا"
-- ----------------------------------------------------------------------------
--  Backs the parent dashboard panel showing which mistakes recur, so a parent
--  knows what to practise rather than only seeing a score.

create view public.common_writing_errors
with (security_invoker = true)
as
select
    w.child_id,
    e.correct,
    e.wrong,
    count(*) as occurrences,
    max(w.created_at) as last_seen_at
from public.writing_errors e
join public.writing_attempts w on w.id = e.attempt_id
group by w.child_id, e.correct, e.wrong;

grant select on public.common_writing_errors to authenticated;
