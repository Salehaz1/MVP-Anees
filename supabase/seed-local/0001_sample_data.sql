-- ============================================================================
--  Anees — local sample data (LOCAL DEVELOPMENT ONLY)
-- ============================================================================
--  Applied by `supabase start` / `supabase db reset` (see [db.seed] in
--  supabase/config.toml) after supabase/seed/*.sql. Never apply this to the
--  cloud project: it creates a sign-in account with a published password.
--  It lives outside supabase/seed/ for exactly that reason — that folder is
--  also applied to the cloud project and to scripts/verify-sql.sh's stub.
--
--  Sign in (Simulator or device, Debug build with APP_ENV = local):
--      email:     sara@anees.test
--      password:  AneesLocal-2026
--
--  What it covers — enough for every screen to render with real content:
--      • parent account سارة with two child profiles (child selection)
--      • ليان (7, beginner) — the full set: home stats, library with a
--        favourite, achievements, parent dashboard with a 7-day chart,
--        common writing errors, and history in all six activities
--      • يوسف (9, intermediate) — a second, longer streak to compare
--      • word_game_questions — a warm cache of quiz words from
--        datasets/Anees_Curated_Word_Bank.csv, so لعبة الكلمات starts instantly
--
--  Dates are relative to current_date so the weekly chart and streaks always
--  look current, whenever the database is reset. Fixed UUIDs keep the file
--  re-runnable (on conflict do nothing) and easy to reference while debugging.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  Parent account: سارة
-- ----------------------------------------------------------------------------
--  Inserted into auth.users directly; the on_auth_user_created trigger
--  (0003_functions_triggers.sql) creates the matching `parents` row from
--  raw_user_meta_data.name — the same path a real sign-up takes.
--
--  GoTrue reads the *_token / *_change columns as non-null strings and fails
--  sign-in on NULL, so they are set to '' explicitly.

insert into auth.users (
    instance_id, id, aud, role, email, encrypted_password,
    email_confirmed_at, last_sign_in_at,
    raw_app_meta_data, raw_user_meta_data,
    created_at, updated_at,
    confirmation_token, recovery_token, email_change_token_new, email_change,
    email_change_token_current, phone_change, phone_change_token, reauthentication_token
) values (
    '00000000-0000-0000-0000-000000000000',
    '5a5a0000-0000-4000-8000-000000000001',
    'authenticated', 'authenticated',
    'sara@anees.test',
    extensions.crypt('AneesLocal-2026', extensions.gen_salt('bf')),
    now(), now(),
    '{"provider": "email", "providers": ["email"]}',
    '{"name": "سارة"}',
    now() - interval '14 days', now(),
    '', '', '', '', '', '', '', ''
) on conflict (id) do nothing;

insert into auth.identities (
    id, user_id, provider_id, provider, identity_data,
    last_sign_in_at, created_at, updated_at
) values (
    '5a5a0000-0000-4000-8000-0000000000a1',
    '5a5a0000-0000-4000-8000-000000000001',
    '5a5a0000-0000-4000-8000-000000000001',
    'email',
    jsonb_build_object(
        'sub', '5a5a0000-0000-4000-8000-000000000001',
        'email', 'sara@anees.test',
        'email_verified', true
    ),
    now(), now() - interval '14 days', now()
) on conflict do nothing;

-- ----------------------------------------------------------------------------
--  Children
-- ----------------------------------------------------------------------------
--  `points` is recomputed at the end of this file from daily_progress and the
--  earned achievements, so the home screen and the dashboard agree.

insert into children (id, parent_id, name, age, avatar, level, streak_days, level_progress, last_active_on, created_at) values
    ('5a5a0000-0000-4000-8000-0000000000c1', '5a5a0000-0000-4000-8000-000000000001',
     'ليان', 7, 'rabbit', 'beginner',      5,  0.45, current_date, now() - interval '13 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', '5a5a0000-0000-4000-8000-000000000001',
     'يوسف', 9, 'lion',   'intermediate', 12, 0.70, current_date, now() - interval '13 days')
on conflict (id) do nothing;

-- ----------------------------------------------------------------------------
--  اصنع قصتك / مكتبتي — stories, their glossary, and comprehension questions
-- ----------------------------------------------------------------------------
--  Topics are the eight values /stories/topics serves (app/prompts/reading.py)
--  and characters come from the CHARACTERS allowlist (story_service.py), so the
--  library's topic filter shows the same names the app offers when creating.
--  vocabulary is [{word, meaning}] — the shape VocabularyItem decodes.

insert into stories (id, child_id, title, content, topic, character, level, vocabulary, is_favorite, created_at) values
    ('5a5a0000-0000-4000-8000-000000000501', '5a5a0000-0000-4000-8000-0000000000c1',
     'الأرنب والجزرة الكبيرة',
     'في صباحٍ مشمسٍ، وجدَ الأرنبُ نونو جزرةً كبيرةً في الحقل. حاولَ أن يسحبَها وحدَه، لكنّها لم تتحرّك. نادى صديقتَه السلحفاة، ثمّ جاءت العصفورةُ الصغيرة. أمسكوا بالجزرةِ معًا وسحبوا بقوّة، فخرجت من الأرض! جلسَ الأصدقاءُ تحتَ الشجرةِ وتقاسموا الجزرة. قالَ نونو: «العملُ معًا يجعلُ الصعبَ سهلًا».',
     'التعاون', 'أرنب', 'beginner',
     '[{"word": "الحقل", "meaning": "أرض واسعة تُزرع فيها النباتات"},
       {"word": "تقاسموا", "meaning": "أخذ كل واحد منهم جزءًا"}]',
     true, now() - interval '6 days'),

    ('5a5a0000-0000-4000-8000-000000000502', '5a5a0000-0000-4000-8000-0000000000c1',
     'البومة الصادقة',
     'كانت البومةُ سلمى تحبُّ القراءةَ في المكتبة. وفي يومٍ من الأيام، سقطَ كتابٌ من يدِها فتمزّقت صفحتُه. لم يرَها أحد، لكنّها ذهبت إلى أمينةِ المكتبةِ وقالت: «أنا آسفة، لقد مزّقتُ الصفحةَ دونَ قصد». ابتسمت أمينةُ المكتبةِ وقالت: «شكرًا لصدقِكِ يا سلمى، سنُصلحُ الكتابَ معًا». شعرت سلمى بالراحةِ والفرح.',
     'الصدق', 'بومة', 'beginner',
     '[{"word": "المكتبة", "meaning": "مكان فيه كتب كثيرة للقراءة"},
       {"word": "دون قصد", "meaning": "من غير أن يريد ذلك"},
       {"word": "الصدق", "meaning": "قول الحقيقة"}]',
     false, now() - interval '4 days'),

    ('5a5a0000-0000-4000-8000-000000000503', '5a5a0000-0000-4000-8000-0000000000c1',
     'القطة لولو تحب النظافة',
     'تستيقظُ القطةُ لولو كلَّ صباح، فتغسلُ وجهَها ويديها بالماءِ والصابون. بعدَ الإفطار، تنظّفُ أسنانَها بالفرشاة. وحينَ تلعبُ في الحديقة، تضعُ الأوراقَ في سلّةِ المهملات. قالت لها أمُّها: «النظافةُ تجعلُنا أصحّاءَ وسعداء». ابتسمت لولو وقالت: «وتجعلُ حديقتَنا جميلة!»',
     'النظافة', 'قطة', 'beginner',
     '[{"word": "الصابون", "meaning": "مادة نغسل بها أيدينا لتصبح نظيفة"},
       {"word": "سلة المهملات", "meaning": "وعاء نضع فيه الأشياء التي لا نحتاجها"},
       {"word": "أصحّاء", "meaning": "أجسامنا قوية ولسنا مرضى"}]',
     false, now() - interval '2 days'),

    ('5a5a0000-0000-4000-8000-000000000504', '5a5a0000-0000-4000-8000-0000000000c1',
     'الفيل الصغير يساعد جدّته',
     'كانَ الفيلُ الصغيرُ زيدٌ يلعبُ قربَ النهر، فرأى جدّتَه تحملُ سلّةً ثقيلةً من الفواكه. تركَ زيدٌ لعبَه وأسرعَ إليها وقال: «دعيني أحملُها عنكِ يا جدّتي». حملَ السلّةَ بخرطومِه القويّ حتى وصلا إلى البيت. شكرَته جدّتُه وأعطته موزةً لذيذة. قالَ زيد: «مساعدةُ الآخرينَ تملأُ قلبي فرحًا».',
     'مساعدة الآخرين', 'فيل', 'beginner',
     '[{"word": "ثقيلة", "meaning": "وزنها كبير يصعب حملها"},
       {"word": "خرطوم", "meaning": "أنف الفيل الطويل"}]',
     false, now() - interval '3 hours'),

    ('5a5a0000-0000-4000-8000-000000000505', '5a5a0000-0000-4000-8000-0000000000c2',
     'النمر سامر وواجبه المدرسي',
     'عادَ النمرُ سامرٌ من المدرسةِ متعبًا، وأرادَ أن يلعبَ قبلَ أن يكتبَ واجبَه. لكنّه تذكّرَ وعدَه لمعلّمتِه بأن يُنهيَ الواجبَ في وقتِه. جلسَ إلى مكتبِه، ورتّبَ أقلامَه، وحلَّ المسائلَ واحدةً تلوَ الأخرى. وحينَ انتهى، خرجَ ليلعبَ معَ أصدقائِه وهو مطمئنّ. وفي الصباح، أثنت المعلّمةُ على عملِه المرتّب، فعرفَ سامرٌ أنّ إنجازَ الواجبِ أوّلًا يجعلُ اللعبَ أجمل.',
     'المسؤولية', 'نمر', 'intermediate',
     '[{"word": "واجب", "meaning": "عمل يجب علينا أن نقوم به"},
       {"word": "مطمئن", "meaning": "مرتاح البال لا يقلق"},
       {"word": "أثنت", "meaning": "مدحت وقالت كلامًا جميلًا"}]',
     true, now() - interval '5 days'),

    ('5a5a0000-0000-4000-8000-000000000506', '5a5a0000-0000-4000-8000-0000000000c2',
     'الدلفين مازن والعصفور',
     'كانَ الدلفينُ مازنٌ يسبحُ قربَ الشاطئ، فسمعَ عصفورًا صغيرًا يغرّدُ بحزنٍ فوقَ صخرة. سألَه مازن: «ما بكَ يا صديقي؟» قالَ العصفور: «ابتلَّ جناحي ولا أستطيعُ الطيران». حملَ مازنٌ العصفورَ على ظهرِه حتى وصلَ إلى صخرةٍ مشمسة، فجفَّ جناحُه وطارَ عاليًا. ومنذُ ذلكَ اليوم، صارَ العصفورُ يزورُ مازنًا كلَّ صباحٍ ويغنّي له أجملَ الألحان.',
     'الصداقة', 'دلفين', 'intermediate',
     '[{"word": "الشاطئ", "meaning": "الأرض التي بجانب البحر"},
       {"word": "يغرّد", "meaning": "يغني بصوت العصفور"},
       {"word": "الألحان", "meaning": "أصوات موسيقية جميلة"}]',
     false, now() - interval '1 day')
on conflict (id) do nothing;

-- Exactly three distractors per question (story_questions check constraint).
insert into story_questions (story_id, question, correct_answer, wrong_answers, position)
select v.story_id::uuid, v.question, v.correct_answer, v.wrong_answers::text[], v.position
from (values
    ('5a5a0000-0000-4000-8000-000000000501', 'ماذا وجد الأرنب في الحقل؟', 'جزرة كبيرة', '{"تفاحة حمراء","كرة ملونة","زهرة صفراء"}', 0),
    ('5a5a0000-0000-4000-8000-000000000501', 'من جاءت أولًا لتساعد الأرنب؟', 'السلحفاة', '{"الأسد","القطة","الزرافة"}', 1),
    ('5a5a0000-0000-4000-8000-000000000501', 'ماذا تعلّم الأصدقاء من القصة؟', 'العمل معًا يجعل الصعب سهلًا', '{"النوم مبكرًا مفيد","الجزر لونه أخضر","اللعب وحدنا أجمل"}', 2),

    ('5a5a0000-0000-4000-8000-000000000502', 'ماذا كانت تحب البومة سلمى؟', 'القراءة', '{"السباحة","الطبخ","الرسم"}', 0),
    ('5a5a0000-0000-4000-8000-000000000502', 'ماذا حدث للكتاب؟', 'تمزقت صفحته', '{"ضاع في الحديقة","تبلل بالماء","صار لونه أحمر"}', 1),
    ('5a5a0000-0000-4000-8000-000000000502', 'كيف شعرت سلمى بعد أن قالت الحقيقة؟', 'بالراحة والفرح', '{"بالخوف","بالغضب","بالجوع"}', 2),

    ('5a5a0000-0000-4000-8000-000000000503', 'ماذا تفعل لولو كل صباح؟', 'تغسل وجهها ويديها', '{"تنام طويلًا","تلعب بالكرة","تشاهد التلفاز"}', 0),
    ('5a5a0000-0000-4000-8000-000000000503', 'أين تضع لولو الأوراق؟', 'في سلة المهملات', '{"على الأرض","في الماء","تحت الشجرة"}', 1),
    ('5a5a0000-0000-4000-8000-000000000503', 'ماذا قالت الأم عن النظافة؟', 'تجعلنا أصحاء وسعداء', '{"تجعلنا نتعب","تأخذ وقتًا طويلًا","ليست مهمة"}', 2),

    ('5a5a0000-0000-4000-8000-000000000504', 'ماذا كانت تحمل الجدة؟', 'سلة من الفواكه', '{"حقيبة كتب","دلو ماء","صندوق ألعاب"}', 0),
    ('5a5a0000-0000-4000-8000-000000000504', 'كيف حمل زيد السلة؟', 'بخرطومه القوي', '{"على ظهره","بأذنيه","بذيله"}', 1),
    ('5a5a0000-0000-4000-8000-000000000504', 'ماذا أعطت الجدة زيدًا؟', 'موزة لذيذة', '{"كرة جديدة","كتابًا","قبعة"}', 2),

    ('5a5a0000-0000-4000-8000-000000000505', 'ماذا أراد سامر أن يفعل عند عودته؟', 'أن يلعب', '{"أن ينام","أن يأكل","أن يرسم"}', 0),
    ('5a5a0000-0000-4000-8000-000000000505', 'لماذا جلس سامر إلى مكتبه؟', 'لأنه تذكر وعده لمعلمته', '{"لأن أمه غضبت","لأن المطر نزل","لأن أصدقاءه ذهبوا"}', 1),
    ('5a5a0000-0000-4000-8000-000000000505', 'ماذا فعلت المعلمة في الصباح؟', 'أثنت على عمله', '{"أعطته واجبًا جديدًا","أغلقت الصف","نسيت الواجب"}', 2),

    ('5a5a0000-0000-4000-8000-000000000506', 'لماذا كان العصفور حزينًا؟', 'لأن جناحه ابتل', '{"لأنه جائع","لأنه أضاع بيته","لأنه خائف من البحر"}', 0),
    ('5a5a0000-0000-4000-8000-000000000506', 'كيف ساعد مازن العصفور؟', 'حمله على ظهره إلى صخرة مشمسة', '{"أعطاه طعامًا","بنى له عشًا","نادى أمه"}', 1),
    ('5a5a0000-0000-4000-8000-000000000506', 'ماذا يفعل العصفور كل صباح؟', 'يزور مازنًا ويغني له', '{"يسبح في البحر","ينام على الصخرة","يلعب مع القطة"}', 2)
) as v(story_id, question, correct_answer, wrong_answers, position)
where not exists (
    select 1 from story_questions q where q.story_id = v.story_id::uuid and q.position = v.position
);

-- ----------------------------------------------------------------------------
--  رفيق القراءة — reading sessions (feeds reading_progress and the dashboard)
-- ----------------------------------------------------------------------------

insert into reading_attempts (id, child_id, story_id, questions_total, questions_correct, score, duration_seconds, completed_at) values
    ('5a5a0000-0000-4000-8000-000000000601', '5a5a0000-0000-4000-8000-0000000000c1', '5a5a0000-0000-4000-8000-000000000501', 3, 3, 100, 240, now() - interval '6 days'),
    ('5a5a0000-0000-4000-8000-000000000602', '5a5a0000-0000-4000-8000-0000000000c1', '5a5a0000-0000-4000-8000-000000000502', 3, 2,  67, 300, now() - interval '4 days'),
    ('5a5a0000-0000-4000-8000-000000000603', '5a5a0000-0000-4000-8000-0000000000c1', '5a5a0000-0000-4000-8000-000000000503', 3, 3, 100, 210, now() - interval '2 days'),
    ('5a5a0000-0000-4000-8000-000000000604', '5a5a0000-0000-4000-8000-0000000000c2', '5a5a0000-0000-4000-8000-000000000505', 3, 3, 100, 180, now() - interval '5 days'),
    ('5a5a0000-0000-4000-8000-000000000605', '5a5a0000-0000-4000-8000-0000000000c2', '5a5a0000-0000-4000-8000-000000000506', 3, 2,  67, 200, now() - interval '1 day')
on conflict (id) do nothing;

-- ----------------------------------------------------------------------------
--  مصحح الكتابة — attempts and corrections (feeds أكثر الأخطاء تكرارًا)
-- ----------------------------------------------------------------------------
--  Typical early-reader slips: همزة القطع، التاء المربوطة، تنوين الفتح.
--  Feedback is encouraging by rule — never "خطأ" or "فشل" (see HANDOFF.md).

insert into writing_attempts (id, child_id, original_text, corrected_text, overall_feedback, score, created_at) values
    ('5a5a0000-0000-4000-8000-000000000701', '5a5a0000-0000-4000-8000-0000000000c1',
     'ذهبت الى المدرسه مبكرا', 'ذهبت إلى المدرسة مبكرًا',
     'أحسنتِ يا ليان! انتبهي لهمزة «إلى» وللتاء المربوطة في آخر الكلمة.', 70, now() - interval '5 days'),
    ('5a5a0000-0000-4000-8000-000000000702', '5a5a0000-0000-4000-8000-0000000000c1',
     'احب امي كثيرا', 'أحب أمي كثيرًا',
     'جملة جميلة! الهمزة في أول الكلمة تجعل كتابتك أوضح.', 60, now() - interval '3 days'),
    ('5a5a0000-0000-4000-8000-000000000703', '5a5a0000-0000-4000-8000-0000000000c1',
     'القطه تلعب في الحديقه', 'القطة تلعب في الحديقة',
     'رائع! تذكّري أن التاء المربوطة لها نقطتان.', 75, now() - interval '1 day'),
    ('5a5a0000-0000-4000-8000-000000000704', '5a5a0000-0000-4000-8000-0000000000c2',
     'ذهبنا الى البحر يوم الجمعه', 'ذهبنا إلى البحر يوم الجمعة',
     'كتابة جميلة يا يوسف! راجع همزة «إلى» والتاء المربوطة.', 80, now() - interval '4 days'),
    ('5a5a0000-0000-4000-8000-000000000705', '5a5a0000-0000-4000-8000-0000000000c2',
     'شاهدت طائره في السماء', 'شاهدت طائرة في السماء',
     'ممتاز! بقيت التاء المربوطة فقط.', 90, now() - interval '2 days')
on conflict (id) do nothing;

insert into writing_errors (attempt_id, wrong, correct, explanation, position)
select v.attempt_id::uuid, v.wrong, v.correct, v.explanation, v.position
from (values
    ('5a5a0000-0000-4000-8000-000000000701', 'الى',    'إلى',    'تُكتب همزة القطع تحت الألف في «إلى»', 0),
    ('5a5a0000-0000-4000-8000-000000000701', 'المدرسه', 'المدرسة', 'الكلمة تنتهي بتاء مربوطة لها نقطتان', 1),
    ('5a5a0000-0000-4000-8000-000000000701', 'مبكرا',  'مبكرًا',  'نضع تنوين الفتح على الألف', 2),
    ('5a5a0000-0000-4000-8000-000000000702', 'احب',    'أحب',    'همزة القطع في أول الفعل', 0),
    ('5a5a0000-0000-4000-8000-000000000702', 'امي',    'أمي',    'همزة القطع في أول الكلمة', 1),
    ('5a5a0000-0000-4000-8000-000000000702', 'كثيرا',  'كثيرًا',  'نضع تنوين الفتح على الألف', 2),
    ('5a5a0000-0000-4000-8000-000000000703', 'القطه',  'القطة',  'الكلمة تنتهي بتاء مربوطة لها نقطتان', 0),
    ('5a5a0000-0000-4000-8000-000000000703', 'الحديقه', 'الحديقة', 'الكلمة تنتهي بتاء مربوطة لها نقطتان', 1),
    ('5a5a0000-0000-4000-8000-000000000704', 'الى',    'إلى',    'تُكتب همزة القطع تحت الألف في «إلى»', 0),
    ('5a5a0000-0000-4000-8000-000000000704', 'الجمعه', 'الجمعة', 'الكلمة تنتهي بتاء مربوطة لها نقطتان', 1),
    ('5a5a0000-0000-4000-8000-000000000705', 'طائره',  'طائرة',  'الكلمة تنتهي بتاء مربوطة لها نقطتان', 0)
) as v(attempt_id, wrong, correct, explanation, position)
where not exists (
    select 1 from writing_errors e where e.attempt_id = v.attempt_id::uuid and e.position = v.position
);

-- ----------------------------------------------------------------------------
--  محسن النطق — pronunciation attempts (no audio is ever stored: audio_path null)
-- ----------------------------------------------------------------------------

insert into pronunciation_attempts (id, child_id, target_letter, predicted_letter, confidence, target_probability, score, is_correct, created_at) values
    ('5a5a0000-0000-4000-8000-000000000801', '5a5a0000-0000-4000-8000-0000000000c1', 'ب', 'ب', 92.00, 92.00, 92, true,  now() - interval '5 days'),
    ('5a5a0000-0000-4000-8000-000000000802', '5a5a0000-0000-4000-8000-0000000000c1', 'ت', 'ت', 85.50, 85.50, 86, true,  now() - interval '4 days'),
    ('5a5a0000-0000-4000-8000-000000000803', '5a5a0000-0000-4000-8000-0000000000c1', 'ث', 'س', 68.00, 24.00, 24, false, now() - interval '2 days'),
    ('5a5a0000-0000-4000-8000-000000000804', '5a5a0000-0000-4000-8000-0000000000c1', 'ح', 'ح', 78.00, 78.00, 78, true,  now() - interval '1 day'),
    ('5a5a0000-0000-4000-8000-000000000805', '5a5a0000-0000-4000-8000-0000000000c2', 'ع', 'ع', 88.00, 88.00, 88, true,  now() - interval '3 days'),
    ('5a5a0000-0000-4000-8000-000000000806', '5a5a0000-0000-4000-8000-0000000000c2', 'ق', 'ق', 81.00, 81.00, 81, true,  now() - interval '1 day')
on conflict (id) do nothing;

-- ----------------------------------------------------------------------------
--  مقيم الخط — handwriting attempts (no photo is ever stored: image_path null)
-- ----------------------------------------------------------------------------
--  metrics mirrors what handwriting_service.py writes; grade is the evaluator's
--  tier: excellent / good / needs_work.

insert into handwriting_attempts (id, child_id, target_letter, score, grade, metrics, created_at) values
    ('5a5a0000-0000-4000-8000-000000000901', '5a5a0000-0000-4000-8000-0000000000c1', 'ا', 88, 'excellent',
     '{"predicted_letter": "ا", "ink_fraction": 0.06, "top_alternatives": [{"letter": "ا", "probability": 0.94}, {"letter": "ل", "probability": 0.04}]}',
     now() - interval '4 days'),
    ('5a5a0000-0000-4000-8000-000000000902', '5a5a0000-0000-4000-8000-0000000000c1', 'ب', 72, 'good',
     '{"predicted_letter": "ب", "ink_fraction": 0.09, "top_alternatives": [{"letter": "ب", "probability": 0.81}, {"letter": "ت", "probability": 0.12}]}',
     now() - interval '2 days'),
    ('5a5a0000-0000-4000-8000-000000000903', '5a5a0000-0000-4000-8000-0000000000c1', 'ج', 55, 'needs_work',
     '{"predicted_letter": "ح", "ink_fraction": 0.11, "top_alternatives": [{"letter": "ح", "probability": 0.52}, {"letter": "ج", "probability": 0.41}]}',
     now() - interval '1 day'),
    ('5a5a0000-0000-4000-8000-000000000904', '5a5a0000-0000-4000-8000-0000000000c2', 'س', 84, 'excellent',
     '{"predicted_letter": "س", "ink_fraction": 0.10, "top_alternatives": [{"letter": "س", "probability": 0.90}, {"letter": "ش", "probability": 0.07}]}',
     now() - interval '2 days')
on conflict (id) do nothing;

-- ----------------------------------------------------------------------------
--  لعبة الكلمات — quiz words (shared cache) and finished rounds
-- ----------------------------------------------------------------------------
--  Words and meanings from datasets/Anees_Curated_Word_Bank.csv. The cache is
--  shared reference content (no child_id), read by any signed-in user.

insert into word_game_questions (word, meaning, question, correct_answer, wrong_answers) values
    ('النَّدى',      'قطرات صغيرة من الماء تتكوّن في الليل وتظهر على الأوراق صباحًا',
     'ما اسم القطرات الصغيرة التي نراها على أوراق الشجر في الصباح الباكر؟', 'النَّدى',      '{"الثلج","الرمل","الدخان"}'),
    ('النَّسيم',     'رياح هادئة',
     'ماذا نسمّي الريح الخفيفة الهادئة التي نشعر بها على شاطئ البحر؟',     'النَّسيم',     '{"العاصفة","الإعصار","الزلزال"}'),
    ('الهِلال',      'أحد أطوار القمر حيث يكون على هيئة قوس',
     'ما اسم القمر عندما يظهر في السماء رفيعًا على شكل قوس؟',             'الهِلال',      '{"البدر","الشمس","النجمة"}'),
    ('قَوسُ قُزَح',  'قوس يظهر في السماء بألوان الطيف السبعة',
     'ماذا نرى في السماء بألوان كثيرة جميلة بعد المطر أحيانًا؟',           'قَوسُ قُزَح',  '{"الغبار","البرق","الضباب"}'),
    ('واحة',        'بقعة خضراء ذات ماء وشجر وسط الصحراء',
     'ما اسم المكان الأخضر الذي فيه ماء ونخيل وسط الصحراء؟',              'واحة',        '{"جبل","كهف","جزيرة"}'),
    ('زَئير',        'صوت الأسد',
     'ماذا نسمّي صوت الأسد؟',                                               'زَئير',        '{"مواء","نباح","صهيل"}'),
    ('خَرير',        'صوت الماء حين يسيل أو يسقط من مكان عالٍ',
     'ما اسم الصوت الذي يصدره الماء وهو يجري في الجدول؟',                  'خَرير',        '{"حفيف","زقزقة","هديل"}'),
    ('عَبِير',       'رائحة طيبة زكية',
     'ماذا نسمّي الرائحة الطيبة التي تفوح من الأزهار؟',                     'عَبِير',       '{"دخان","غبار","ضجيج"}')
on conflict (word, question) do nothing;

-- Completed rounds. score = correct × 10 (POINTS_PER_CORRECT in game_service.py).
insert into game_sessions (id, child_id, questions_total, questions_correct, score, duration_seconds, started_at, completed_at) values
    ('5a5a0000-0000-4000-8000-000000000b01', '5a5a0000-0000-4000-8000-0000000000c1', 5, 4, 40, 180,
     now() - interval '3 days' - interval '3 minutes', now() - interval '3 days'),
    ('5a5a0000-0000-4000-8000-000000000b02', '5a5a0000-0000-4000-8000-0000000000c2', 5, 5, 50, 150,
     now() - interval '2 days' - interval '150 seconds', now() - interval '2 days')
on conflict (id) do nothing;

insert into game_answers (session_id, word, question, correct_answer, selected_answer, is_correct, position)
select q.session_id::uuid, w.word, w.question, w.correct_answer, q.selected, q.selected = w.correct_answer, q.position
from (values
    ('5a5a0000-0000-4000-8000-000000000b01', 'النَّدى',     'النَّدى',     0),
    ('5a5a0000-0000-4000-8000-000000000b01', 'الهِلال',     'الهِلال',     1),
    ('5a5a0000-0000-4000-8000-000000000b01', 'واحة',       'جبل',        2),
    ('5a5a0000-0000-4000-8000-000000000b01', 'زَئير',       'زَئير',       3),
    ('5a5a0000-0000-4000-8000-000000000b01', 'عَبِير',      'عَبِير',      4),
    ('5a5a0000-0000-4000-8000-000000000b02', 'النَّسيم',    'النَّسيم',    0),
    ('5a5a0000-0000-4000-8000-000000000b02', 'قَوسُ قُزَح', 'قَوسُ قُزَح', 1),
    ('5a5a0000-0000-4000-8000-000000000b02', 'خَرير',       'خَرير',       2),
    ('5a5a0000-0000-4000-8000-000000000b02', 'واحة',       'واحة',       3),
    ('5a5a0000-0000-4000-8000-000000000b02', 'الهِلال',     'الهِلال',     4)
) as q(session_id, word, selected, position)
join word_game_questions w on w.word = q.word
where not exists (
    select 1 from game_answers a where a.session_id = q.session_id::uuid and a.position = q.position
);

-- ----------------------------------------------------------------------------
--  Daily rollup — streaks and the parent dashboard's weekly chart
-- ----------------------------------------------------------------------------
--  ليان: active today and the four days before (streak 5), plus one earlier day.
--  يوسف: twelve consecutive days ending today (streak 12 → أسبوع متواصل).

insert into daily_progress (child_id, day, activities_completed, points_earned, minutes_spent, modules) values
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date,     2, 45, 12, '{story,reading}'),
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date - 1, 3, 30, 15, '{writing,pronunciation,handwriting}'),
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date - 2, 4, 60, 20, '{reading,story,handwriting,pronunciation}'),
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date - 3, 2, 35, 10, '{writing,game}'),
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date - 4, 3, 25, 14, '{reading,story,handwriting}'),
    ('5a5a0000-0000-4000-8000-0000000000c1', current_date - 6, 2, 40, 11, '{story,reading}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date,      1, 15,  5, '{pronunciation}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 1,  3, 45, 18, '{story,reading,pronunciation}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 2,  3, 70, 16, '{writing,game,handwriting}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 3,  1, 10,  6, '{pronunciation}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 4,  1, 15,  8, '{writing}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 5,  3, 45, 17, '{story,reading,writing}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 6,  1, 10,  5, '{game}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 7,  2, 20, 10, '{reading,writing}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 8,  1, 15,  6, '{story}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 9,  2, 25,  9, '{pronunciation,handwriting}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 10, 1, 10,  5, '{game}'),
    ('5a5a0000-0000-4000-8000-0000000000c2', current_date - 11, 1, 15,  7, '{reading}')
on conflict (child_id, day) do nothing;

-- ----------------------------------------------------------------------------
--  إنجازاتي — earned badges (the rest of the catalogue shows as locked)
-- ----------------------------------------------------------------------------

insert into child_achievements (child_id, achievement_code, earned_at) values
    ('5a5a0000-0000-4000-8000-0000000000c1', 'first_steps',  now() - interval '6 days'),
    ('5a5a0000-0000-4000-8000-0000000000c1', 'first_story',  now() - interval '6 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', 'first_steps',  now() - interval '11 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', 'first_story',  now() - interval '5 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', 'week_streak',  now() - interval '5 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', 'writing_improved', now() - interval '2 days'),
    ('5a5a0000-0000-4000-8000-0000000000c2', 'game_master',  now() - interval '2 days')
on conflict do nothing;

-- Home-screen points: everything earned in activities plus achievement bonuses.
update children c
set points = coalesce((select sum(d.points_earned) from daily_progress d where d.child_id = c.id), 0)
           + coalesce((select sum(a.points) from child_achievements ca
                         join achievements a on a.code = ca.achievement_code
                        where ca.child_id = c.id), 0)
where c.parent_id = '5a5a0000-0000-4000-8000-000000000001';
