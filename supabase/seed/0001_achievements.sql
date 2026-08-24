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
