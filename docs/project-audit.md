# Anees — Project Audit (Phase 0)

Date: 2026-08-24
Source: https://github.com/Haya-Alwizrah/Anees.git (commit `1d33b55`)
Scope: read-only inspection. Nothing in the repository was modified, moved, or deleted.

---

## 1. Repository Structure (as found)

```
Anees/
├── .gitignore                 standard Python gitignore, no secrets committed
├── README.md                  effectively empty ("# Anees" only)
├── app.py                     empty (0 bytes)
├── app.ipynb                  integration demo: wires StoryGenerator + SpellChecker + AneesWordGame together
│
├── datasets/
│   ├── Anees_Curated_Word_Bank.csv                        102 Arabic words + curated meanings + source dictionary
│   ├── Formatted-MSA-prompts-stories-for-fine-tuning.csv   3.2MB, children's MSA story corpus (prompt→story pairs)
│   └── chroma_db/                                         24MB pre-built Chroma vector index over the story corpus
│
├── notebooks/
│   ├── AneesWordGame.ipynb          dev notebook that prototypes src/aneeswordgame.py
│   ├── NB_SpellChecker.ipynb        dev notebook that prototypes src/spell_checker.py
│   └── improve_pronounciation.ipynb Colab prototype for pronunciation scoring (NOT yet a reusable module)
│
├── src/
│   ├── spell_checker.py       SpellChecker — Arabic writing corrector (LLM-based)
│   ├── rag.py                 StoryGenerator — RAG-based Arabic story/QA/vocab generator
│   └── aneeswordgame.py       AneesWordGame — Arabic vocabulary MCQ generator
│
├── Handwriting Enhancer/
│   ├── evaluator.py                       full CNN pipeline: preprocess → train → score (1291 lines)
│   ├── arabic_handwriting_model.h5        TRAINED Keras model, 9.5MB, 29 letter classes
│   ├── preprocessed_32.npz                5.8MB cached preprocessed training data
│   ├── arabic_evaluator.zip               9.0MB (packaged copy, not inspected further)
│   ├── arabic_handwriting_evaluator.pptx  team's own explainer deck
│   ├── confusion_matrix.png / training_history.png / preprocessing_steps.png / sample_beh.png
│   └── __pycache__/                       compiled artifacts, safe to ignore
│
└── Game Center/
    ├── HangmanGame/
    │   ├── hangman_game.py     console Arabic hangman (RTL-aware terminal rendering)
    │   └── hangman_words.json  categorized Arabic word list (fruit, vegetables, ...)
    └── wordle.py                console Wordle clone — built for English 5-letter words, not Arabic
```

No `ios/`, `backend/`, or `supabase/` directories exist yet — this is expected; they are created in Phase 1.

---

## 2. What Exists, Module by Module

### مصحح الكتابة (Writing Corrector) — [src/spell_checker.py](../src/spell_checker.py)
**Status: works, production-quality.**
- `SpellChecker` class. Calls Groq (`openai/gpt-oss-120b`) via the OpenAI-compatible client, base URL `api.groq.com/openai/v1`.
- System prompt is a carefully tuned Arabic-language instruction set for a 7–10 year old audience, covering 5 explicit error categories (تاء مربوطة/هاء, همزات, ألف مقصورة/ياء, تنوين النصب, أل التعريف, مطابقة الصفة والموصوف, مطابقة العدد مفرد/مثنى/جمع), with few-shot examples and an explicit "don't invent corrections for unfamiliar proper nouns" guardrail.
- Self-consistency: calls the LLM **twice** and merges results to reduce miss rate at temperature=0.
- Returns `(overall_feedback, errors)` where each error is `{wrong, correct, explanation}`.
- **Gap vs. spec (Phase 8):** the spec's pipeline mentions an "Arabic dictionary verification" and "similarity verification" step after AI correction — not present here. Current implementation is LLM-only with self-consistency, no dictionary cross-check. Worth deciding in Phase 8 whether to add one or treat self-consistency as the equivalent safeguard.

### اصنع قصتك (Story Generator) / رفيق القراءة overlap — [src/rag.py](../src/rag.py)
**Status: works, most sophisticated component in the repo.**
- `StoryGenerator` class. Hybrid retrieval-augmented generation: ChromaDB vector search (`Omartificial-Intelligence-Space/Arabic-Triplet-Matryoshka-V2` embeddings) + BM25 (with Arabic-specific normalization: diacritics stripped, أ/إ/آ→ا, ى→ي, ة→ه) + cross-encoder reranking (`BAAI/bge-reranker-base`), configurable via `search_type` 1–5.
- 8 fixed moral/value topics (الصداقة، الصدق، التعاون، احترام الوالدين، مساعدة الآخرين، المسؤولية، التسامح، النظافة) — matches spec's "theme/moral value" selection requirement.
- `generate_story(topic, character, ...)`, `generate_QA(story)` (5 MCQs with JSON schema), `explain_words(story)` (vocabulary glossary with JSON schema) — these three together cover both **اصنع قصتك** (Phase 12) and most of **رفيق القراءة**'s question/vocab needs (Phase 11).
- Uses `langchain_groq.ChatGroq`, same Groq model, temperature 0.7.
- **Bugs/gaps to fix during adaptation, not during audit:**
  - Hardcoded Windows path separator: `chromadb.PersistentClient(path="datasets\\chroma_db")` and `pd.read_csv("datasets\\...")` in `app.ipynb` — will break on macOS/Linux (backend runs on Linux/macOS). Needs `os.path.join`.
  - `SentenceTransformer` and `CrossEncoder` are lazy-loaded per-instance on first call — fine for a notebook, but for FastAPI this must be loaded **once** at app startup, not per-request, or latency will be very high.
  - No age/reading-level parameter yet — spec Phase 11 wants personalization by age/vocabulary/sentence complexity; currently only topic + character are configurable.

### لعبة الكلمات (Word Game) — [src/aneeswordgame.py](../src/aneeswordgame.py)
**Status: works, production-quality.**
- `AneesWordGame` class generates a full MCQ from a `(word, meaning)` pair pulled from `Anees_Curated_Word_Bank.csv`: `generate_question`, `generate_distractors`, `verify_options` (LLM self-check that distractors are plausible-but-wrong and don't leak the answer), `get_rejected_indexes`, `generate_replacements`, and a `generate_game()` orchestrator.
- Includes a dictionary-based post-fix for Arabic grammatical gender agreement (ما هو/ما هي) to avoid a second LLM round-trip for a known recurring error class — a genuinely good cost-saving pattern worth preserving.
- This is the real match for spec Phase 13's example ("ما معنى كلمة شجاع؟" with plausible distractors), **not** the console Hangman/Wordle games below.
- **Gap:** word bank is only 102 entries — likely thin for long-term replay variety; flagged for a product decision later, not a blocker.

### مقيم الخط (Handwriting Evaluator) — [Handwriting Enhancer/evaluator.py](../Handwriting%20Enhancer/evaluator.py)
**Status: works, most complete/mature component in the repo — includes a trained model.**
- Single, self-contained, CPU-friendly pipeline (1291 lines, heavily documented) trained on the **Hijja dataset** (Arabic children's handwriting, 29 letter classes).
- Covers: shared preprocessing for both dataset images and real phone photos (`preprocess_image`), stratified train/val split, a VGG-style CNN split into feature extractor + classifier head (TensorFlow/Keras), training loop with augmentation/checkpointing/early stopping, evaluation with confusion matrix, and — most importantly for the app — `evaluate_handwriting(model, image_path, target_letter_index)` which grades a photographed letter and generates actionable feedback text (`_print_feedback`).
- Ships with an already-**trained** model: `arabic_handwriting_model.h5` (9.5MB).
- TensorFlow/Keras/OpenCV/scikit-learn imports are lazily done inside functions (not at module top level) — good practice, keeps import cost down when only scoring (not training) is needed.
- Currently a CLI tool (`argparse`-driven `main()`) — needs a thin adapter to call `evaluate_handwriting()` from a FastAPI endpoint with an uploaded image instead of a file path, and to load the model once at startup.

### محسن النطق (Pronunciation Improver) — [notebooks/improve_pronounciation.ipynb](../notebooks/improve_pronounciation.ipynb)
**Status: prototype only — not yet a reusable module. This is the one module that needs a real rebuild, per spec's own instruction to search for existing work first.**
- Pipeline: Noorani Qaida YouTube recitation → 28 approved timestamp ranges → `yt-dlp` + `ffmpeg` extraction into per-letter reference clips + `metadata.csv` → child records own voice → `librosa` preprocessing (trim silence, normalize, resample to 16kHz) → pretrained **`masumtechnonext/wav2vec2-arabic-letter-verifier`** (HuggingFace, used off-the-shelf, no fine-tuning) → softmax over 28 letters + "Unknown" → `PronunciationEvaluator.evaluate(audio, target_letter)` compares predicted letter + confidence against a calibrated 86% threshold → pass/fail + score + feedback string.
- Manually tested by the team: 21/28 (75%) accepted across one recording per letter at the 86% threshold.
- **Why it can't be reused as-is:**
  - Tightly coupled to Google Colab (`google.colab.files.upload`, `google.colab.userdata`, installs a Deno runtime, installs `gradio` for a demo UI).
  - Builds its reference audio dataset by **downloading from YouTube live** — not something a production backend should do at request time (reliability + licensing risk). The 28 reference clips need to be extracted once (offline, already documented via the notebook's approved timestamps) and shipped as static backend assets instead.
  - No standalone `.py` module exists yet — `PronunciationEvaluator`, `predict_letter`, `preprocess_audio` currently live only as notebook cells.
- **Reusable pieces:** the approved 28 letter timestamps, the model choice + calibrated threshold, the `preprocess_audio`/`predict_letter`/`PronunciationEvaluator` logic itself (just needs extracting into a clean module, same treatment `evaluator.py` already got for handwriting).

### Console games — [Game Center/](../Game%20Center/)
**Status: not part of the app's data flow, optional/bonus.**
- `hangman_game.py` — console-only, `input()`-driven, Arabic word bank (`hangman_words.json`, categorized), RTL-aware terminal rendering. Not wired into `app.ipynb`.
- `wordle.py` — console-only, `input()`-driven, and built for **English** 5-letter words (`guess.isascii()` check) despite reading from the Arabic word bank CSV — mismatched with the Arabic-first product. Not wired into `app.ipynb`.
- Neither is referenced anywhere else in the repo. They read as early experiments, separate from the LLM-based `AneesWordGame` that actually matches the spec's لعبة الكلمات.

---

## 3. Datasets Available

| Dataset | Size | Used by | Notes |
|---|---|---|---|
| `datasets/Anees_Curated_Word_Bank.csv` | 8KB, 101 words | `AneesWordGame`, `wordle.py` | word, curated meaning, dictionary source (معجم الرياض) |
| `datasets/Formatted-MSA-prompts-stories-for-fine-tuning.csv` | 3.2MB | `StoryGenerator` (RAG corpus) | despite the filename, currently used for **retrieval/style grounding**, not for fine-tuning any model |
| `datasets/chroma_db/` | 24MB | `StoryGenerator` | pre-built vector index over the story corpus — reusable directly, saves re-embedding on every deploy |
| Hijja handwriting dataset | not in repo (referenced by `evaluator.py`, expects `train_X.csv`/`train_Y.csv`/`test_X.csv`/`test_Y.csv` or a packed `.npz`) | `evaluator.py` training path | only needed for **re-training**; the trained `.h5` model is already committed, so this is not required to *use* the evaluator |
| `Game Center/HangmanGame/hangman_words.json` | small | `hangman_game.py` | categorized Arabic vocabulary (fruits, vegetables, ...) |

---

## 4. Models Available

| Model | Type | Source | Status |
|---|---|---|---|
| `arabic_handwriting_model.h5` | VGG-style CNN, 29 classes | trained in-repo on Hijja dataset | **committed, trained, ready to serve** |
| `masumtechnonext/wav2vec2-arabic-letter-verifier` | Wav2Vec2 audio classifier | HuggingFace, pretrained | used as-is, no fine-tuning, downloaded at runtime |
| `Omartificial-Intelligence-Space/Arabic-Triplet-Matryoshka-V2` | sentence embeddings | HuggingFace, pretrained | powers Chroma vector search, downloaded at runtime |
| `BAAI/bge-reranker-base` | cross-encoder reranker | HuggingFace, pretrained | powers RAG reranking, downloaded at runtime |
| `openai/gpt-oss-120b` | LLM | hosted on **Groq**, external API | powers spell-checking, story/QA/vocab generation, word-game question generation |

No AI keys are hardcoded anywhere in the repository — all discovered code reads from environment variables (`os.getenv`, `python-dotenv`, or Colab's `userdata.get`). A secret-pattern scan across `.py`/`.ipynb`/`.md` found nothing. `.gitignore` is a standard Python template.

---

## 5. Dependencies Required

**No `requirements.txt`, `Pipfile`, or `pyproject.toml` exists in the repo — this needs to be created in Phase 1.** Consolidated from all imports found:

```
openai              # SpellChecker (Groq via OpenAI-compatible endpoint)
groq                # raw client used in notebooks (inconsistent with above — standardize in Phase 6/7)
langchain-groq       # StoryGenerator's ChatGroq
chromadb
rank-bm25
sentence-transformers
pandas
numpy
opencv-python        # cv2, handwriting preprocessing
tensorflow           # handwriting CNN
scikit-learn         # train/test split, confusion matrix
matplotlib
transformers          # pronunciation Wav2Vec2
librosa
soundfile
torch
python-dotenv
# dev/data-prep only, not needed at runtime:
gradio               # notebook demo UIs only
yt-dlp               # one-time offline dataset extraction only
```

**Inconsistency to resolve in Phase 6/7:** three different Groq client patterns are in use across the codebase — raw `openai.OpenAI` pointed at Groq's base URL (`spell_checker.py`, `aneeswordgame.py`), and `langchain_groq.ChatGroq` (`rag.py`). The spec's `ai_service.py` centralization (Phase 7) is a good forcing function to pick one pattern and wrap it behind a single interface so the LLM provider stays configurable, as the spec requires.

---

## 6. Reusable vs. Modify vs. Rebuild vs. Untouched

### Reuse as-is (wrap, don't rewrite)
- `src/spell_checker.py` → `SpellChecker` — wrap in `writing_service.py`
- `src/rag.py` → `StoryGenerator` — wrap in `story_service.py` (and partially `reading_service.py` for QA/vocab)
- `src/aneeswordgame.py` → `AneesWordGame` — wrap in `game_service.py`
- `Handwriting Enhancer/evaluator.py`'s `evaluate_handwriting()` + trained `.h5` model — wrap in `handwriting_service.py`
- `datasets/chroma_db/` prebuilt vector index — copy into the new `datasets/` location, don't regenerate
- All tuned Arabic system prompts (spelling rules, story-generation constraints, question-generation rules) — these encode real domain expertise (grammar rules, age-appropriateness guardrails); preserve verbatim inside the wrapped services

### Needs modification (reuse the logic, fix integration issues)
- `rag.py`: fix hardcoded Windows path separators; move `SentenceTransformer`/`CrossEncoder`/`StoryGenerator` instantiation to FastAPI startup (singleton), not per-request; add age/level parameter for personalization
- `evaluator.py`: extract `evaluate_handwriting()` into a service that accepts an in-memory uploaded image instead of a file path; load the Keras model once at startup
- All three Groq client patterns: unify behind Phase 7's `ai_service.py`
- `hangman_game.py`: if kept, needs the `input()` CLI loop replaced with request/response API calls, but wordle.py's core logic is English-only and does not fit an Arabic-first app — recommend leaving it out of scope, using `AneesWordGame` for لعبة الكلمات instead

### Needs to be rebuilt (prototype exists, no reusable module)
- Pronunciation: `predict_letter`, `preprocess_audio`, `PronunciationEvaluator` from `improve_pronounciation.ipynb` need to be extracted into a clean `.py` module (mirroring how `evaluator.py` was already done for handwriting), stripped of all Colab/gradio/live-YouTube-download coupling; the 28 reference audio clips need to be generated **once, offline**, and shipped as static backend assets rather than fetched at runtime

### Should remain untouched
- `arabic_handwriting_model.h5` (trained weights — do not retrain unless accuracy issues surface)
- `preprocessed_32.npz` (training cache)
- `datasets/Anees_Curated_Word_Bank.csv`, `datasets/Formatted-MSA-prompts-stories-for-fine-tuning.csv` (curated content)
- `arabic_handwriting_evaluator.pptx`, `confusion_matrix.png`, `training_history.png`, `preprocessing_steps.png` (team's own documentation/reporting artifacts)

---

## 7. Recommended Architecture (confirms spec's own diagram)

The existing code already fits cleanly behind FastAPI as the "AI" box in the spec's architecture:

```
iOS SwiftUI → FastAPI → { Supabase | AI (writing/story/game/handwriting/pronunciation services → Groq + local models) | Safety }
```

No existing code calls an LLM directly from a client — every AI call already originates from Python (notebook or `.py` module), so the spec's hard requirement ("iOS must never call the LLM directly") is naturally satisfied by routing all of this existing code through FastAPI, which is exactly Phase 6/7's job.

---

## 8. Recommended Phase Order

The spec's own Phase 1→23 order already matches what the code implies, with one refinement: since 4 of the 6 core modules (writing, story, game, handwriting) already have working reusable implementations and only pronunciation needs a rebuild, **backend integration for those 4 modules can move faster than pronunciation** — worth sequencing pronunciation (Phase 9) after handwriting/writing/story/game if the team wants early wins, though the spec's numeric order (8→9→10) is also fine since pronunciation's rebuild is self-contained and doesn't block anything else.

No changes recommended to the spec's phase list itself — it already correctly anticipates reuse ("search the repository first") for writing, pronunciation, and handwriting specifically, and the audit confirms that guidance was well-founded.

---

## 9. Open Questions for Approval Before Phase 1

1. Confirm: leave `Game Center/` (Hangman, Wordle) out of the initial 6-module scope, since `AneesWordGame.py` is the actual لعبة الكلمات implementation — revisit Hangman/Wordle as bonus content later if wanted.
2. Confirm: acceptable to ship the 28 Noorani pronunciation reference clips as static bundled assets (generated once, offline, from the already-approved YouTube timestamps) rather than re-fetching from YouTube at runtime.
3. Confirm: Groq stays the LLM provider for now (spec says "keep the provider configurable," which Phase 7's `ai_service.py` will do regardless).

---

**STATUS: Phase 0 complete. No code was written, moved, deleted, or rewritten. Waiting for approval before starting Phase 1 (project foundation — `ios/`, `backend/`, `supabase/` scaffolding).**
