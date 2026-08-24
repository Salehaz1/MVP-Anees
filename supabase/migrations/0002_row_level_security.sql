-- ============================================================================
--  Anees — Row Level Security
-- ============================================================================
--  Rule, without exception: a parent reaches their own children and nothing
--  else. Every policy below reduces to that one question.
--
--  RLS is the real boundary, not the FastAPI layer. The backend holds a
--  service-role key that bypasses these policies, so any endpoint bug there
--  could otherwise expose every child in the system. Enforcing ownership in the
--  database means a mistake in application code leaks nothing.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  Ownership helpers
-- ----------------------------------------------------------------------------
--  These are `security definer` on purpose. A policy on `writing_errors` that
--  sub-selected `writing_attempts` directly would re-enter that table's own
--  policies, which is both slower and a recursion hazard. Running the lookup as
--  the definer resolves ownership once, cleanly.
--
--  `search_path` is pinned on each one. Without it, a caller could put a
--  malicious `children` table earlier in their own search_path and have a
--  definer-rights function read it instead — the classic security-definer
--  privilege-escalation bug.

create or replace function public.owns_child(target_child uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
        from public.children c
        where c.id = target_child
          and c.parent_id = auth.uid()
    );
$$;

create or replace function public.owns_writing_attempt(target_attempt uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
        from public.writing_attempts a
        join public.children c on c.id = a.child_id
        where a.id = target_attempt
          and c.parent_id = auth.uid()
    );
$$;

create or replace function public.owns_story(target_story uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
        from public.stories s
        join public.children c on c.id = s.child_id
        where s.id = target_story
          and c.parent_id = auth.uid()
    );
$$;

create or replace function public.owns_game_session(target_session uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
    select exists (
        select 1
        from public.game_sessions g
        join public.children c on c.id = g.child_id
        where g.id = target_session
          and c.parent_id = auth.uid()
    );
$$;

-- ----------------------------------------------------------------------------
--  Enable RLS everywhere
-- ----------------------------------------------------------------------------
--  Enabled on every table without exception. A table with RLS off is readable
--  by anyone holding the publishable key, which ships inside the iOS app.

alter table parents                enable row level security;
alter table children               enable row level security;
alter table writing_attempts       enable row level security;
alter table writing_errors         enable row level security;
alter table pronunciation_attempts enable row level security;
alter table handwriting_attempts   enable row level security;
alter table stories                enable row level security;
alter table story_questions        enable row level security;
alter table reading_attempts       enable row level security;
alter table game_sessions          enable row level security;
alter table game_answers           enable row level security;
alter table achievements           enable row level security;
alter table child_achievements     enable row level security;
alter table daily_progress         enable row level security;

-- ----------------------------------------------------------------------------
--  parents
-- ----------------------------------------------------------------------------
--  No insert policy: the row is created by the on-signup trigger in 0003, which
--  runs as definer. A client cannot mint a parent row for an id it does not own,
--  and does not need to.
--  No delete policy: account deletion cascades from auth.users.

create policy "parents read own"
    on parents for select
    to authenticated
    using (id = auth.uid());

create policy "parents update own"
    on parents for update
    to authenticated
    using (id = auth.uid())
    with check (id = auth.uid());

-- ----------------------------------------------------------------------------
--  children
-- ----------------------------------------------------------------------------
--  `with check` on insert is what stops a parent from creating a child under
--  someone else's parent_id. `using` alone would only filter reads.

create policy "children read own"
    on children for select
    to authenticated
    using (parent_id = auth.uid());

create policy "children insert own"
    on children for insert
    to authenticated
    with check (parent_id = auth.uid());

create policy "children update own"
    on children for update
    to authenticated
    using (parent_id = auth.uid())
    with check (parent_id = auth.uid());

create policy "children delete own"
    on children for delete
    to authenticated
    using (parent_id = auth.uid());

-- ----------------------------------------------------------------------------
--  Activity tables keyed directly on child_id
-- ----------------------------------------------------------------------------

create policy "writing attempts read own"
    on writing_attempts for select to authenticated using (owns_child(child_id));
create policy "writing attempts insert own"
    on writing_attempts for insert to authenticated with check (owns_child(child_id));

create policy "pronunciation attempts read own"
    on pronunciation_attempts for select to authenticated using (owns_child(child_id));
create policy "pronunciation attempts insert own"
    on pronunciation_attempts for insert to authenticated with check (owns_child(child_id));

create policy "handwriting attempts read own"
    on handwriting_attempts for select to authenticated using (owns_child(child_id));
create policy "handwriting attempts insert own"
    on handwriting_attempts for insert to authenticated with check (owns_child(child_id));

create policy "reading attempts read own"
    on reading_attempts for select to authenticated using (owns_child(child_id));
create policy "reading attempts insert own"
    on reading_attempts for insert to authenticated with check (owns_child(child_id));

create policy "game sessions read own"
    on game_sessions for select to authenticated using (owns_child(child_id));
create policy "game sessions insert own"
    on game_sessions for insert to authenticated with check (owns_child(child_id));
-- Updatable because a session is opened, then completed.
create policy "game sessions update own"
    on game_sessions for update to authenticated
    using (owns_child(child_id)) with check (owns_child(child_id));

create policy "stories read own"
    on stories for select to authenticated using (owns_child(child_id));
create policy "stories insert own"
    on stories for insert to authenticated with check (owns_child(child_id));
-- Updatable so a child can favourite a story.
create policy "stories update own"
    on stories for update to authenticated
    using (owns_child(child_id)) with check (owns_child(child_id));
create policy "stories delete own"
    on stories for delete to authenticated using (owns_child(child_id));

create policy "daily progress read own"
    on daily_progress for select to authenticated using (owns_child(child_id));
create policy "daily progress insert own"
    on daily_progress for insert to authenticated with check (owns_child(child_id));
create policy "daily progress update own"
    on daily_progress for update to authenticated
    using (owns_child(child_id)) with check (owns_child(child_id));

create policy "child achievements read own"
    on child_achievements for select to authenticated using (owns_child(child_id));
create policy "child achievements insert own"
    on child_achievements for insert to authenticated with check (owns_child(child_id));

-- ----------------------------------------------------------------------------
--  Detail tables, owned transitively through their parent row
-- ----------------------------------------------------------------------------

create policy "writing errors read own"
    on writing_errors for select to authenticated using (owns_writing_attempt(attempt_id));
create policy "writing errors insert own"
    on writing_errors for insert to authenticated with check (owns_writing_attempt(attempt_id));

create policy "story questions read own"
    on story_questions for select to authenticated using (owns_story(story_id));
create policy "story questions insert own"
    on story_questions for insert to authenticated with check (owns_story(story_id));

create policy "game answers read own"
    on game_answers for select to authenticated using (owns_game_session(session_id));
create policy "game answers insert own"
    on game_answers for insert to authenticated with check (owns_game_session(session_id));

-- ----------------------------------------------------------------------------
--  achievements — shared catalogue
-- ----------------------------------------------------------------------------
--  Readable by any signed-in user; writable by nobody through the API. New
--  achievements ship as migrations, not as user data, so there is deliberately
--  no insert/update/delete policy.

create policy "achievements readable when signed in"
    on achievements for select
    to authenticated
    using (true);

-- ----------------------------------------------------------------------------
--  Grants
-- ----------------------------------------------------------------------------
--  RLS filters rows; grants decide who may attempt the statement at all. Both
--  are needed — RLS on a table the `anon` role can still SELECT from returns
--  zero rows, but a missing policy on a granted table returns everything.
--
--  `anon` is the role the publishable key maps to before sign-in. Nothing in
--  Anees is public, so it gets nothing.

revoke all on all tables in schema public from anon;
revoke all on all functions in schema public from anon;

grant select, insert, update, delete on
    children, writing_attempts, writing_errors, pronunciation_attempts,
    handwriting_attempts, stories, story_questions, reading_attempts,
    game_sessions, game_answers, child_achievements, daily_progress
    to authenticated;

grant select, update on parents to authenticated;
grant select on achievements to authenticated;
