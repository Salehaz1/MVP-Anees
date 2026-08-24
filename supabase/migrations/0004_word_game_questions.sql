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
