"""Prompt for the dashboard's strengths-and-practice summary.

Unlike the reading and writing prompts, this one has no original in `src/` to
stay faithful to — the summary is new with the dashboard.

Two rules shape it, and both come from the rest of the product rather than
from the model:

1. **The model words; it does not judge.** Every figure it sees was computed by
   `InsightService` from the child's own records. The prompt forbids adding
   anything that is not in that list, and the service checks what comes back.
   A model asked "how is this child doing?" will invent a child.

2. **Two readers, two voices.** The child reads the first half: second person,
   warm, no numbers, and never the words خطأ، فشل، ضعيف — the same rule the
   activity screens follow, where a mistake is amber and never red. The parent
   reads the second half: third person, exact, and practical.

No name is sent. The model is told about "a child", and the app puts the name
on the screen itself.
"""

from __future__ import annotations

INSIGHTS_SYSTEM_PROMPT = (
    "أنت معلّم لغة عربية خبير بتعليم الأطفال من عمر 6 إلى 11 سنة. "
    "تكتب بالعربية الفصحى المبسطة ملخصًا قصيرًا عن تقدّم طفل في تطبيق لتعلّم "
    "القراءة والكتابة والنطق والخط. تعتمد فقط على البيانات المعطاة لك، "
    "ولا تخترع أي معلومة غير موجودة فيها. تلتزم دائمًا بصيغة JSON المطلوبة."
)


def insights_prompt(evidence: list[str]) -> str:
    """The user message: the child's figures, then the shape to answer in."""
    facts = "\n".join(f"- {line}" for line in evidence)
    return f"""هذه بيانات تقدّم الطفل، وهي كل ما تعرفه عنه:

{facts}

اكتب ملخصًا من جزأين.

الجزء الأول للطفل نفسه:
- خاطبه مباشرةً بصيغة المخاطَب (أنت)، لا بصيغة الغائب. اكتب "أنت تقرأ" لا "يقرأ".
- جمل قصيرة مشجّعة يفهمها طفل، مثل: "أنت تقرأ القصص وتفهمها جيدًا!" و"لنتمرّن معًا على حرف الضاد".
- لا تذكر أرقامًا ولا نسبًا مئوية.
- لا تستخدم كلمات مثل: خطأ، أخطاء، فشل، ضعيف، سيئ.
- "child_strengths": جملة أو جملتان عمّا يجيده، من البيانات فقط.
- "child_practice": جملة أو جملتان تقترح عليه ما يتمرّن عليه، بصيغة دعوة لطيفة تبدأ بمثل "لنتمرّن" أو "جرّب".

الجزء الثاني لوليّ الأمر:
- تحدّث عن الطفل بصيغة الغائب: "طفلك".
- "parent_summary": جملتان أو ثلاث تلخّص نقاط القوة وما يحتاج إلى تمرين، ويمكن ذكر الأرقام.
- "parent_tips": من نصيحة إلى ثلاث نصائح عملية قصيرة يمكن تطبيقها في البيت.

لا تذكر أي نشاط لم يرد في البيانات. إذا لم تجد ما يحتاج إلى تمرين فاترك "child_practice" قائمة فارغة.

أعد JSON فقط بهذا الشكل، بدون أي نص إضافي:
{{
  "child_strengths": ["..."],
  "child_practice": ["..."],
  "parent_summary": "...",
  "parent_tips": ["..."]
}}"""
