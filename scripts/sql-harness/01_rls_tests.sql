-- ============================================================================
--  RLS verification
-- ============================================================================
--  Asserts the one rule the whole policy set exists to enforce: a parent reaches
--  their own children and nothing else. Any failure raises and aborts.
--
--  Run via ./scripts/verify-sql.sh
-- ============================================================================

\set ON_ERROR_STOP on

-- ----------------------------------------------------------------------------
--  Fixtures, created as superuser so RLS does not interfere with setup
-- ----------------------------------------------------------------------------

insert into auth.users (id, email, raw_user_meta_data) values
    ('11111111-1111-1111-1111-111111111111', 'huda@anees.app',  '{"name":"أم هدى"}'),
    ('22222222-2222-2222-2222-222222222222', 'faisal@anees.app', '{"name":"أبو فيصل"}');

insert into children (id, parent_id, name, age, avatar, level) values
    ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 'هدى', 8, 'cat',    'intermediate'),
    ('bbbbbbbb-0000-0000-0000-000000000002', '22222222-2222-2222-2222-222222222222', 'فيصل', 7, 'lion',  'beginner');

insert into writing_attempts (id, child_id, original_text, corrected_text, score) values
    ('cccccccc-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'ذهب محمد الى المدرسه', 'ذهب محمد إلى المدرسة', 85),
    ('cccccccc-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000002', 'اكلت التفاحه', 'أكلت التفاحة', 70);

insert into writing_errors (attempt_id, wrong, correct, explanation, position) values
    ('cccccccc-0000-0000-0000-000000000001', 'الى', 'إلى', 'تكتب بهمزة تحت الألف', 0),
    ('cccccccc-0000-0000-0000-000000000002', 'اكلت', 'أكلت', 'همزة قطع', 0);

insert into stories (id, child_id, content, topic) values
    ('dddddddd-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'قصة هدى', 'الصدق'),
    ('dddddddd-0000-0000-0000-000000000002', 'bbbbbbbb-0000-0000-0000-000000000002', 'قصة فيصل', 'التعاون');

insert into story_questions (story_id, question, correct_answer, wrong_answers) values
    ('dddddddd-0000-0000-0000-000000000001', 'من بطل القصة؟', 'هدى', array['علي','سارة','خالد']),
    ('dddddddd-0000-0000-0000-000000000002', 'من بطل القصة؟', 'فيصل', array['علي','سارة','خالد']);

-- ----------------------------------------------------------------------------
--  The signup trigger must have provisioned both parent rows
-- ----------------------------------------------------------------------------

do $$
declare n int;
begin
    select count(*) into n from parents;
    assert n = 2, format('signup trigger should create 2 parents, found %s', n);

    select count(*) into n from parents
     where id = '11111111-1111-1111-1111-111111111111' and name = 'أم هدى';
    assert n = 1, 'parent name should come from raw_user_meta_data';

    raise notice 'pass  signup trigger provisions parents from auth metadata';
end $$;

-- ----------------------------------------------------------------------------
--  A parent sees only their own rows
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare n int; label text;
begin
    select count(*) into n from children;
    assert n = 1, format('children: expected 1, saw %s', n);

    select name into label from children;
    assert label = 'هدى', format('children: wrong row visible (%s)', label);

    select count(*) into n from parents;
    assert n = 1, format('parents: expected 1, saw %s', n);

    select count(*) into n from writing_attempts;
    assert n = 1, format('writing_attempts: expected 1, saw %s', n);

    select count(*) into n from writing_errors;
    assert n = 1, format('writing_errors: expected 1, saw %s — detail table leaks across parents', n);

    select count(*) into n from stories;
    assert n = 1, format('stories: expected 1, saw %s', n);

    select count(*) into n from story_questions;
    assert n = 1, format('story_questions: expected 1, saw %s — detail table leaks across parents', n);

    raise notice 'pass  parent A sees only their own rows across all tables';
end $$;
commit;

-- ----------------------------------------------------------------------------
--  The other parent sees the mirror image
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', true);

do $$
declare label text;
begin
    select name into label from children;
    assert label = 'فيصل', format('parent B sees wrong child (%s)', label);
    raise notice 'pass  parent B sees only their own child';
end $$;
commit;

-- ----------------------------------------------------------------------------
--  A parent cannot create a child under someone else's account
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
begin
    begin
        insert into children (parent_id, name, age)
        values ('22222222-2222-2222-2222-222222222222', 'دخيل', 8);
        assert false, 'FAIL: inserted a child under another parent — with check is missing';
    exception when insufficient_privilege then
        raise notice 'pass  cannot insert a child under another parent';
    end;
end $$;
commit;

-- ----------------------------------------------------------------------------
--  A parent cannot write activity data against someone else's child
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
begin
    begin
        insert into writing_attempts (child_id, original_text, corrected_text, score)
        values ('bbbbbbbb-0000-0000-0000-000000000002', 'نص', 'نص', 50);
        assert false, 'FAIL: wrote an attempt against another parent''s child';
    exception when insufficient_privilege then
        raise notice 'pass  cannot write activity data for another parent''s child';
    end;

    begin
        insert into story_questions (story_id, question, correct_answer, wrong_answers)
        values ('dddddddd-0000-0000-0000-000000000002', 'س', 'ج', array['a','b','c']);
        assert false, 'FAIL: wrote a question onto another parent''s story';
    exception when insufficient_privilege then
        raise notice 'pass  cannot write detail rows onto another parent''s record';
    end;
end $$;
commit;

-- ----------------------------------------------------------------------------
--  A parent cannot reassign their child to another account
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
begin
    begin
        update children
        set parent_id = '22222222-2222-2222-2222-222222222222'
        where id = 'aaaaaaaa-0000-0000-0000-000000000001';
        assert false, 'FAIL: reassigned a child to another parent';
    exception when insufficient_privilege then
        raise notice 'pass  cannot reassign a child to another parent';
    end;
end $$;
commit;

-- ----------------------------------------------------------------------------
--  Signed-out callers see nothing
-- ----------------------------------------------------------------------------
--  anon is the role the publishable key maps to before sign-in, and that key
--  ships inside the iOS app.

begin;
set local role anon;

do $$
begin
    begin
        perform count(*) from children;
        assert false, 'FAIL: anon can read children';
    exception when insufficient_privilege then
        raise notice 'pass  anon cannot read children';
    end;

    begin
        perform count(*) from parents;
        assert false, 'FAIL: anon can read parents';
    exception when insufficient_privilege then
        raise notice 'pass  anon cannot read parents';
    end;
end $$;
commit;

-- ----------------------------------------------------------------------------
--  Views must not bypass RLS
-- ----------------------------------------------------------------------------
--  A view without security_invoker runs as its owner and hands out every row.

insert into reading_attempts (child_id, questions_total, questions_correct, score) values
    ('aaaaaaaa-0000-0000-0000-000000000001', 5, 4, 80),
    ('bbbbbbbb-0000-0000-0000-000000000002', 5, 3, 60);

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare n int;
begin
    select count(*) into n from reading_progress;
    assert n = 1, format('reading_progress leaks: expected 1 row, saw %s', n);

    select count(*) into n from child_progress;
    assert n = 1, format('child_progress leaks: expected 1 row, saw %s', n);

    select count(*) into n from common_writing_errors;
    assert n = 1, format('common_writing_errors leaks: expected 1 row, saw %s', n);

    raise notice 'pass  all three views respect RLS (security_invoker)';
end $$;
commit;

-- ----------------------------------------------------------------------------
--  Achievements are a shared read-only catalogue
-- ----------------------------------------------------------------------------

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare n int;
begin
    select count(*) into n from achievements;
    assert n = 10, format('achievements: expected 10 seeded, saw %s', n);

    begin
        insert into achievements (code, title, description, icon)
        values ('forged', 'مزيف', 'x', '💀');
        assert false, 'FAIL: a client can write to the achievement catalogue';
    exception when insufficient_privilege then
        raise notice 'pass  achievements readable but not writable by clients';
    end;
end $$;
commit;

-- ----------------------------------------------------------------------------
--  Constraints
-- ----------------------------------------------------------------------------

do $$
begin
    begin
        insert into children (parent_id, name, age)
        values ('11111111-1111-1111-1111-111111111111', 'صغير', 4);
        assert false, 'FAIL: accepted an age below the supported range';
    exception when check_violation then
        raise notice 'pass  age is constrained to the 6-11 content range';
    end;

    begin
        insert into writing_errors (attempt_id, wrong, correct)
        values ('cccccccc-0000-0000-0000-000000000001', 'كلمة', 'كلمة');
        assert false, 'FAIL: accepted a no-op correction';
    exception when check_violation then
        raise notice 'pass  a correction identical to the original is rejected';
    end;

    begin
        insert into story_questions (story_id, question, correct_answer, wrong_answers)
        values ('dddddddd-0000-0000-0000-000000000001', 'س', 'ج', array['a','b']);
        assert false, 'FAIL: accepted a question without three distractors';
    exception when check_violation then
        raise notice 'pass  questions require exactly three distractors';
    end;

    begin
        insert into reading_attempts (child_id, questions_total, questions_correct, score)
        values ('aaaaaaaa-0000-0000-0000-000000000001', 3, 5, 90);
        assert false, 'FAIL: accepted more correct answers than questions';
    exception when check_violation then
        raise notice 'pass  correct answers cannot exceed the question count';
    end;
end $$;

-- ----------------------------------------------------------------------------
--  Streak logic
-- ----------------------------------------------------------------------------

do $$
declare
    child uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
    streak int;
    day_count int;
    earned int;
begin
    -- First ever activity starts the streak at 1.
    perform touch_child_activity(child, 'writing', 10, 5::smallint);
    select streak_days, points into streak, earned from children where id = child;
    assert streak = 1, format('first activity should start streak at 1, got %s', streak);
    assert earned = 10, format('points should accrue, got %s', earned);

    -- A second activity the same day must not advance the streak.
    perform touch_child_activity(child, 'reading', 5, 3::smallint);
    select streak_days into streak from children where id = child;
    assert streak = 1, format('same-day activity should not advance streak, got %s', streak);

    select activities_completed into day_count
      from daily_progress where child_id = child and day = current_date;
    assert day_count = 2, format('both activities should roll up into one day, got %s', day_count);

    -- Backdate to yesterday: the next activity should extend to 2.
    update children set last_active_on = current_date - 1 where id = child;
    perform touch_child_activity(child, 'game', 0, 0::smallint);
    select streak_days into streak from children where id = child;
    assert streak = 2, format('consecutive day should extend streak to 2, got %s', streak);

    -- A gap resets to 1.
    update children set last_active_on = current_date - 5 where id = child;
    perform touch_child_activity(child, 'story', 0, 0::smallint);
    select streak_days into streak from children where id = child;
    assert streak = 1, format('a gap should reset the streak to 1, got %s', streak);

    raise notice 'pass  streak extends on consecutive days and resets after a gap';
end $$;

do $$
declare mods activity_kind[];
begin
    select modules into mods
      from daily_progress
     where child_id = 'aaaaaaaa-0000-0000-0000-000000000001' and day = current_date;
    assert array_length(mods, 1) = 4,
        format('expected 4 distinct modules recorded, got %s', array_length(mods, 1));
    raise notice 'pass  daily rollup records distinct modules without duplicates';
end $$;

-- ----------------------------------------------------------------------------
--  Cascade behaviour
-- ----------------------------------------------------------------------------

do $$
declare n int;
begin
    delete from auth.users where id = '22222222-2222-2222-2222-222222222222';

    select count(*) into n from parents where id = '22222222-2222-2222-2222-222222222222';
    assert n = 0, 'deleting the auth user should remove the parent';

    select count(*) into n from children where id = 'bbbbbbbb-0000-0000-0000-000000000002';
    assert n = 0, 'deleting the parent should remove their children';

    select count(*) into n from writing_attempts where child_id = 'bbbbbbbb-0000-0000-0000-000000000002';
    assert n = 0, 'deleting a child should remove their attempts';

    select count(*) into n from writing_errors;
    assert n = 1, format('orphaned detail rows remain: %s', n);

    raise notice 'pass  account deletion cascades cleanly through every table';
end $$;

-- ----------------------------------------------------------------------------
--  Shared word-game question bank
-- ----------------------------------------------------------------------------
--  Reference content, not child data: readable by any signed-in user, written
--  only by the service role.

insert into word_game_questions (word, meaning, question, correct_answer, wrong_answers)
values ('شجاع', 'قوي القلب', 'ما معنى كلمة تصف من لا يخاف؟', 'شجاع',
        array['خائف', 'حزين', 'غاضب']);

begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare n int;
begin
    select count(*) into n from word_game_questions;
    assert n = 1, format('question bank should be readable, saw %s', n);

    begin
        insert into word_game_questions (word, meaning, question, correct_answer, wrong_answers)
        values ('x', 'y', 'z', 'a', array['b','c','d']);
        assert false, 'FAIL: a client can write to the shared question bank';
    exception when insufficient_privilege then
        raise notice 'pass  question bank readable but not writable by clients';
    end;
end $$;
commit;

do $$
begin
    begin
        insert into word_game_questions (word, meaning, question, correct_answer, wrong_answers)
        values ('كريم', 'جواد', 'س؟', 'كريم', array['بخيل', 'قاسٍ']);
        assert false, 'FAIL: accepted a question without three distractors';
    exception when check_violation then
        raise notice 'pass  question bank requires exactly three distractors';
    end;

    begin
        insert into word_game_questions (word, meaning, question, correct_answer, wrong_answers)
        values ('شجاع', 'قوي القلب', 'ما معنى كلمة تصف من لا يخاف؟', 'شجاع',
                array['خائف', 'حزين', 'غاضب']);
        assert false, 'FAIL: accepted a duplicate phrasing for the same word';
    exception when unique_violation then
        raise notice 'pass  the same phrasing is not stored twice for a word';
    end;
end $$;

-- ----------------------------------------------------------------------------
--  child_progress covers every achievement criterion
-- ----------------------------------------------------------------------------

do $$
declare
    missing text[];
    required text[] := array[
        'streak_days', 'stories_created', 'reading_sessions',
        'writing_average', 'pronunciation_average', 'handwriting_average',
        'best_game_accuracy', 'activities_completed'
    ];
    -- Named `wanted` rather than `column_name`: a plpgsql variable of that name
    -- shadows information_schema.columns.column_name and the comparison becomes
    -- ambiguous. Same shape as the `points` collision fixed in Phase 5.
    wanted text;
begin
    missing := '{}';
    foreach wanted in array required loop
        if not exists (
            select 1 from information_schema.columns c
             where c.table_name = 'child_progress' and c.column_name = wanted
        ) then
            missing := missing || wanted;
        end if;
    end loop;

    assert array_length(missing, 1) is null,
        format('child_progress is missing: %s', missing);

    raise notice 'pass  child_progress exposes every achievement criterion';
end $$;

do $$
declare
    child uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
    best int;
begin
    insert into game_sessions (child_id, questions_total, questions_correct, score, completed_at)
    values (child, 10, 9, 90, now()),
           (child, 10, 4, 40, now());

    select best_game_accuracy into best from child_progress where child_id = child;
    -- Best, not average: an achievement for reaching 90% once must not get
    -- harder the more a child plays.
    assert best = 90, format('expected best accuracy 90, got %s', best);

    raise notice 'pass  best_game_accuracy takes the maximum, not the mean';
end $$;

-- ----------------------------------------------------------------------------
--  لوحة التقدم — migration 0006
-- ----------------------------------------------------------------------------

-- Every child has a number, no two share one, and it cannot be changed.
do $$
declare n int; distinct_n int; first_number bigint;
begin
    select count(*), count(distinct child_number), min(child_number)
      into n, distinct_n, first_number from children;
    assert n = distinct_n, 'two children share a child_number';
    assert first_number >= 1001, format('numbers should start at 1001, saw %s', first_number);

    begin
        update children set child_number = 7 where id = 'aaaaaaaa-0000-0000-0000-000000000001';
        raise exception 'child_number was changed';
    exception when generated_always then
        null;
    end;

    raise notice 'pass  every child has a unique number that cannot be edited';
end $$;

-- A number is never handed out twice, even after the child holding it is gone.
do $$
declare
    parent uuid := '11111111-1111-1111-1111-111111111111';
    gone bigint; next_number bigint; removed uuid;
begin
    insert into children (parent_id, name, age) values (parent, 'مؤقت', 7)
        returning id, child_number into removed, gone;
    insert into daily_progress (child_id, day, seconds_spent) values (removed, current_date, 90);
    insert into child_insights (child_id, payload, evidence_hash) values (removed, '{}', 'x');

    delete from children where id = removed;

    assert not exists (select 1 from daily_progress where child_id = removed),
        'a deleted child left daily_progress rows behind';
    assert not exists (select 1 from child_insights where child_id = removed),
        'a deleted child left a stored summary behind';

    insert into children (parent_id, name, age) values (parent, 'جديد', 7)
        returning id, child_number into removed, next_number;
    assert next_number > gone,
        format('number %s was reused after a delete (next was %s)', gone, next_number);
    delete from children where id = removed;

    raise notice 'pass  deleting a child removes their stats and retires their number';
end $$;

-- Measured time: adds seconds to the day, and nothing else.
-- As the service role: since 0010 only the backend may call these functions
-- (a parent's token is refused — checked in the next block).
begin;
set local role service_role;

do $$
declare
    child uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
    before_points int; after_points int; before_streak int; after_streak int;
    secs int; mins int; done int; kinds activity_kind[];
    -- Earlier checks in this file have already put time on today's row.
    base_secs int; base_done int;
begin
    select points, streak_days into before_points, before_streak from children where id = child;
    select coalesce(max(seconds_spent), 0), coalesce(max(activities_completed), 0)
      into base_secs, base_done
      from daily_progress where child_id = child and day = current_date;

    perform add_child_time(child, 'pronunciation', 40);
    perform add_child_time(child, 'pronunciation', 50);

    select seconds_spent, minutes_spent, activities_completed, modules
      into secs, mins, done, kinds
      from daily_progress where child_id = child and day = current_date;
    assert secs = base_secs + 90, format('expected 90 more seconds, got %s', secs - base_secs);
    assert mins = ceil(secs / 60.0), format('minutes should be the seconds rounded up, got %s', mins);
    assert done = base_done, 'time alone must not count as a completed activity';
    assert (select count(*) from unnest(kinds) k where k = 'pronunciation') = 1,
        'the activity should be listed once';

    select points, streak_days into after_points, after_streak from children where id = child;
    assert after_points = before_points, 'time alone must not add points';
    assert after_streak = before_streak, 'time alone must not move the streak';

    -- A phone left open: one call counts for thirty minutes at most.
    perform add_child_time(child, 'game', 99999);
    select seconds_spent into secs from daily_progress where child_id = child and day = current_date;
    assert secs = base_secs + 90 + 1800,
        format('a single call should cap at 1800 seconds, added %s', secs - base_secs - 90);

    -- Completing an activity still counts, and keeps the seconds it found.
    perform touch_child_activity(child, 'writing', 10);
    select seconds_spent, activities_completed into secs, done
      from daily_progress where child_id = child and day = current_date;
    assert secs = base_secs + 90 + 1800 and done = base_done + 1,
        'touch_child_activity should add an activity and no time';

    raise notice 'pass  measured time is per child, capped, and earns nothing by itself';
end $$;
rollback;

-- A parent's token reaches neither function — not for another family's child,
-- and since 0010 not for their own either: points and time are the backend's
-- to award.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare
    child uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
    other uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
begin
    begin
        perform add_child_time(other, 'reading', 60);
        raise exception 'time was added to another parent''s child';
    exception when insufficient_privilege then
        null;
    end;

    begin
        perform touch_child_activity(other, 'reading', 50);
        raise exception 'points were added to another parent''s child';
    exception when insufficient_privilege then
        null;
    end;

    begin
        perform touch_child_activity(child, 'game', 1000000);
        raise exception 'a parent awarded their own child points directly';
    exception when insufficient_privilege then
        null;
    end;

    begin
        perform add_child_time(child, 'game', 600);
        raise exception 'a parent added time to their own child directly';
    exception when insufficient_privilege then
        null;
    end;

    raise notice 'pass  a parent''s token cannot add points or time, even to their own child';
end $$;
rollback;

-- The stored summary: a parent reaches their own child's and no one else's.
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', true);

do $$
declare n int;
begin
    insert into child_insights (child_id, payload, evidence_hash)
    values ('aaaaaaaa-0000-0000-0000-000000000001', '{"child_strengths":["أحسنت"]}', 'h1');

    begin
        insert into child_insights (child_id, payload, evidence_hash)
        values ('bbbbbbbb-0000-0000-0000-000000000002', '{}', 'h2');
        raise exception 'a summary was written for another parent''s child';
    exception when insufficient_privilege then
        null;
    end;

    select count(*) into n from child_insights;
    assert n = 1, format('expected to see 1 stored summary, saw %s', n);

    raise notice 'pass  a stored summary is readable and writable only by the child''s parent';
end $$;
rollback;

\echo ''
\echo 'PASS — all RLS, constraint, and trigger checks passed.'
