"""Prompts and retrieval vocabulary for رفيق القراءة and اصنع قصتك.

Reproduced from `src/rag.py`'s `StoryGenerator`. The prompt bodies are copied
verbatim — they are the team's tuned wording, including specifics a paraphrase
would lose (the instruction to avoid names like فهد that a child might read as
an animal, the ten-sentence limit, the grammatical-agreement reminder).

What is *not* carried over is the `ChatGroq` call around them. Phase 7 requires
every model call to go through `ai_service`, which is where the timeout, retry,
rate limit, and safety screening live.

`tests/test_reading_prompt.py` fails if these drift from the original.
"""

from __future__ import annotations


# The eight topics the retrieval corpus is built around, verbatim from
# `StoryGenerator.topic_queries`. Each maps to the query used to retrieve
# reference stories, which is why the values are sentences rather than labels.
TOPIC_QUERIES: dict[str, str] = {
    "الصداقة": "قصة عن الصداقة والتعاون ومساعدة الأصدقاء",
    "الصدق": "قصة عن الصدق والأمانة وقول الحقيقة",
    "التعاون": "قصة عن التعاون والعمل الجماعي ومساعدة الآخرين",
    "احترام الوالدين": "قصة عن بر الوالدين واحترامهما وطاعتهما",
    "مساعدة الآخرين": "قصة عن مساعدة الآخرين والتعاطف معهم وتقديم الدعم",
    "المسؤولية": "قصة عن تحمل المسؤولية والاعتماد على النفس والقيام بالواجبات",
    "التسامح": "قصة عن التسامح والعفو واحترام الآخرين",
    "النظافة": "قصة عن النظافة الشخصية ونظافة البيئة والمحافظة على المكان",
}


# Arabic function words dropped before BM25 scoring, verbatim from
# `StoryGenerator._preprocess_query`. They appear in nearly every story, so
# leaving them in makes every document look equally relevant.
BM25_STOP_WORDS: frozenset[str] = frozenset({
    "إذا",
    "إلى",
    "إليه",
    "بين",
    "تلك",
    "ثم",
    "ذلك",
    "على",
    "عليه",
    "عن",
    "عند",
    "في",
    "قد",
    "كان",
    "لقد",
    "له",
    "لها",
    "مع",
    "من",
    "هذا",
    "هذه",
    "هو",
    "هي",
    "يكون",
})


# ---------------------------------------------------------------------------
# Reading level
# ---------------------------------------------------------------------------
# The original prompt fixes every story at "10 جمل" regardless of who is reading
# it. The build spec's Phase 11 requires passages personalised by age, level,
# vocabulary, and sentence complexity, so the length and difficulty line is
# parameterised. Everything else in the prompt is unchanged.

LEVEL_GUIDANCE: dict[str, str] = {
    "beginner": (
        "- اجعل القصة 6 جمل قصيرة فقط، كل جملة أقل من 8 كلمات.\n"
        "- استخدم كلمات يعرفها طفل في السادسة أو السابعة.\n"
        "- تجنب الجمل المركبة وأدوات الربط المعقدة."
    ),
    "intermediate": (
        "- اجعل القصة 10 جمل فقط وبفقرة واحدة او فقرتين.\n"
        "- استخدم لغة عربية واضحة وبسيطة مع بعض المفردات الجديدة.\n"
        "- يمكنك استخدام جمل مركبة قصيرة."
    ),
    "advanced": (
        "- اجعل القصة من 14 إلى 16 جملة في فقرتين أو ثلاث.\n"
        "- استخدم مفردات أغنى وأوصافًا أدق، مع بقاء المعنى واضحًا للطفل.\n"
        "- يمكنك استخدام الحوار وجمل مركبة."
    ),
}


def story_prompt(
    *,
    topic: str,
    query: str,
    character: str,
    context: str,
    level: str = "intermediate",
) -> str:
    """The story-generation prompt.

    Body copied from `StoryGenerator.generate_story`. The single fixed line
    "اجعل القصة 10 جمل فقط..." is replaced by `LEVEL_GUIDANCE[level]`, which
    restates it verbatim for `intermediate`.
    """
    guidance = LEVEL_GUIDANCE.get(level, LEVEL_GUIDANCE["intermediate"])
    return f"""
أنت كاتب قصص تعليمية للأطفال.

الموضوع المطلوب:
{topic}

وصف الموضوع:
{query}

استخدم القصص المرجعية التالية للاستفادة من أسلوبها وأفكارها:
{context}

اجعل بطل الذي تتحدث عنه القصة عبارة عن : {character}

اكتب قصة عربية جديدة ومناسبة للأطفال حول الموضوع المطلوب.

الشروط:
- لا تنسخ القصص المرجعية حرفيًا،أنشئ قصة جديدة ومبتكرة.
- استخدم لغة عربية واضحة وبسيطة.
- اجعل القصة مناسبة للأطفال.
- اجعل القصة تتضمن رسالة أو قيمة تعليمية مرتبطة بالموضوع.
{guidance}
- تأكد أن القصة سليمة نحوياً (مثل: مؤنث أو مذكر + فرد، اثنان، أو جمع)
- استخدم اسماء عربية واضحة لا تشتت الطفل (لا تستخدم اسم فهد او اي اسم اخر قد يسئ الطفل فهمه على انه هو نوع الحيوان)
- يجب ان تكون احداث القصة منطقية وواقعية.
- أعط القصة عنوانًا قصيرًا مناسبًا.

أعد JSON فقط بهذا الشكل، بدون أي نص إضافي:
{{"title": "عنوان القصة", "content": "نص القصة كاملًا"}}
"""


def questions_prompt(story: str, *, count: int = 5) -> str:
    """The comprehension-question prompt.

    Copied from `StoryGenerator.generate_QA`. The question count is
    parameterised; the original hardcodes five.
    """
    return f"""
أنت كاتب أسئلة تعليمية للأطفال استناداً على قصة.

القصة:
{story}

اكتب {count} اسئلة اختيار من متعدد بناء على القصة المعطاة
الشروط:
- اجعل اجابة واحدة صحيحة يمكن للطفل استنتاجها من القصة
- انشئ 3 أجوبة خاطئة قريبة من الإجابة الصحيحة
- لا تجعل الاجوبة سهلة جداً يجب على الطفل التفكير وتذكر القصة لأختيار الجواب الصحيح
- استخدم لغة عربية واضحة وبسيطة.
- لا تذكر الإجابة الصحيحة داخل نص السؤال.

قم بارجاع الناتج بصيغة JSON التالية:
{{
    "questions": [
        {{
            "id": 1,
            "question": "اكتب السؤال هنا",
            "c_answer": "اكتب الإجابة الصحيحة هنا",
            "w_answer": [
                "الإجابة الخاطئة 1",
                "الإجابة الخاطئة 2",
                "الإجابة الخاطئة 3"
            ]
        }}
    ]
}}
"""


def vocabulary_prompt(story: str) -> str:
    """The glossary prompt, copied verbatim from `StoryGenerator.explain_words`."""
    return f"""
أنت معلم لغة عربية للأطفال.

اقرأ القصة التالية وحدد الكلمات التي قد تكون صعبة أو غير مألوفة لطفل يتعلم اللغة العربية.

القصة:
{story}

الشروط:
- اختر الكلمات التي قد يحتاج الطفل إلى معرفة معناها.
- لا تختر الكلمات العربية البسيطة والشائعة جدًا.
- اختر فقط الكلمات الموجودة فعليًا في القصة.
- لا تكرر الكلمات.
- اشرح معنى كل كلمة بطريقة بسيطة جدًا ومناسبة للأطفال.
- يجب أن يكون المعنى مناسبًا لسياق الكلمة داخل القصة.
- لا تضف أي معلومات غير ضرورية.
- لا تشرح علامات الترقيم.
- أعد JSON فقط بدون أي نص إضافي.

الصيغة المطلوبة:
{{
    "words": [
        {{
            "word": "الكلمة",
            "meaning": "معنى الكلمة بطريقة بسيطة للطفل"
        }}
    ]
}}
"""


# The system prompt for every call in this module. The original sends its
# instructions as a single user message with no system role; giving the model a
# stable role improves adherence and costs nothing.
READING_SYSTEM_PROMPT = (
    "أنت معلم لغة عربية للأطفال، تكتب قصصًا وأسئلة تعليمية "
    "بالعربية الفصحى المبسطة. تلتزم دائمًا بصيغة JSON المطلوبة."
)
