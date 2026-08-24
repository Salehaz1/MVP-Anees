"""Prompts and vocabulary for لعبة الكلمات.

Reproduced from `src/aneeswordgame.py`. The rule blocks and the
gender-agreement table are copied verbatim — they are the team's tuned wording,
and the table in particular is a measured cost saving: the original's comment
records that it exists so recurring grammatical slips are fixed locally instead
of spending another API call on them.

What is not carried over is the direct Groq client. Phase 7 requires every model
call to go through `ai_service`.

`tests/test_game_prompt.py` fails if these drift from the original.
"""

from __future__ import annotations


# Arabic question openings that get the gender wrong often enough to be worth a
# lookup. Verbatim from `AneesWordGame._KNOWN_GENDER_FIXES`.
GENDER_FIXES: dict[str, str] = {
    "ما هي الشعور": "ما هو الشعور",
    "ما هو الظاهرة": "ما هي الظاهرة",
    "ما هي الشيء": "ما هو الشيء",
    "ما هو الحركة": "ما هي الحركة",
    "ما هو الصفة": "ما هي الصفة",
    "ما هو الكلمة": "ما هي الكلمة",
    "ما هي المكان": "ما هو المكان",
    "ما هي الصوت": "ما هو الصوت",
    "ما هي الجزء": "ما هو الجزء",
    "ما هي الوعاء": "ما هو الوعاء",
    "ما هو الأداة": "ما هي الأداة",
}


# Verbatim from `AneesWordGame.COMMON_QUESTION_RULES`.
COMMON_QUESTION_RULES = r"""
قواعد مهمة:
- يجب أن تكون بداية السؤال صحيحة نحويًا ("ما هي" للمؤنث، "ما هو" للمذكر).
- استخدم عبارة أو فئة عامة تصف نوع الكلمة، وتكون مختلفة عن الكلمة الصحيحة.
- صف مشهدًا أو موقفًا ملموسًا يستطيع الطفل تخيله بسهولة.
- لا تذكر الكلمة الصحيحة أو أي جزء منها في السؤال إطلاقًا، ولا داخل مثال أو وصف.
- يجب أن يحافظ السؤال على نوع الكلمة النحوي (اسم/فعل/صفة) كما ورد بالكلمة نفسها.
- لا تستنتج نوع الكلمة من طبيعة المعنى المرجعي، اعتمد على الكلمة نفسها.
- لا توسّع المعنى المرجعي إلى معنى آخر أو مجازي غير موجود فيه.
- إذا كانت الكلمة اسمًا لشيء، اجعل السؤال عن الشيء نفسه، وليس عن استخدامه أو أثره.
- استخدم الخاصية الأكثر تمييزًا بالمعنى المرجعي، تجنب الوصف العام جدًا.
- اجعل الوصف كافيًا لتمييز الكلمة الصحيحة عن كلمات أخرى بنفس المجال.
- استخدم لغة عربية فصحى بسيطة مناسبة لعمر 6 إلى 11 سنة.
- اجعل السؤال واضحًا وله إجابة صحيحة واحدة فقط.
- لا تكتب خيارات، لا تكتب شرحًا، لا تستخدم <think>.
- أرجع السؤال فقط.
"""


# Verbatim from `AneesWordGame.SELF_CHECK`.
SELF_CHECK = r"""
قبل إخراج السؤال، تحقق من:
1. هل السؤال يطلب نفس نوع الكلمة؟
2. هل يعتمد على المعنى المرجعي فقط؟
3. هل توجد كلمة أخرى ممكن تكون إجابة صحيحة بدل الكلمة المطلوبة؟
إذا كانت الإجابة "لا" عن أي منها، أعد الصياغة قبل الإخراج.
"""


AGE_RANGE = "6 إلى 11 سنة"


def question_prompt(word: str, meaning: str, *, emphasize_no_leak: bool = False) -> str:
    """Asks for the question and its three distractors in one call.

    The original makes these two separate calls (`generate_question` then
    `generate_distractors`), plus a verification call and sometimes a
    replacement call — four or more round trips per question. At ten questions a
    game that is forty requests, and Groq's free tier returns 429 after a
    handful. Both halves are asked for together here, then verified locally.

    Both rule blocks are unchanged: `COMMON_QUESTION_RULES` and `SELF_CHECK` for
    the question, and the distractor rules copied verbatim below — including the
    worked تعاون example and the one-word-only constraint the original marks
    "مهم جدًا".
    """
    emphasis = (
        f'\nتذكير حرج: يجب ألا تظهر الكلمة "{word}" ولا أي جزء منها '
        f"بالسؤال إطلاقًا، حتى لو احتجت تستخدم فئة أعم أو وصفًا غير مباشر."
        if emphasize_no_leak
        else ""
    )

    return f"""
أنت مساعد تعليمي للأطفال في منصة أنيس.

الفئة العمرية المستهدفة: {AGE_RANGE}

الكلمة:
{word}

المعنى المرجعي:
{meaning}

المهمة:
حوّل المعنى المرجعي إلى سؤال قصير وواضح يستطيع الطفل معرفة الكلمة
الصحيحة من خلاله. لا تجعل صيغة السؤال ثابتة لكل الكلمات؛ اختر صياغة
تناسب نوع الكلمة ووظيفتها ومعناها.
{COMMON_QUESTION_RULES}
{SELF_CHECK}
{emphasis}

ثم أنشئ 3 كلمات مشتتة مناسبة للسؤال، تبدو معقولة للطفل لكن يجب أن تكون
هناك إجابة صحيحة واحدة فقط.

القواعد الأساسية للمشتتات:
1. كل كلمة مشتتة مختلفة بوضوح في المعنى عن الكلمة الصحيحة.
2. لا تستخدم مرادفًا، شبه مرادف، كلمة يمكن أن تحل محل الكلمة الصحيحة،
   أو كلمة من نفس الجذر أو مشتقة منها.
3. يمكن أن تكون الكلمة مرتبطة بالسياق العام للسؤال، بشرط معناها مختلف
   بوضوح عن الكلمة الصحيحة.
4. لا تجعل المشتتات بعيدة جدًا أو عشوائية بلا علاقة بالسياق.
5. الأولوية أن تكون كل كلمة مختلفة بوضوح عن الكلمة الصحيحة، لا أن
   تتشابه الثلاث كلمات مع بعضها.
6. استخدم نفس النوع النحوي للكلمة الصحيحة (اسم مع اسم، فعل مع فعل...).
7. كل كلمة مناسبة لطفل من عمر 6 إلى 11 سنة، عربية صحيحة ومستخدمة طبيعيًا.
8. لا كلمات مصطنعة، نادرة جدًا، ناقصة، أو مركبة بشكل غير طبيعي.
9. مهم جدًا: كل مشتت يجب أن يكون كلمة واحدة مستقلة بدون مسافات إطلاقًا
   (ممنوع أي عبارة من كلمتين أو أكثر مثل "ضحكة الأطفال" أو "صوت المطر").

مثال:
الكلمة الصحيحة: تعاون
لا تستخدم (قريبة جدًا): مساعدة، مشاركة، شارك، تفاعل
استخدم بدلها (مرتبطة بالسياق لكن مختلفة المعنى): مسابقة، رحلة، مغامرة

قبل الإخراج، اسأل نفسك عن كل خيار: هل يمكن اعتباره إجابة صحيحة؟ هل هو
مرادف أو قريب جدًا من المعنى؟ هل هو أكثر من كلمة واحدة؟ لو الإجابة
"نعم" على أي منها، استبدله.

أعد JSON فقط بهذا الشكل، بدون أي نص إضافي:
{{"question": "نص السؤال", "distractors": ["كلمة", "كلمة", "كلمة"]}}
"""


def fix_gender_agreement(question: str) -> str:
    """Repairs the question openings that recur with the wrong gender.

    Verbatim behaviour from `AneesWordGame._fix_gender_agreement`. Its comment
    explains the choice: a lookup instead of another API call, because these
    same few mistakes kept coming back.
    """
    for wrong, right in GENDER_FIXES.items():
        question = question.replace(wrong, right)
    return question


GAME_SYSTEM_PROMPT = (
    "أنت مساعد تعليمي للأطفال في منصة أنيس، تكتب أسئلة مفردات "
    "بالعربية الفصحى المبسطة. تلتزم دائمًا بصيغة JSON المطلوبة."
)
