# رفيق القراءة — reading companion (Phase 11)

Three endpoints: `POST /reading/generate`, `/reading/questions`, `/reading/complete`.

## What was reused from `src/rag.py`

The prompts, verbatim — story generation, comprehension questions, and the
glossary — along with the eight `topic_queries` and the BM25 stop-word list.
They are extracted into `app/prompts/reading.py`, and the specifics a paraphrase
would lose are preserved: the warning against names like فهد that a child could
read as an animal, the grammatical-agreement reminder, the ten-sentence limit.

The retrieval **strategy** is reused too, including its tiering.
`StoryGenerator.search` takes a `search_type` from 1 to 5 selecting vector,
BM25, both, vector+rerank, or all three; `SearchMode` preserves that exactly.

## Three problems the audit flagged, fixed

**A hardcoded Windows path.** `chromadb.PersistentClient(path="datasets\\chroma_db")`
does not resolve on the Linux or macOS host this deploys to. Paths are now
derived from the repository root.

**Per-instance lazy loading.** The embedding model and cross-encoder loaded on
first use *inside a request*, so the first story generation after a restart paid
a multi-hundred-megabyte download while a child waited. Everything loads at
startup now.

**Construction coupled to the LLM.** `StoryGenerator.__init__` builds a
`ChatGroq` client, so retrieval could not exist without one. Retrieval and
generation are separate, and every model call goes through `ai_service`.

## A bug inherited from the original

`StoryGenerator._preprocess_query` normalises the query first — folding
على → علي and إلى → الي — then filters against a stop-word set holding the
**unnormalised** spellings. Four of the twenty-four entries (على، إلى، إذا، إليه)
therefore never matched and passed straight into the BM25 query. They are among
the most common words in Arabic, so every search was partly scored on them.

Both sides are now folded. `test_normalised_stop_words_actually_match` guards it.

## BM25 by default

Retrieval defaults to `SearchMode.BM25`: pure Python, no model download, 996
stories indexed in about 0.6 seconds. Vector search and reranking pull several
hundred megabytes each and are opt-in via `RETRIEVAL_MODE`.

Verified: different topics retrieve different stories, so the grounding is doing
work rather than returning the same documents each time.

## Levelling

The original fixes every story at ten sentences. The spec's Phase 11 requires
personalisation, so `LEVEL_GUIDANCE` parameterises that one line — restating it
verbatim for `intermediate`:

| Level | Length | Language |
|---|---|---|
| beginner | 6 short sentences, under 8 words each | words a 6–7 year old knows, no compound sentences |
| intermediate | 10 sentences, 1–2 paragraphs | *the original's wording, unchanged* |
| advanced | 14–16 sentences, 2–3 paragraphs | richer vocabulary, dialogue permitted |

The level comes from the child's profile unless a caller overrides it.

A live beginner run produced exactly six short sentences, so the guidance holds.

## The answer key never leaves the server

`/questions` returns the question and four shuffled options. The correct answer
is not in the response — sending it would put the key one network inspection
away.

Options are shuffled **deterministically per question id**, so the ordering is
stable across a refresh. Always-first would be as good as leaking it; reshuffling
on every load would be disorienting.

Grading in `/complete` compares against what the server stored, and ignores
anything the client says about correctness. A test submits `is_correct: true` on
wrong answers and asserts the score is unaffected.

Questions are generated once and stored, so reopening a passage shows the same
ones rather than a fresh set — and saves a model call.

## Questions are verified before a child sees them

`verify_question` drops any question that contains its own answer, repeats the
answer among the distractors, has duplicate distractors, or has the wrong number
of them. In the live run all five survived; in tests, two of five deliberately
malformed ones are dropped.

If fewer than three survive the request fails. A one-question quiz is not a
comprehension exercise, and recording a score against it would be worse than
failing.

## The glossary is filtered against the corpus

A live beginner passage — six sentences — came back with **fourteen** glossary
entries, including الأرض, سمع, and صديقه. The prompt already says
"لا تختر الكلمات العربية البسيطة والشائعة جدًا"; the model ignored it.
Instruction is not enforcement.

Rather than guess at a stop list, entries are filtered against document
frequency in the corpus the project already ships. Measured over those fourteen:

| Word | In corpus | Verdict |
|---|---|---|
| السعادة | 12.9% | dropped |
| الأرض | 12.2% | dropped |
| صديقه | 12.0% | dropped |
| سمع | 7.9% | dropped |
| الصدق | 5.9% | dropped |
| سعيد | 2.4% | kept |
| الفيل | 0.9% | kept |
| تفاحة | 0.1% | kept |

The 5% cut comes from that measurement, and marks 565 of the corpus's 38,794
distinct words. Combined with a cap of six entries, the live glossary goes from
fourteen to six.

A frequency heuristic is not a difficulty measure — a rare word can be easy and
a common one hard. But it is measured rather than assumed, and it removes the
failure that was actually observed.

## Verified live

Generated against the real model, beginner level, topic الصدق:

> **فيل علي والصدق** — كان الفيل علي يحب اللعب. وجد علي تفاحة حمراء على الأرض.
> أخذها لكنه سمع صوته صديقه يطلبها. رجع التفاحة إلى صديقه سعيد. شكر سعيد علي
> وقال صدقك جميل. تعلم علي أن الصدق يزرع السعادة.

Six sentences, five usable questions with hidden answer keys, grading and
encouraging feedback all correct.

One thing to note in that output: the third sentence, "سمع صوته صديقه يطلبها",
is not clean Arabic. The prompt asks for grammatical correctness and the model
mostly delivers it, but not always. Nothing in this phase checks the *grammar*
of generated text — only its safety, its shape, and whether the glossary and
questions are grounded in it. Worth a look in Phase 19, possibly by running
generated passages back through the Phase 8 corrector.
