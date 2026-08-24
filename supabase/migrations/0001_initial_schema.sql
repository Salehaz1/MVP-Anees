-- ============================================================================
--  Anees — initial schema
-- ============================================================================
--  Every table here is owned, directly or transitively, by a row in `parents`,
--  which is itself keyed to `auth.users`. That single ownership chain is what
--  makes the RLS policies in 0002 uniform and auditable: there is exactly one
--  question to answer for any row — "does this belong to a child of the calling
--  parent?"
--
--  Apply with:  supabase db push
--  or paste into the Supabase SQL editor in file order.
-- ============================================================================

-- gen_random_uuid()
create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
--  Types
-- ----------------------------------------------------------------------------

-- Modelled as an enum rather than the `learning_levels` lookup table the build
-- spec suggests. There are exactly three levels, they are static, and they are
-- already an enum in Swift (`LearningLevel`). A lookup table would add a join to
-- every child query to store three rows that never change, and would let the
-- database hold a level the app cannot represent. The spec's own rule — "do not
-- create unnecessary tables" — points the same way.
create type learning_level as enum ('beginner', 'intermediate', 'advanced');

-- Which module produced an activity record. Used by daily_progress and the
-- parent dashboard to group work without a join per module table.
create type activity_kind as enum (
    'reading', 'writing', 'pronunciation', 'handwriting', 'game', 'story'
);

-- ----------------------------------------------------------------------------
--  Parents and children
-- ----------------------------------------------------------------------------

-- One row per authenticated account. The primary key *is* the auth user id, so
-- `auth.uid()` can be compared directly in policies with no indirection.
create table parents (
    id         uuid primary key references auth.users (id) on delete cascade,
    name       text        not null check (length(btrim(name)) between 2 and 120),
    email      text        not null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create table children (
    id             uuid           primary key default gen_random_uuid(),
    parent_id      uuid           not null references parents (id) on delete cascade,
    name           text           not null check (length(btrim(name)) between 2 and 120),
    -- The AI prompts across the Python services are written for 6-11
    -- (see AneesWordGame(age_range:)), so content outside this range would be
    -- untuned. Mirrors NewChildDraft.ageRange in the iOS app.
    age            smallint       not null check (age between 6 and 11),
    avatar         text           not null default 'owl',
    level          learning_level not null default 'beginner',
    points         integer        not null default 0 check (points >= 0),
    streak_days    integer        not null default 0 check (streak_days >= 0),
    level_progress numeric(3, 2)  not null default 0 check (level_progress between 0 and 1),
    -- Drives streak calculation; a date, not a timestamp, because a streak is
    -- counted in calendar days.
    last_active_on date,
    created_at     timestamptz    not null default now(),
    updated_at     timestamptz    not null default now()
);

create index children_parent_id_idx on children (parent_id);

-- ----------------------------------------------------------------------------
--  مصحح الكتابة — writing corrector
-- ----------------------------------------------------------------------------
--  Shape follows what src/spell_checker.py already returns:
--  (overall_feedback, [{wrong, correct, explanation}]).

create table writing_attempts (
    id               uuid        primary key default gen_random_uuid(),
    child_id         uuid        not null references children (id) on delete cascade,
    original_text    text        not null check (length(original_text) between 1 and 2000),
    corrected_text   text        not null,
    overall_feedback text,
    score            smallint    not null check (score between 0 and 100),
    created_at       timestamptz not null default now()
);

create index writing_attempts_child_idx on writing_attempts (child_id, created_at desc);

create table writing_errors (
    id          uuid    primary key default gen_random_uuid(),
    attempt_id  uuid    not null references writing_attempts (id) on delete cascade,
    wrong       text    not null,
    correct     text    not null,
    explanation text,
    -- Preserves the order the corrector reported errors in, which follows the
    -- order of the words in the sentence.
    position    smallint not null default 0,
    -- The corrector already filters these out; the constraint stops a future
    -- caller from writing a no-op "correction" that would confuse a child.
    constraint writing_errors_actually_differ check (btrim(wrong) <> btrim(correct))
);

create index writing_errors_attempt_idx on writing_errors (attempt_id, position);

-- ----------------------------------------------------------------------------
--  محسن النطق — pronunciation
-- ----------------------------------------------------------------------------
--  Shape follows notebooks/improve_pronounciation.ipynb: a wav2vec2 classifier
--  over 28 letters plus "Unknown", scored against a calibrated threshold.

create table pronunciation_attempts (
    id                 uuid          primary key default gen_random_uuid(),
    child_id           uuid          not null references children (id) on delete cascade,
    target_letter      text          not null check (length(target_letter) between 1 and 8),
    predicted_letter   text,
    confidence         numeric(5, 2) check (confidence between 0 and 100),
    -- Probability the model assigned to the *target* specifically, which is what
    -- the pass/fail threshold is applied to — not the top-1 confidence.
    target_probability numeric(5, 2) check (target_probability between 0 and 100),
    score              smallint      not null check (score between 0 and 100),
    is_correct         boolean       not null,
    -- Supabase Storage object path. The recording itself never lands in Postgres.
    audio_path         text,
    created_at         timestamptz   not null default now()
);

create index pronunciation_attempts_child_idx
    on pronunciation_attempts (child_id, created_at desc);
create index pronunciation_attempts_letter_idx
    on pronunciation_attempts (child_id, target_letter);

-- ----------------------------------------------------------------------------
--  مقيم الخط — handwriting
-- ----------------------------------------------------------------------------
--  Shape follows Handwriting Enhancer/evaluator.py: evaluate_handwriting()
--  returns a score, a grade, and per-metric detail.

create table handwriting_attempts (
    id            uuid        primary key default gen_random_uuid(),
    child_id      uuid        not null references children (id) on delete cascade,
    target_letter text        not null,
    score         smallint    not null check (score between 0 and 100),
    grade         text,
    -- Per-metric detail (shape similarity, alignment, spacing, baseline).
    -- jsonb rather than columns because the evaluator's metric set is still
    -- changing and a schema migration per metric is not worth it.
    metrics       jsonb       not null default '{}'::jsonb,
    image_path    text,
    created_at    timestamptz not null default now()
);

create index handwriting_attempts_child_idx
    on handwriting_attempts (child_id, created_at desc);

-- ----------------------------------------------------------------------------
--  اصنع قصتك / رفيق القراءة — stories and reading
-- ----------------------------------------------------------------------------

create table stories (
    id          uuid        primary key default gen_random_uuid(),
    child_id    uuid        not null references children (id) on delete cascade,
    title       text,
    content     text        not null,
    -- One of the eight topics in StoryGenerator.topic_queries.
    topic       text,
    -- The protagonist the child picked.
    character   text,
    level       learning_level not null default 'beginner',
    -- Word glossary from StoryGenerator.explain_words(): [{word, meaning}].
    vocabulary  jsonb       not null default '[]'::jsonb,
    is_favorite boolean     not null default false,
    created_at  timestamptz not null default now()
);

create index stories_child_idx on stories (child_id, created_at desc);
create index stories_favorite_idx on stories (child_id) where is_favorite;

create table story_questions (
    id             uuid     primary key default gen_random_uuid(),
    story_id       uuid     not null references stories (id) on delete cascade,
    question       text     not null,
    correct_answer text     not null,
    -- StoryGenerator.generate_QA() returns exactly three distractors.
    wrong_answers  text[]   not null check (array_length(wrong_answers, 1) = 3),
    position       smallint not null default 0
);

create index story_questions_story_idx on story_questions (story_id, position);

-- One row per reading session. Aggregate progress is the `reading_progress`
-- view in 0003 rather than a second table, so the two can never disagree.
create table reading_attempts (
    id                uuid        primary key default gen_random_uuid(),
    child_id          uuid        not null references children (id) on delete cascade,
    story_id          uuid        references stories (id) on delete set null,
    questions_total   smallint    not null default 0 check (questions_total >= 0),
    questions_correct smallint    not null default 0 check (questions_correct >= 0),
    score             smallint     not null check (score between 0 and 100),
    duration_seconds  integer     check (duration_seconds >= 0),
    completed_at      timestamptz not null default now(),
    constraint reading_correct_not_over_total
        check (questions_correct <= questions_total)
);

create index reading_attempts_child_idx on reading_attempts (child_id, completed_at desc);

-- ----------------------------------------------------------------------------
--  لعبة الكلمات — word game
-- ----------------------------------------------------------------------------

create table game_sessions (
    id                uuid        primary key default gen_random_uuid(),
    child_id          uuid        not null references children (id) on delete cascade,
    questions_total   smallint    not null default 0 check (questions_total >= 0),
    questions_correct smallint    not null default 0 check (questions_correct >= 0),
    score             smallint    not null default 0 check (score >= 0),
    duration_seconds  integer     check (duration_seconds >= 0),
    started_at        timestamptz not null default now(),
    completed_at      timestamptz,
    constraint game_correct_not_over_total
        check (questions_correct <= questions_total)
);

create index game_sessions_child_idx on game_sessions (child_id, started_at desc);

create table game_answers (
    id              uuid     primary key default gen_random_uuid(),
    session_id      uuid     not null references game_sessions (id) on delete cascade,
    word            text     not null,
    question        text     not null,
    correct_answer  text     not null,
    selected_answer text,
    is_correct      boolean  not null,
    position        smallint not null default 0
);

create index game_answers_session_idx on game_answers (session_id, position);

-- ----------------------------------------------------------------------------
--  Achievements
-- ----------------------------------------------------------------------------

-- Catalogue. Readable by every signed-in user, writable by nobody through the
-- API — new achievements ship as migrations, not as user data.
create table achievements (
    code        text        primary key,
    title       text        not null,
    description text        not null,
    icon        text        not null,
    -- Rule the backend evaluates, e.g. {"kind":"streak","days":7}.
    criteria    jsonb       not null default '{}'::jsonb,
    points      integer     not null default 0 check (points >= 0),
    position    smallint    not null default 0,
    created_at  timestamptz not null default now()
);

create table child_achievements (
    child_id         uuid        not null references children (id) on delete cascade,
    achievement_code text        not null references achievements (code) on delete cascade,
    earned_at        timestamptz not null default now(),
    primary key (child_id, achievement_code)
);

create index child_achievements_child_idx on child_achievements (child_id, earned_at desc);

-- ----------------------------------------------------------------------------
--  Daily rollup
-- ----------------------------------------------------------------------------

-- One row per child per calendar day. Exists so the streak and the parent
-- dashboard's weekly chart are a single indexed read instead of a union across
-- six activity tables.
create table daily_progress (
    child_id             uuid     not null references children (id) on delete cascade,
    day                  date     not null,
    activities_completed smallint not null default 0 check (activities_completed >= 0),
    points_earned        integer  not null default 0 check (points_earned >= 0),
    minutes_spent        smallint not null default 0 check (minutes_spent >= 0),
    -- Which modules were touched, so the chart can break a day down without
    -- querying every activity table.
    modules              activity_kind[] not null default '{}',
    primary key (child_id, day)
);

create index daily_progress_child_day_idx on daily_progress (child_id, day desc);
