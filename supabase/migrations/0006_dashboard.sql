-- ============================================================================
--  Anees — the progress dashboard
-- ============================================================================
--  Four things the dashboard needs that the schema did not have:
--
--    1. A number for each child. `children.id` is a uuid: right for a key,
--       unreadable on a screen. `child_number` is what a parent reads out.
--    2. Time that was measured. `daily_progress.minutes_spent` was a sum of
--       fixed guesses — one minute per writing check, three per game, whatever
--       actually happened. `seconds_spent` holds what the app timed.
--    3. A way to add time without adding an "activity". Opening تحسين النطق
--       for forty seconds is time spent; it is not a completed activity and
--       must not extend a streak.
--    4. Somewhere to keep the AI summary, so it is written once a day rather
--       than on every visit.
--
--  Everything here is keyed on `children.id` and cascades from it, like every
--  other progress table: delete the child and their numbers go with them.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  1. The child's number
-- ----------------------------------------------------------------------------
--  An identity column, not `max(child_number) + 1`: a sequence never hands the
--  same value out twice, including after the row that held it is deleted. A
--  number a parent has written down can never come to mean a different child.
--
--  `generated always` means no client can set or change it — an UPDATE that
--  names the column is rejected by Postgres itself, with no policy needed.
--
--  Starts at 1001 so the first family's children are not "1" and "2".

alter table public.children
    add column child_number bigint generated always as identity (start with 1001);

alter table public.children
    add constraint children_child_number_unique unique (child_number);

-- ----------------------------------------------------------------------------
--  2. Measured time
-- ----------------------------------------------------------------------------
--  Seconds, because the exercises are short: a pronunciation attempt is under
--  a minute, and a column of whole minutes rounds a week of them to nothing.
--
--  Existing rows keep the estimate they were recorded with, converted. There is
--  nothing truer to replace it with.

alter table public.daily_progress
    add column seconds_spent integer not null default 0 check (seconds_spent >= 0);

update public.daily_progress set seconds_spent = minutes_spent * 60;

-- `minutes_spent` stays, derived from the seconds, so `child_progress.total_minutes`
-- and anything else reading it keeps working.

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
    added_seconds  integer := greatest(spent_minutes, 0::smallint) * 60;
begin
    -- This function runs with its owner's rights, so RLS does not apply inside
    -- it. Without this check any signed-in parent who learned a child's id
    -- could add points to that child by calling the function directly. The
    -- backend already checks ownership before calling; this makes the database
    -- refuse on its own. A call with no signed-in user (the service role) is
    -- trusted, as it is everywhere else.
    if auth.uid() is not null and not public.owns_child(target_child) then
        raise exception 'not your child' using errcode = '42501';
    end if;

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
        next_streak := current_streak;
    end if;

    update public.children c
       set streak_days    = next_streak,
           last_active_on = today,
           points         = c.points + greatest(earned_points, 0)
     where c.id = target_child;

    insert into public.daily_progress as dp
        (child_id, day, activities_completed, points_earned, seconds_spent, minutes_spent, modules)
    values
        (target_child, today, 1, greatest(earned_points, 0),
         added_seconds, greatest(spent_minutes, 0::smallint), array[kind])
    on conflict (child_id, day) do update
    set activities_completed = dp.activities_completed + 1,
        points_earned        = dp.points_earned + greatest(earned_points, 0),
        seconds_spent        = dp.seconds_spent + added_seconds,
        minutes_spent        = ceil((dp.seconds_spent + added_seconds) / 60.0)::smallint,
        modules              = (
            select array_agg(distinct m)
              from unnest(dp.modules || array[kind]) as m
        );
end;
$$;

-- The backend calls this as the signed-in parent. Supabase's default privileges
-- already allow that; saying so here means it does not depend on them.
grant execute on function public.touch_child_activity(uuid, activity_kind, integer, smallint)
    to authenticated;

-- ----------------------------------------------------------------------------
--  3. Time without an activity
-- ----------------------------------------------------------------------------
--  Called when the child closes an activity, with how long it was on screen.
--
--  Adds to the day's seconds and nothing else. It does not touch the streak,
--  the points, or `activities_completed` — those are earned by finishing
--  something, and `touch_child_activity` is what records that.
--
--  One call is capped at thirty minutes. The app only counts time in the
--  foreground, but a phone left open on a table is still "foreground", and an
--  honest chart is worth more than a flattering one.

create or replace function public.add_child_time(
    target_child  uuid,
    kind          activity_kind,
    spent_seconds integer
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
    today date := current_date;
    added integer := least(greatest(spent_seconds, 0), 1800);
begin
    if auth.uid() is not null and not public.owns_child(target_child) then
        raise exception 'not your child' using errcode = '42501';
    end if;

    if not exists (select 1 from public.children where id = target_child) then
        raise exception 'unknown child %', target_child;
    end if;

    if added = 0 then
        return;
    end if;

    insert into public.daily_progress as dp
        (child_id, day, activities_completed, points_earned, seconds_spent, minutes_spent, modules)
    values
        (target_child, today, 0, 0, added, ceil(added / 60.0)::smallint, array[kind])
    on conflict (child_id, day) do update
    set seconds_spent = dp.seconds_spent + added,
        minutes_spent = ceil((dp.seconds_spent + added) / 60.0)::smallint,
        modules       = (
            select array_agg(distinct m)
              from unnest(dp.modules || array[kind]) as m
        );
end;
$$;

revoke all on function public.add_child_time(uuid, activity_kind, integer) from public, anon;
grant execute on function public.add_child_time(uuid, activity_kind, integer) to authenticated;

-- ----------------------------------------------------------------------------
--  4. The AI summary
-- ----------------------------------------------------------------------------
--  One row per child: the latest summary, and what it was written from.
--
--  `evidence_hash` is a fingerprint of the figures the summary was based on.
--  If nothing has changed since, the stored summary is still the right one and
--  no model call is made. `generated_at` caps it at one call a day when things
--  have changed — the model provider throttles, and a summary of a child's
--  strengths does not need to move with every attempt.
--
--  The payload holds only what the model wrote. No name goes to the model and
--  none comes back.

create table public.child_insights (
    child_id      uuid        primary key references public.children (id) on delete cascade,
    payload       jsonb       not null,
    evidence_hash text        not null,
    generated_at  timestamptz not null default now()
);

alter table public.child_insights enable row level security;

create policy "child insights read own"
    on public.child_insights for select to authenticated using (owns_child(child_id));
create policy "child insights insert own"
    on public.child_insights for insert to authenticated with check (owns_child(child_id));
create policy "child insights update own"
    on public.child_insights for update to authenticated
    using (owns_child(child_id)) with check (owns_child(child_id));

revoke all on public.child_insights from anon;
grant select, insert, update on public.child_insights to authenticated;
